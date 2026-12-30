# frozen_string_literal: true

require 'test_helper'

# Tests ConstituentPortal::Proofs::ProofsController.
# The generic class name avoids a conflict between the Constituent model and the ConstituentPortal namespace.
class ConstituentProofsSubmissionTest < ActionDispatch::IntegrationTest
  include ActionDispatch::TestProcess::FixtureFile
  include ActiveJob::TestHelper
  include IcanconnectTestSupport

  setup do
    start_icanconnect!
    @user = create(:constituent)

    # The paper trait rejects proofs with no attachment.
    @application = create(:application, :paper_rejected_proofs, user: @user)

    @valid_pdf = scanned_upload(fixture_file_upload('test/fixtures/files/disability_certification_valid.pdf', 'application/pdf'),
                                user: @user, purpose: :proof, slot: 'income_proof').signed_id

    sign_in_for_integration_test(@user)

    proof_limit_policy = Policy.find_or_initialize_by(key: 'proof_submission_rate_limit_web')
    proof_limit_policy.value = 5
    proof_limit_policy.updated_by = @user
    proof_limit_policy.save!

    proof_period_policy = Policy.find_or_initialize_by(key: 'proof_submission_rate_period')
    proof_period_policy.value = 1
    proof_period_policy.updated_by = @user
    proof_period_policy.save!

    # Active Storage URL generation needs a host.
    Rails.application.routes.default_url_options[:host] = 'www.example.com'
  end

  test 'submits proof successfully when proof is rejected' do
    Event.delete_all

    assert_changes '@application.reload.income_proof_status',
                   from: 'rejected',
                   to: 'not_reviewed' do
      before_value = @application.needs_review_since
      assert_difference 'Event.count', 2 do # ProofAttachmentService creates income_proof_attached, tracking creates proof_submitted
        post "/constituent_portal/applications/#{@application.id}/proofs/resubmit",
             params: { proof_type: 'income', income_proof: @valid_pdf }

        assert_redirected_to constituent_portal_application_path(@application)
        assert_equal 'Proof submitted successfully', flash[:notice]

        @application.reload
        assert @application.needs_review_since != before_value, 'needs_review_since should be updated'

        assert @application.income_proof.attached?, 'Income proof should be attached'
        assert_equal 'not_reviewed', @application.income_proof_status
        assert_not_nil @application.needs_review_since

        attachment_events = Event.where(action: 'income_proof_attached').order(created_at: :desc)
        tracking_events = Event.where(action: 'proof_submitted').order(created_at: :desc)

        assert_equal 1, attachment_events.count, 'Expected 1 income_proof_attached event'
        assert_equal 1, tracking_events.count, 'Expected 1 proof_submitted event'

        # The controller writes the tracking event.
        tracking_event = tracking_events.first
        assert_equal 'proof_submitted', tracking_event.action
        assert_equal @application.id, tracking_event.auditable_id
        assert_equal 'Application', tracking_event.auditable_type
        assert_equal @user.id, tracking_event.user_id
        assert_equal 'income', tracking_event.metadata['proof_type']
        assert_equal 'web', tracking_event.metadata['submission_method']
        assert_equal '127.0.0.1', tracking_event.metadata['ip_address']
        assert_equal 'Rails Testing', tracking_event.metadata['user_agent']

        # ProofAttachmentService writes the attachment event.
        attachment_event = attachment_events.first
        assert_equal 'income_proof_attached', attachment_event.action
        assert_equal @user.id, attachment_event.user_id
        assert_equal @application.id, attachment_event.auditable_id
        assert_equal 'income', attachment_event.metadata['proof_type']
      end
    end
  end

  test 'cannot replace a proof that has not been rejected' do
    @application.update!(income_proof_status: :not_reviewed)

    assert_no_difference ['Event.count', 'ActiveStorage::Attachment.count'] do
      post "/constituent_portal/applications/#{@application.id}/proofs/resubmit",
           params: { proof_type: 'income', income_proof: @valid_pdf }
    end

    assert_redirected_to constituent_portal_application_path(@application)
    assert_equal 'Invalid proof type or status', flash[:alert]
    assert_equal 'not_reviewed', @application.reload.income_proof_status
  end

  test 'resubmit handles rate limit exceeded' do
    RateLimit.stubs(:check!).raises(RateLimit::ExceededError.new('Rate limit exceeded'))

    post "/constituent_portal/applications/#{@application.id}/proofs/resubmit",
         params: { proof_type: 'income', income_proof: @valid_pdf }

    assert_redirected_to constituent_portal_application_path(@application)
    assert_equal 'Please wait before submitting another proof', flash[:alert]
  end

  test 'resubmit handles general errors' do
    ConstituentPortal::Proofs::ProofsController.any_instance.stubs(:attach_and_update_proof).raises(StandardError.new('Test error'))

    # The controller raises an unexpected error again.
    assert_raises StandardError do
      post "/constituent_portal/applications/#{@application.id}/proofs/resubmit",
           params: { proof_type: 'income', income_proof: @valid_pdf }
    end
  end

  test 'an ordinary resubmission losing to another upload returns without tracking a second success' do
    winner = scanned_upload(fixture_file_upload('income_proof.pdf', 'application/pdf'), user: @user)
    attach = ProofAttachmentService.method(:attach_proof)
    concurrent_upload = lambda do |arguments|
      accepted = attach.call(arguments.merge(application: Application.find(@application.id), blob_or_file: winner.signed_id))
      assert accepted[:success], accepted[:error]&.message
      attach.call(arguments)
    end

    ProofAttachmentService.stub(:attach_proof, concurrent_upload) do
      post "/constituent_portal/applications/#{@application.id}/proofs/resubmit",
           params: { proof_type: 'income', income_proof: @valid_pdf }
    end

    assert_response :see_other
    assert_redirected_to constituent_portal_application_path(@application)
    assert_equal I18n.t('applications.proof_resubmission.messages.no_longer_needed'), flash[:alert]
    assert_equal winner.id, @application.reload.income_proof.blob.id
    assert_equal 1, Event.where(auditable: @application, action: 'income_proof_attached').count
    assert_empty Event.where(auditable: @application, action: 'proof_submitted')
  end

  %w[en es].each do |locale|
    test "a concurrent income update keeps the accepted proof and returns a friendly #{locale} response" do
      ensure_system_audit_actor!
      FeatureFlag.disable!(:vouchers_enabled)
      @admin = create(:admin)
      applicant = create(:constituent, hearing_disability: true, vision_disability: true, locale: locale)
      application = nil
      travel_to 1.year.ago - 1.day do
        application = approved_deafblind_application(user: applicant)
        icc_order_with_unit(application: application)
      end
      original_proof = application.income_proof.blob
      assert application.reload.income_proof_update_available?
      sign_in_for_integration_test(applicant)
      winner = scanned_upload(fixture_file_upload('income_proof.pdf', 'application/pdf'), user: applicant, purpose: :proof, slot: 'income_proof')
      attempted = scanned_upload(fixture_file_upload('income_proof.pdf', 'application/pdf'), user: applicant, purpose: :proof, slot: 'income_proof')
      attach = ProofAttachmentService.method(:attach_proof)
      rejected_result = nil
      concurrent_upload = lambda do |arguments|
        accepted = attach.call(arguments.merge(application: Application.find(application.id), blob_or_file: winner.signed_id))
        assert accepted[:success], accepted[:error]&.message
        rejected_result = attach.call(arguments)
      end

      ProofAttachmentService.stub(:attach_proof, concurrent_upload) do
        post "/constituent_portal/applications/#{application.id}/proofs/resubmit",
             params: { proof_type: 'income', income_proof: attempted.signed_id }
      end

      assert_response :see_other
      assert_redirected_to constituent_portal_application_path(application)
      assert_equal I18n.t('applications.proof_resubmission.messages.no_longer_needed', locale: locale), flash[:alert]
      assert_instance_of ProofAttachmentService::IncomeUpdateUnavailable, rejected_result[:error]
      assert_equal winner.id, application.reload.income_proof.blob.id
      assert_equal 'not_reviewed', application.income_proof_status
      assert application.status_approved?
      assert_includes application.previous_income_proofs.blobs, original_proof
      assert_equal 1, Event.where(auditable: application, action: 'income_proof_attached').count
      assert_equal 0, Event.where(auditable: application, action: 'proof_submitted').count
    end
  end

  test 'managing guardian can access dependent application for proof submission' do
    dependent = create(:constituent, :with_address_and_phone)

    create(:guardian_relationship, guardian_user: @user, dependent_user: dependent)

    dependent_application = create(:application, :paper_rejected_proofs, user: dependent, managing_guardian: @user)

    get constituent_portal_application_new_proof_path(application_id: dependent_application.id, proof_type: 'income')
    assert_response :success

    assert_difference 'Event.count', 2 do
      post "/constituent_portal/applications/#{dependent_application.id}/proofs/resubmit",
           params: { proof_type: 'income', income_proof: @valid_pdf }
    end

    assert_redirected_to constituent_portal_application_path(dependent_application)
    assert_equal 'Proof submitted successfully', flash[:notice]

    dependent_application.reload
    assert dependent_application.income_proof.attached?
    assert_equal 'not_reviewed', dependent_application.income_proof_status
  end

  %i[form submission].each do |entrypoint|
    test "managed applicant cannot access proof #{entrypoint}" do
      guardian = create(:constituent)
      create(:guardian_relationship, guardian_user: guardian, dependent_user: @user)
      @application.update!(managing_guardian: guardian)

      assert_proof_access_denied(@application, entrypoint)
    end

    test "nonmanaging related guardian cannot access proof #{entrypoint}" do
      dependent = create(:constituent, :with_address_and_phone)
      manager = create(:constituent)
      create(:guardian_relationship, guardian_user: @user, dependent_user: dependent)
      create(:guardian_relationship, guardian_user: manager, dependent_user: dependent)
      application = create(:application, :paper_rejected_proofs, user: dependent, managing_guardian: manager)

      assert_proof_access_denied(application, entrypoint)
    end

    test "unrelated constituent cannot access proof #{entrypoint}" do
      application = create(:application, :paper_rejected_proofs)

      assert_proof_access_denied(application, entrypoint)
    end
  end

  test 'unmanaged applicant with a guardian relationship can still submit proof' do
    guardian = create(:constituent)
    create(:guardian_relationship, guardian_user: guardian, dependent_user: @user)

    assert_nil @application.reload.managing_guardian_id
    get constituent_portal_application_new_proof_path(application_id: @application.id, proof_type: 'income')
    assert_response :success

    post "/constituent_portal/applications/#{@application.id}/proofs/resubmit",
         params: { proof_type: 'income', income_proof: @valid_pdf }

    assert_redirected_to constituent_portal_application_path(@application)
    assert_equal 'not_reviewed', @application.reload.income_proof_status
    assert_nil @application.managing_guardian_id
    assert @application.income_proof.attached?
  end

  test 'named managing guardian cannot view the proof form after relationship removal even with a stale assignment' do
    dependent = create(:constituent, :with_address_and_phone)
    relationship = create(:guardian_relationship, guardian_user: @user, dependent_user: dependent)
    application = create(:application, :paper_rejected_proofs, user: dependent, managing_guardian: @user)
    relationship.destroy!

    get constituent_portal_application_new_proof_path(application_id: application.id, proof_type: 'income')

    assert_redirected_to constituent_portal_dashboard_path
  end

  test 'proof upload help shows the program phone number' do
    get constituent_portal_application_new_proof_path(application_id: @application.id, proof_type: 'income')

    assert_response :success
    assert_select "details a[href='tel:#{ProgramContact.support_phone.delete('-')}']", text: ProgramContact.support_phone
    assert_select "details a[href='mailto:#{ProgramContact.support_email}']", text: ProgramContact.support_email
    assert_select 'input[type="file"][aria-describedby~="income-hint"][aria-describedby~="file-description"]'
    assert_select '[data-document-upload-scans-url-value=?]', document_scans_path
  end

  test 'an application the constituent cannot reach redirects to the dashboard' do
    other_application = create(:application, :paper_rejected_proofs)

    get constituent_portal_application_new_proof_path(application_id: other_application.id, proof_type: 'income')

    assert_redirected_to constituent_portal_dashboard_path
    assert_equal 'Application not found', flash[:alert]
  end

  test 'a refused upload returns to the form with an actionable message and changes nothing' do
    header = "%PDF-1.4\n"
    oversized = ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new(header + ('x' * (ProofUploadFormats::PROOF_MAX_BYTES + 1 - header.bytesize))),
      filename: 'large.pdf', content_type: 'application/pdf'
    )

    assert_no_difference -> { Event.where(auditable: @application, action: 'proof_submitted').count } do
      post "/constituent_portal/applications/#{@application.id}/proofs/resubmit",
           params: { proof_type: 'income', income_proof: oversized.signed_id }
    end

    assert_response :unprocessable_content
    assert_equal I18n.t('documents.refused.too_large',
                        max_size: ProofUploadFormats.max_megabytes(:proof)), flash[:alert]
    assert_predicate @application.reload, :income_proof_status_rejected?
    # An oversized upload is not reusable, so the form offers no retained document
    assert_select 'input[name="income_proof_signed_id"]', count: 0
    assert_select 'input[type="file"][name="income_proof"]'
  end

  test 'a refused upload keeps an earlier usable upload for the next attempt' do
    usable = scanned_upload(fixture_file_upload('income_proof.pdf', 'application/pdf'),
                            user: @user, purpose: :proof, slot: 'income_proof')

    post "/constituent_portal/applications/#{@application.id}/proofs/resubmit",
         params: { proof_type: 'income', income_proof: fixture_file_upload('invalid.exe', 'application/octet-stream'),
                   income_proof_signed_id: usable.signed_id }

    assert_response :unprocessable_content
    assert_equal I18n.t('documents.refused.invalid_type'), flash[:alert]
    assert_select "input[name='income_proof_signed_id'][value='#{usable.signed_id}']"
    assert_select 'p[role="status"]', text: I18n.t('documents.upload.uploaded', filename: 'income_proof.pdf')

    post "/constituent_portal/applications/#{@application.id}/proofs/resubmit",
         params: { proof_type: 'income', income_proof_signed_id: usable.signed_id }

    assert_redirected_to constituent_portal_application_path(@application)
    assert_equal usable, @application.reload.income_proof.blob
  end

  private

  def assert_proof_access_denied(application, entrypoint)
    application.update!(id_proof_status: :rejected)
    original_state = application.reload.attributes
    original_attachments = ActiveStorage::Attachment.where(record: application).pluck(:id, :blob_id)

    %w[income residency id].each do |proof_type|
      %i[html json].each do |format|
        request_options = format == :json ? { as: :json } : {}

        assert_no_difference ['Event.count', 'Notification.count', 'ActiveStorage::Attachment.count', 'DocumentScan.count'] do
          assert_no_enqueued_jobs do
            if entrypoint == :form
              get constituent_portal_application_new_proof_path(application_id: application.id, proof_type: proof_type), **request_options
            else
              post "/constituent_portal/applications/#{application.id}/proofs/resubmit",
                   params: { proof_type: proof_type, "#{proof_type}_proof" => @valid_pdf }, **request_options
            end
          end
        end

        assert_redirected_to constituent_portal_dashboard_path
        assert_equal 'Application not found', flash[:alert]
        assert_equal original_state, application.reload.attributes
        assert_equal original_attachments, ActiveStorage::Attachment.where(record: application).pluck(:id, :blob_id)
      end
    end
  end
end
