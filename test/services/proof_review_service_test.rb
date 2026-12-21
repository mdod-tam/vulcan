# frozen_string_literal: true

require 'test_helper'

class ProofReviewServiceTest < ActiveSupport::TestCase
  include ProofResubmissionTestHelper
  include ActiveJob::TestHelper

  setup do
    @application = create(:application, :in_progress, skip_proofs: true)
    @admin = create(:admin)
    @application.income_proof.attach(
      io: file_fixture('income_proof.pdf').open,
      filename: 'income-proof.pdf',
      content_type: 'application/pdf'
    )
    @application.residency_proof.attach(
      io: file_fixture('residency_proof.pdf').open,
      filename: 'residency-proof.pdf',
      content_type: 'application/pdf'
    )
    @application.id_proof.attach(
      io: file_fixture('disability_certification_valid.pdf').open,
      filename: 'id-proof.pdf',
      content_type: 'application/pdf'
    )
    %w[income_proof residency_proof id_proof].each do |slot|
      mark_document_clean!(@application.public_send(slot).blob, user: @application.user, slot: slot)
    end
  end

  test 'a failure before saving the review rolls back without exposing exception details' do
    private_email = 'proof-review-private@example.test'
    private_token = 'proof-review-secret-225'
    ProofReview.any_instance.stubs(:save!).raises(StandardError, "review save failed for #{private_email} token=#{private_token}")
    log_output = StringIO.new

    result = nil
    Rails.stub :logger, ActiveSupport::Logger.new(log_output) do
      assert_no_difference ['ProofReview.count', 'ApplicationStatusChange.count', 'Event.count', 'Notification.count'] do
        assert_no_enqueued_jobs do
          result = review_income
        end
      end
    end

    assert result.failure?
    assert_equal 'The proof review could not be completed. Check this application before reviewing it again.', result.message
    assert_includes log_output.string, 'Proof review failed: StandardError'
    assert_includes log_output.string, "ProofReviewService: Error during review for Application ##{@application.id}: StandardError"
    assert_not_includes log_output.string, private_email
    assert_not_includes log_output.string, private_token
    assert_equal 'not_reviewed', @application.reload.income_proof_status
    assert_equal 'in_progress', @application.status
  end

  test 'reconciliation failure rolls back the proof review and proof status' do
    @application.stubs(:reconcile_workflow_state!).raises(StandardError, 'reconciliation failed')

    result = nil
    assert_no_difference ['ProofReview.count', 'ApplicationStatusChange.count', 'Event.count', 'Notification.count'] do
      assert_no_enqueued_jobs do
        result = review_income
      end
    end

    assert result.failure?
    assert_equal 'The proof review could not be completed. Check this application before reviewing it again.', result.message
    assert_equal 'not_reviewed', @application.reload.income_proof_status
    assert_equal 'in_progress', @application.status
  end

  test 'a rejection that cannot be counted fails the review and leaves the application unchanged' do
    @application.update!(total_rejections: ProofReview::MAX_REJECTIONS)
    Application.any_instance.stubs(:transition_status!).raises(ActiveRecord::RecordInvalid.new(@application))

    result = nil
    assert_no_difference ['ProofReview.count', 'ApplicationStatusChange.count', 'Event.count', 'Notification.count'] do
      assert_no_enqueued_jobs do
        result = ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'residency').merge({ proof_type: 'residency', status: 'rejected', rejection_reason: 'Unreadable' })).call
      end
    end

    assert result.failure?
    assert_equal 'The proof review could not be completed. Check this application before reviewing it again.', result.message
    assert_nil result.data&.dig(:commit_state), 'a rolled-back review is not an unknown commit'
    @application.reload
    assert_equal 'not_reviewed', @application.residency_proof_status
    assert_equal ProofReview::MAX_REJECTIONS, @application.total_rejections
    assert_equal 'in_progress', @application.status
    assert_predicate @application.residency_proof, :attached?, 'the proof is not purged when the review rolls back'
  end

  test 'the rejection that archives the application reports no upload request owed' do
    @application.update!(total_rejections: ProofReview::MAX_REJECTIONS)

    result = ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'residency').merge({ proof_type: 'residency', status: 'rejected', rejection_reason: 'Unreadable' })).call

    assert result.success?, result.message
    assert_predicate @application.reload, :status_archived?
    assert_equal true, result.data[:resubmission_delivered], 'the admin is not told to resend a link the archived application refuses'
    assert_not @application.events.exists?(action: 'proof_resubmission_request_failed')
  end

  test 'a rejected review with a blank reason returns corrective feedback without saving' do
    ['', " \t\n "].each do |reason|
      result = nil
      assert_no_difference ['ProofReview.count', 'ApplicationStatusChange.count', 'Event.count', 'Notification.count'] do
        assert_no_enqueued_jobs do
          result = ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'income').merge({ proof_type: 'income', status: 'rejected', rejection_reason: reason })).call
        end
      end

      assert result.failure?
      assert_equal 'Enter a rejection reason before submitting this review.', result.message
      assert_equal 'not_reviewed', @application.reload.income_proof_status
      assert_equal 'in_progress', @application.status
    end
  end

  test 'a rejected proof cannot return to the picker while its purge is queued' do
    blob = @application.income_proof.blob
    result = reject_income

    assert result.success?, result.message
    assert_not_predicate @application.reload.income_proof, :attached?
    assert @application.proof_resubmittable_via_portal?('income')
    assert_not DocumentScan.recoverable.exists?(blob: blob)
    assert_raises(UploadedDocument::Refused) do
      UploadedDocument.resolve!(blob.signed_id, record: @application, name: 'income_proof', scan_owner: @application.user)
    end
  end

  test 'a failed proof purge rolls back the review and scan dismissal together' do
    blob = @application.income_proof.blob
    ActiveStorage::Attachment.any_instance.expects(:purge_later).raises(StandardError, 'purge failed')

    assert_no_difference 'ProofReview.count' do
      assert_predicate reject_income, :failure?
    end

    assert_predicate @application.reload, :income_proof_status_not_reviewed?
    assert_equal blob, @application.income_proof.blob
    assert_nil DocumentScan.find_by!(blob: blob).dismissed_at
  end

  test 'a rejected review accepts a resolved reason code without submitted reason text' do
    reason = create(:rejection_reason)

    result = ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'income').merge({ proof_type: 'income', status: 'rejected', rejection_reason_code: reason.code })).call

    assert result.success?, result.message
    review = @application.proof_reviews.where(proof_type: :income, status: :rejected).sole
    assert_equal reason.code, review.rejection_reason_code
    assert_equal reason.body, review.rejection_reason
    assert_equal review, result.data[:proof_review]
    assert_equal 'rejected', @application.reload.income_proof_status
  end

  test 'an unrelated record validation failure stays generic and does not expose details' do
    private_details = 'proof-review-private@example.test token=proof-review-secret-225'
    @application.errors.add(:base, private_details)
    @application.stubs(:update!).raises(ActiveRecord::RecordInvalid.new(@application))

    result = nil
    assert_no_difference ['ProofReview.count', 'ApplicationStatusChange.count', 'Event.count', 'Notification.count'] do
      assert_no_enqueued_jobs do
        result = review_income
      end
    end

    assert result.failure?
    assert_equal 'The proof review could not be completed. Check this application before reviewing it again.', result.message
    assert_not_includes result.message, private_details
    assert_equal 'not_reviewed', @application.reload.income_proof_status
    assert_equal 'in_progress', @application.status
  end

  test 'a delivery confirmation query failure does not report the saved rejection as failed' do
    Applications::RequestProofResubmission.stubs(:delivery_confirmed_for_review?).raises(ActiveRecord::ConnectionNotEstablished)

    result = ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'income').merge({ proof_type: 'income', status: 'rejected', rejection_reason: 'Missing name' })).call

    assert result.success?, result.message
    assert_match(/review was saved.*delivery could not be confirmed/, result.data[:warning])
    assert_equal 'rejected', @application.reload.income_proof_status
    review = @application.proof_reviews.where(proof_type: :income, status: :rejected).sole
    assert_equal review, result.data[:proof_review]
    assert_not result.data.key?(:resubmission_delivered)
  end

  test 'lifecycle audit failure rolls back its status and history with the proof review' do
    @application.update!(residency_proof_status: :approved, id_proof_status: :approved,
                         disability_certification_status: :approved)
    original_log = AuditEventService.method(:log)
    audit_failure = lambda do |**attributes|
      next original_log.call(**attributes) unless attributes[:action] == 'application_status_changed'

      assert_equal 'approved', Application.find(@application.id).status
      assert @application.status_changes.exists?(from_status: 'in_progress', to_status: 'approved', user: @admin)
      raise 'lifecycle audit failed'
    end

    result = nil
    assert_no_difference ['ProofReview.count', 'ApplicationStatusChange.count', 'Event.count', 'Notification.count'] do
      assert_no_enqueued_jobs do
        AuditEventService.stub :log, audit_failure do
          result = review_income
        end
      end
    end

    assert result.failure?
    assert_equal 'The proof review could not be completed. Check this application before reviewing it again.', result.message
    assert_equal 'not_reviewed', @application.reload.income_proof_status
    assert_equal 'in_progress', @application.status
  end

  test 'uses the reviewable proof type boundary from ProofReview' do
    assert_equal %w[income id residency], ProofReview.reviewable_proof_types

    ProofReview.reviewable_proof_types.each do |proof_type|
      result = ProofReviewService.new(@application, @admin, proof_decision_params(@application, proof_type).merge({ proof_type: proof_type, status: 'approved' })).call

      assert result.success?, "#{proof_type} should be accepted by ProofReviewService: #{result.message}"
      review = @application.proof_reviews.find_by!(proof_type: proof_type, status: :approved)
      assert_equal review, result.data[:proof_review]
      assert_equal @admin, review.admin
      assert_equal 'approved', @application.reload.public_send("#{proof_type}_proof_status")
    end

    invalid_result = ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'disability_certification').merge({ proof_type: 'disability_certification', status: 'approved' })).call

    assert_not invalid_result.success?
    assert_equal 'Invalid proof type', invalid_result.message
  end

  test 'rejects income proof review when income_proof_required is false' do
    @application.update_columns(income_proof_required: false)

    result = ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'income').merge({ proof_type: 'income', status: 'approved' })).call

    assert_not result.success?
    assert_equal 'Income proof review is not applicable for this application', result.message
  end

  test 'allows residency proof review when income_proof_required is false' do
    @application.update_columns(income_proof_required: false)

    result = ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'residency').merge({ proof_type: 'residency', status: 'approved' })).call

    assert result.success?, "Residency review should still work when income is off: #{result.message}"
    assert_equal 'approved', @application.reload.residency_proof_status
    assert_equal @application.proof_reviews.find_by!(proof_type: :residency, status: :approved), result.data[:proof_review]
  end

  test 'returns rejected proof review and resubmission delivery status' do
    proof_review = build_stubbed(:proof_review,
                                 application: @application,
                                 admin: @admin,
                                 proof_type: 'income',
                                 status: 'rejected',
                                 rejection_reason: 'Income documentation is not acceptable.')
    reviewer = mock('proof_reviewer')
    reviewer.stubs(:review).returns(true)
    reviewer.stubs(:proof_review).returns(proof_review)
    reviewer.stubs(:recorded).returns(true)
    reviewer.stubs(:warning).returns(nil)
    Applications::ProofReviewer.stubs(:new).returns(reviewer)
    Applications::RequestProofResubmission.stubs(:delivery_confirmed_for_review?)
                                          .with(proof_review)
                                          .returns(false)

    result = ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'income').merge({
                                                                                                                proof_type: 'income',
                                                                                                                status: 'rejected',
                                                                                                                rejection_reason: 'Income documentation is not acceptable.'
                                                                                                              })).call

    assert result.success?, result.message
    assert_equal proof_review, result.data[:proof_review]
    assert_equal false, result.data[:resubmission_delivered]
  end

  test 'rejects proof review when the proof is not currently reviewable' do
    @application.update_columns(income_proof_status: Application.income_proof_statuses[:approved])

    result = ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'income').merge({ proof_type: 'income', status: 'approved' })).call

    assert_not result.success?
    assert_equal 'Proof is not reviewable for this application', result.message
  end

  test 'a rejection whose resubmission email is turned off reports suppression, not a delivery failure' do
    EmailDelivery::ControlWriter.set(name: EmailDelivery.category_control('proof'), enabled: false, actor: @admin,
                                     operation_id: 'op-1')

    result = ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'residency').merge({ proof_type: 'residency', status: 'rejected', rejection_reason: 'Address mismatch' })).call

    assert result.success?, result.message
    assert_equal 'rejected', @application.reload.residency_proof_status
    assert_equal false, result.data[:resubmission_delivered]
    assert result.data[:resubmission_suppressed]
    event = Event.find_by!(action: 'proof_resubmission_request_failed', auditable: @application)
    assert event.metadata['delivery_suppressed']
  end

  test 'rejecting one proof is not blocked by unrelated missing required proofs' do
    application = create(:application, :in_progress)
    application.residency_proof.attach(
      io: file_fixture('residency_proof.pdf').open,
      filename: 'residency-proof.pdf',
      content_type: 'application/pdf'
    )
    mark_document_clean!(application.residency_proof.blob, user: application.user, slot: 'residency_proof')

    result = ProofReviewService.new(application, @admin, proof_decision_params(application, 'residency').merge({
                                                                                                                 proof_type: 'residency',
                                                                                                                 status: 'rejected',
                                                                                                                 rejection_reason: 'Address mismatch'
                                                                                                               })).call

    assert result.success?, result.message
    assert_equal 'rejected', application.reload.residency_proof_status
    assert_not application.income_proof.attached?
    assert_equal true, result.data[:resubmission_delivered]
    form = SecureRequestForm.residency_proof.find_by!(application: application, recipient: application.user)
    notification = Notification.find_by!(action: 'proof_resubmission_requested', notifiable: application, recipient: application.user)
    assert_equal form.id, notification.metadata.fetch('secure_request_form_id')
    assert_equal result.data.fetch(:proof_review).id, notification.metadata.fetch('proof_review_id')
    assert_not application.events.exists?(action: 'proof_resubmission_request_failed')
  end

  test 'rejecting income then residency and id succeeds after previous rejected proof attachments are purged' do
    assert_difference -> { @application.reload.total_rejections }, 3 do
      perform_enqueued_jobs(only: ActiveStorage::PurgeJob) do
        income_result = ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'income').merge({
                                                                                                                           proof_type: 'income',
                                                                                                                           status: 'rejected',
                                                                                                                           rejection_reason: 'Income documentation is not acceptable.'
                                                                                                                         })).call
        assert income_result.success?, income_result.message
        assert_equal true, income_result.data[:resubmission_delivered]
      end
      assert_not @application.reload.income_proof.attached?

      perform_enqueued_jobs(only: ActiveStorage::PurgeJob) do
        residency_result = ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'residency').merge({
                                                                                                                                 proof_type: 'residency',
                                                                                                                                 status: 'rejected',
                                                                                                                                 rejection_reason: 'Residency documentation is not acceptable.'
                                                                                                                               })).call
        assert residency_result.success?, residency_result.message
        assert_equal true, residency_result.data[:resubmission_delivered]
      end
      assert_not @application.reload.residency_proof.attached?

      perform_enqueued_jobs(only: ActiveStorage::PurgeJob) do
        id_result = ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'id').merge({
                                                                                                                   proof_type: 'id',
                                                                                                                   status: 'rejected',
                                                                                                                   rejection_reason: 'ID documentation is not acceptable.'
                                                                                                                 })).call
        assert id_result.success?, id_result.message
        assert_equal true, id_result.data[:resubmission_delivered]
      end
      assert_not @application.reload.id_proof.attached?
    end

    assert_equal 'rejected', @application.income_proof_status
    assert_equal 'rejected', @application.residency_proof_status
    assert_equal 'rejected', @application.id_proof_status
    assert_not @application.events.exists?(action: 'proof_resubmission_request_failed')
  end

  private

  def reject_income
    params = proof_decision_params(@application, 'income').merge(proof_type: 'income', status: 'rejected', rejection_reason: 'Unreadable')
    ProofReviewService.new(@application, @admin, params).call
  end

  def review_income
    ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'income').merge({ proof_type: 'income', status: 'approved' })).call
  end
end

# These outcomes require the transaction to commit, including its callbacks.
class ProofReviewCommitOutcomeTest < ActiveSupport::TestCase
  include ProofResubmissionTestHelper
  include ActiveJob::TestHelper
  include ConcurrencyTestHelper

  self.use_transactional_tests = false

  setup do
    @admin = create(:admin)
    @user = create(:constituent)
    @application = create(:application, :in_progress, :income_not_required, user: @user)
    @application.residency_proof.attach(io: file_fixture('residency_proof.pdf').open, filename: 'residency.pdf', content_type: 'application/pdf')
    @application.id_proof.attach(io: file_fixture('disability_certification_valid.pdf').open, filename: 'id.pdf', content_type: 'application/pdf')
    %w[residency_proof id_proof].each do |slot|
      mark_document_clean!(@application.public_send(slot).blob, user: @user, slot: slot)
    end
    @application.update!(id_proof_status: :approved, disability_certification_status: :approved)
    clear_enqueued_jobs
  end

  teardown do
    cleanup_duplicate_review_test_data!(@user, @admin)
    Current.reset
    clear_enqueued_jobs
  end

  test 'post review logging failure retains committed review without claiming save failure' do
    private_token = 'post-review-log-secret-225'
    service = ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'residency').merge({ proof_type: 'residency', status: 'approved' }))
    service.stubs(:log_review_success).raises(StandardError, "logging failed token=#{private_token}")

    result = service.call

    review = @application.proof_reviews.where(proof_type: :residency, status: :approved).sole
    assert_equal @application.id, review.application_id
    assert_equal @admin, review.admin
    assert_equal 'approved', @application.reload.residency_proof_status
    assert_equal 'approved', @application.status
    history = @application.status_changes.where(from_status: 'in_progress', to_status: 'approved').sole
    assert_equal @admin, history.user
    audit = @application.events.where(action: 'application_status_changed').sole
    assert_equal @admin, audit.user
    assert result.failure?
    assert_not_includes result.message, private_token
    assert_equal 'The proof review could not be completed. Check this application before reviewing it again.', result.message
  end

  test 'a committed callback failure preserves review lifecycle history and audit with a warning' do
    Applications::ProofDecisionFollowUp.any_instance.stubs(:call).raises(StandardError, 'after commit failed')

    result = review_residency

    assert result.success?, result.message
    assert_match(/review was saved.*follow-up step/, result.data[:warning])
    review = ProofReview.find(result.data[:proof_review].id)
    assert_equal 'approved', review.status
    assert_equal @admin, review.admin
    assert_equal 'approved', @application.reload.residency_proof_status
    assert_equal 'approved', @application.status
    history = @application.status_changes.where(from_status: 'in_progress', to_status: 'approved').sole
    assert_equal @admin, history.user
    assert @application.events.exists?(action: 'application_status_changed')
    failure = @application.events.where(action: 'proof_review_follow_up_failed').sole
    assert_equal result.data[:proof_review].id, failure.metadata['proof_review_id']
    assert_equal 'StandardError', failure.metadata['error_class']
  end

  test 'a committed rejection past the limit keeps its count and archive when a follow-up step fails' do
    @application.update!(total_rejections: ProofReview::MAX_REJECTIONS)
    Applications::ProofDecisionFollowUp.any_instance.stubs(:call).raises(StandardError, 'after commit failed')

    result = ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'residency').merge({ proof_type: 'residency', status: 'rejected', rejection_reason: 'Unreadable' })).call

    assert result.success?, result.message
    assert_match(/review was saved.*follow-up step/, result.data[:warning])
    @application.reload
    assert @application.proof_reviews.exists?(proof_type: :residency, status: :rejected)
    assert_equal 'rejected', @application.residency_proof_status, 'the proof status is written after the archive'
    assert_not @application.residency_proof.attached?, 'the rejected proof is purged after the archive'
    assert_equal ProofReview::MAX_REJECTIONS + 1, @application.total_rejections
    assert_predicate @application, :status_archived?
    assert @application.events.exists?(action: 'proof_review_follow_up_failed')
  end

  test 'failed commit verification reports uncertainty without suggesting the review failed' do
    # The connection is lost as the callback fails, so the reads that follow cannot confirm the commit.
    Applications::ProofDecisionFollowUp.any_instance.stubs(:call).with do
      ProofReview.stubs(:find_by).raises(ActiveRecord::ConnectionNotEstablished, 'verification unavailable')
      true
    end.raises(StandardError, 'after commit failed')

    result = review_residency

    assert result.failure?
    assert_equal :unknown, result.data[:commit_state]
    assert_match(/may have been saved.*could not be confirmed/, result.message)
    assert_match(/before reviewing it again/, result.message)
    assert_not_includes result.message, 'Proof review failed'
    assert_equal 'approved', @application.reload.residency_proof_status
    assert_equal 'approved', @application.status
    assert_equal 1, @application.proof_reviews.where(proof_type: :residency, status: :approved).count
    assert @application.status_changes.exists?(to_status: 'approved')
    assert @application.events.exists?(action: 'application_status_changed')
    assert_not @application.events.exists?(action: 'proof_review_follow_up_failed')
  end

  test 'a repeated rejection keeps its committed review and reports a follow-up failure' do
    review = create(:proof_review, application: @application, admin: @admin, proof_type: :residency,
                                   status: :rejected, rejection_reason: 'Old reason', reviewed_at: 1.day.ago)
    Applications::ProofDecisionFollowUp.any_instance.stubs(:call).raises(StandardError, 'repeat follow-up failed')

    result = ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'residency').merge({ proof_type: 'residency', status: 'rejected', rejection_reason: 'New reason' })).call

    assert result.success?, result.message
    assert_match(/review was saved.*follow-up step/, result.data[:warning])
    assert_not_equal review.id, result.data[:proof_review].id
    assert_equal 'Old reason', review.reload.rejection_reason
    assert_equal 'New reason', result.data[:proof_review].rejection_reason
    assert_equal 'rejected', @application.reload.residency_proof_status
    assert_equal 'in_progress', @application.status
    failure = @application.events.where(action: 'proof_review_follow_up_failed').sole
    assert_equal result.data[:proof_review].id, failure.metadata['proof_review_id']
  end

  test 'an approval replay succeeds under frozen time without another mutation or follow-up' do
    freeze_time do
      params = proof_decision_params(@application, :residency).merge(proof_type: 'residency', status: 'approved')
      first = ProofReviewService.new(@application, @admin, params).call
      assert first.success?, first.message
      Applications::ProofDecisionFollowUp.expects(:new).never
      assert_no_difference ['ProofReview.count', 'Event.count', 'Notification.count', 'ApplicationStatusChange.count'] do
        replay = ProofReviewService.new(@application, @admin, params).call
        assert replay.success?, replay.message
        assert_equal first.data[:proof_review].id, replay.data[:proof_review].id
        assert_nil replay.data[:warning]
      end
    end
  end

  test 'a rejection replay after purge preserves its original reason and does not issue another request' do
    params = proof_decision_params(@application, :residency).merge(
      proof_type: 'residency', status: 'rejected', rejection_reason: 'Unreadable first document'
    )
    first = ProofReviewService.new(@application, @admin, params).call
    assert first.success?, first.message
    assert_not @application.reload.residency_proof.attached?
    review = first.data.fetch(:proof_review)
    assert_equal params[:reviewed_blob_id], review.reviewed_blob_id
    Applications::ProofDecisionFollowUp.expects(:new).never

    assert_no_difference ['ProofReview.count', 'Event.count', 'Notification.count', 'SecureRequestForm.count',
                          '@application.reload.total_rejections'] do
      replay = ProofReviewService.new(@application, @admin, params).call
      assert replay.success?, replay.message
      assert_equal review.id, replay.data[:proof_review].id
      assert replay.data[:replayed]
      assert_match(/already recorded/, replay.message)
    end
    assert_raises(ActiveRecord::ReadOnlyRecord) { review.update!(rejection_reason: 'Replacement history') }

    replacement = ActiveStorage::Blob.create_and_upload!(io: file_fixture('residency_proof.pdf').open,
                                                         filename: 'replacement.pdf', content_type: 'application/pdf')
    mark_document_clean!(replacement, user: @application.user, slot: 'residency_proof')
    upload = ProofAttachmentService.attach_proof(application: @application, proof_type: :residency, blob_or_file: replacement,
                                                 status: :not_reviewed, admin: @application.user, submission_method: :web)
    assert upload[:success], upload[:error]&.message
    Applications::RequestProofResubmission.expects(:delivery_confirmed_for_review?).never

    assert_no_difference ['ProofReview.count', 'Event.count', 'Notification.count', '@application.reload.total_rejections'] do
      replay = ProofReviewService.new(@application, @admin, params).call
      assert replay.success?, replay.message
      assert replay.data[:replayed]
      assert_equal true, replay.data[:resubmission_delivered], 'a superseded rejection owes no new upload link'
    end
    assert_equal 'not_reviewed', @application.reload.residency_proof_status
    assert_equal replacement.id, @application.residency_proof.blob.id
  end

  test 'a spent key refuses changed details without changing the recorded decision' do
    params = proof_decision_params(@application, :residency).merge(
      proof_type: 'residency', status: 'rejected', rejection_reason: 'First reason'
    )
    first = ProofReviewService.new(@application, @admin, params).call
    assert first.success?, first.message

    assert_no_difference ['ProofReview.count', 'Event.count', 'Notification.count', '@application.reload.total_rejections'] do
      conflict = ProofReviewService.new(@application, @admin, params.merge(rejection_reason: 'Changed reason')).call
      assert conflict.failure?
      assert_match(/already submitted with different details/, conflict.message)
    end
    assert_equal 'First reason', first.data[:proof_review].reload.rejection_reason
  end

  test 'an old form cannot decide a replacement document' do
    params = proof_decision_params(@application, :residency).merge(proof_type: 'residency', status: 'approved')
    @application.residency_proof.attach(io: StringIO.new('replacement document'), filename: 'new.pdf', content_type: 'application/pdf')
    mark_document_clean!(@application.residency_proof.blob, user: @application.user, slot: 'residency_proof')

    assert_no_difference ['ProofReview.count', 'Event.count', 'Notification.count'] do
      result = ProofReviewService.new(@application, @admin, params).call
      assert result.failure?
      assert_match(/document changed/, result.message)
    end
    assert_equal 'not_reviewed', @application.reload.residency_proof_status
  end

  test 'replay does not resolve a reason template again after its address changes' do
    reason = create(:rejection_reason, proof_type: 'residency', code: 'test_address', body: 'Use %<address>s.')
    params = proof_decision_params(@application, :residency).merge(
      proof_type: 'residency', status: 'rejected', rejection_reason_code: reason.code
    )
    first = ProofReviewService.new(@application, @admin, params).call
    assert first.success?, first.message
    original_reason = first.data[:proof_review].rejection_reason
    Current.set(user: @admin) { @application.user.update!(physical_address_1: '99 Changed Street') }
    RejectionReason.expects(:resolve_text).never

    replay = ProofReviewService.new(@application, @admin, params).call
    assert replay.success?, replay.message
    assert_equal original_reason, replay.data[:proof_review].rejection_reason
  end

  private

  def review_residency
    ProofReviewService.new(@application, @admin, proof_decision_params(@application, 'residency').merge({ proof_type: 'residency', status: 'approved' })).call
  end
end
