# frozen_string_literal: true

require 'test_helper'

module Applications
  class RequestProofResubmissionTest < ActiveSupport::TestCase
    include ActiveSupport::Testing::TimeHelpers
    include ProofResubmissionTestHelper

    setup do
      ensure_system_audit_actor!
      @actor = create(:admin)
      @application = create(:application, :in_progress)
      Current.paper_context = true
      @proof_review = create_rejected_proof_review_without_auto_resubmission(
        application: @application,
        admin: @actor,
        proof_type: :income,
        rejection_reason: 'Missing income details'
      )
      Current.paper_context = false
      @application.income_proof.purge if @application.income_proof.attached?
      @mailer_delivery = mock('proof-resubmission-mailer-delivery')
      @mailer_delivery.stubs(:deliver_now).returns(true)
      ApplicationNotificationsMailer.stubs(:proof_rejected).returns(@mailer_delivery)
      ApplicationNotificationsMailer.stubs(:proof_requested).returns(@mailer_delivery)
    end

    teardown do
      Current.reset
    end

    test 'nonrequired income proof cannot issue a request for either missing or rejected proof' do
      @application.update!(income_proof_required: false)
      @mailer_delivery.expects(:deliver_now).never

      %w[not_reviewed rejected].each do |proof_status|
        @application.update!(income_proof_status: proof_status)
        assert_not @application.proof_requestable_via_secure_form?(:income)
        assert_not @application.proof_resubmittable_via_portal?(:income)

        result = nil
        assert_no_difference ['SecureRequestForm.count', 'Notification.count', 'Event.count'] do
          result = RequestProofResubmission.new(application: @application, actor: @actor, proof_type: :income).call
        end
        assert_predicate result, :failure?
      end
    end

    test 'an archived application cannot issue a request for a rejected proof' do
      @application.update_columns(status: Application.statuses[:archived])
      @mailer_delivery.expects(:deliver_now).never

      assert_not @application.proof_requestable_via_secure_form?(:income)

      result = nil
      assert_no_difference ['SecureRequestForm.count', 'Notification.count', 'Event.count'] do
        result = RequestProofResubmission.new(application: @application, actor: @actor, proof_type: :income).call
      end
      assert_predicate result, :failure?
    end

    test 'delivery confirmation is the exact decision handoff and survives link expiry' do
      assert_not RequestProofResubmission.delivery_confirmed_for_review?(@proof_review)

      @mailer_delivery.expects(:deliver_now).returns(true)
      result = RequestProofResubmission.new(application: @application, actor: @actor, proof_type: :income).call
      assert_predicate result, :success?

      assert RequestProofResubmission.delivery_confirmed_for_review?(@proof_review.reload)
      form = result.data.fetch(:secure_request_forms).first
      notice = Notification.find_by!(action: 'proof_resubmission_requested', notifiable: @application)
      assert_equal @proof_review.id, notice.metadata['proof_review_id']
      assert_equal 'submitted', notice.delivery_status
      assert_equal 'email', notice.metadata['actual_delivery_channel']
      travel_to(form.expires_at + 1.second) do
        assert_not form.reload.active?
        assert RequestProofResubmission.delivery_confirmed_for_review?(@proof_review)
      end
      other_review = create(:proof_review, :rejected, application: @application, admin: @actor, proof_type: :income)
      assert_not RequestProofResubmission.delivery_confirmed_for_review?(other_review)
    end

    test 'delivery_confirmed_for_review? is false when delivery failed and form was revoked' do
      @mailer_delivery.stubs(:deliver_now).raises(StandardError, 'smtp failed')

      result = RequestProofResubmission.new(application: @application, actor: @actor, proof_type: :income).call

      assert_not result.success?
      assert_predicate result.data.fetch(:secure_request_forms).first.reload, :revoked?
      assert_not RequestProofResubmission.delivery_confirmed_for_review?(@proof_review.reload)
    end

    test 'creates proof request notification and delivers proof rejection email immediately' do
      @mailer_delivery.expects(:deliver_now).returns(true)

      result = RequestProofResubmission.new(application: @application, actor: @actor, proof_type: :income).call

      assert_predicate result, :success?
      form = result.data.fetch(:secure_request_forms).first
      assert_predicate form, :kind_income_proof_resubmission?
      assert_predicate form, :recipient_channel_email?

      notification = Notification.find_by!(
        notifiable: @application,
        action: 'proof_resubmission_requested',
        recipient: @application.user
      )
      assert_equal form.id, notification.metadata.fetch('secure_request_form_id')
      assert_equal 'income', notification.metadata.fetch('proof_type')
      assert_equal 'rejected', notification.metadata.fetch('proof_request_display_mode')
      assert_equal 'Missing income details', notification.metadata.fetch('rejection_reason')
      assert_not notification.metadata.key?('rejection_reason_code'), 'a reviewed document carries no none_provided marker'
      assert_not notification.metadata.key?('secure_upload_url')
    end

    test 'a none provided rejection is marked on the request so history can say not provided' do
      Current.paper_context = true
      travel 1.minute do
        create_rejected_proof_review_without_auto_resubmission(
          application: @application, admin: @actor, proof_type: :income,
          rejection_reason: 'No income proof was provided with this application.', rejection_reason_code: 'none_provided'
        )
      end
      Current.paper_context = false

      result = RequestProofResubmission.new(application: @application, actor: @actor, proof_type: :income).call

      assert_predicate result, :success?
      notification = Notification.find_by!(notifiable: @application, action: 'proof_resubmission_requested', recipient: @application.user)
      assert_equal 'none_provided', notification.metadata.fetch('rejection_reason_code')
    end

    test 'creates proof request when rejected attachment is still awaiting purge' do
      @application.update!(income_proof_status: :rejected)
      @application.income_proof.attach(
        io: StringIO.new('rejected proof still attached'),
        filename: 'rejected-income.pdf',
        content_type: 'application/pdf'
      )
      assert_predicate @application.income_proof, :attached?

      @mailer_delivery.expects(:deliver_now).returns(true)

      result = RequestProofResubmission.new(application: @application, actor: @actor, proof_type: :income).call

      assert_predicate result, :success?
      form = result.data.fetch(:secure_request_forms).first
      assert_predicate form, :kind_income_proof_resubmission?
    end

    test 'creates proof request for rejected residency status without matching proof review' do
      application = create(:application, :in_progress, residency_proof_status: :rejected)
      application.residency_proof.attach(
        io: StringIO.new('rejected proof still attached'),
        filename: 'rejected-residency.pdf',
        content_type: 'application/pdf'
      )
      assert_empty application.proof_reviews.where(proof_type: :residency, status: :rejected)

      ApplicationNotificationsMailer.expects(:proof_rejected).never
      ApplicationNotificationsMailer
        .expects(:proof_requested)
        .with(
          application,
          :residency,
          secure_upload_url: regexp_matches(/secure_proof_form/),
          recipient: application.user,
          secure_request_form: kind_of(SecureRequestForm),
          letter_recipient: application.user
        )
        .returns(@mailer_delivery)
      @mailer_delivery.expects(:deliver_now).returns(true)

      result = RequestProofResubmission.new(application: application, actor: @actor, proof_type: :residency).call

      assert_predicate result, :success?
      form = result.data.fetch(:secure_request_forms).first
      assert_predicate form, :kind_residency_proof_resubmission?
      notification = Notification.find_by!(notifiable: application, action: 'proof_resubmission_requested')
      assert_equal 'residency', notification.metadata.fetch('proof_type')
      assert_equal 'rejected', notification.metadata.fetch('proof_request_display_mode')
      assert_not notification.metadata.key?('rejection_reason')
    end

    test 'issued proof resubmission request appears in application audit logs' do
      result = RequestProofResubmission.new(application: @application, actor: @actor, proof_type: :income).call

      assert_predicate result, :success?
      notification = Notification.find_by!(
        notifiable: @application,
        action: 'proof_resubmission_requested',
        recipient: @application.user
      )

      with_mocked_attachments do
        logs = AuditLogBuilder.new(@application).build_deduplicated_audit_logs
        assert_includes logs, notification
      end
    end

    test 'an unrelated inactive guardian does not block proof issuance to an eligible selected recipient' do
      active_guardian = create(:constituent)
      inactive_guardian = create(:constituent, status: :inactive)
      create(:guardian_relationship, guardian_user: active_guardian, dependent_user: @application.user)
      create(:guardian_relationship, guardian_user: inactive_guardian, dependent_user: @application.user)
      @application.update!(managing_guardian: active_guardian)

      result = RequestProofResubmission.new(
        application: @application,
        actor: @actor,
        proof_type: :income,
        recipient_ids: [@application.user_id]
      ).call

      assert_predicate result, :success?
      assert_equal [@application.user_id], result.data.fetch(:secure_request_forms).map(&:recipient_id)
    end

    test 'different failures in one proof request do not recommend a blanket email retry' do
      guardian = create(:constituent)
      create(:guardian_relationship, guardian_user: guardian, dependent_user: @application.user, relationship_type: 'Parent')
      @application.update!(managing_guardian: guardian)
      @mailer_delivery.expects(:deliver_now).twice.raises(EmailDelivery::RetryableFailure).then.raises(Postmark::InactiveRecipientError.new(406))

      result = RequestProofResubmission.new(application: @application, actor: @actor, proof_type: :income,
                                            recipient_ids: [@application.user_id, guardian.id]).call

      assert_predicate result, :failure?
      assert_equal 2, result.data[:failed_recipient_ids].size
      assert_equal I18n.t('admin.proof_reviews.create.resubmission_not_delivered'), result.message
    end

    test 'delivery error reporting identifies failure without secure proof upload urls' do
      raw_url = 'https://example.test/secure_proof_form?token=raw-proof-token'
      @mailer_delivery.stubs(:deliver_now).raises(StandardError, "smtp rendered #{raw_url}")

      if Rails.respond_to?(:error)
        Rails.error.expects(:report).with do |reported_error, handled:, context:|
          handled == true &&
            reported_error.message == 'StandardError' &&
            reported_error.backtrace.blank? &&
            reported_error.message.exclude?(raw_url) &&
            reported_error.message.exclude?('raw-proof-token') &&
            context[:error_class] == 'StandardError' &&
            context[:proof_type] == 'income' &&
            context[:secure_request_form_ids].present?
        end
      end

      result = RequestProofResubmission.new(application: @application, actor: @actor, proof_type: :income).call

      assert_not result.success?
      assert_predicate result.data.fetch(:secure_request_forms).first.reload, :revoked?
    end

    test 'a delivery failure reaches the log with ids and the error class but no secure proof upload url or token' do
      raw_url = 'https://example.test/secure_proof_form?token=raw-proof-token'
      @mailer_delivery.stubs(:deliver_now).raises(StandardError, "smtp rendered #{raw_url}")
      output = StringIO.new

      Rails.stub(:logger, ActiveSupport::Logger.new(output)) do
        RequestProofResubmission.new(application: @application, actor: @actor, proof_type: :income).call
      end

      assert_includes output.string, 'StandardError context={"error_class":"StandardError","secure_request_form_ids":['
      assert_includes output.string, '"proof_type":"income"'
      assert_not_includes output.string, 'raw-proof-token'
      assert_not_includes output.string, raw_url
    end

    test 'delivers proof rejection email to resolved guardian recipient' do
      guardian = create(:constituent, first_name: 'Guardian')
      dependent = create(:constituent, first_name: 'Dependent')
      create(:guardian_relationship, guardian_user: guardian, dependent_user: dependent, relationship_type: 'Parent')
      application = create(:application, :in_progress, user: dependent, managing_guardian: guardian)
      Current.paper_context = true
      proof_review = create_rejected_proof_review_without_auto_resubmission(
        application: application,
        admin: @actor,
        proof_type: :income,
        rejection_reason: 'Missing income details'
      )
      Current.paper_context = false
      application.income_proof.purge if application.income_proof.attached?

      @mailer_delivery.expects(:deliver_now).returns(true)
      ApplicationNotificationsMailer
        .expects(:proof_rejected)
        .with(
          application,
          proof_review,
          secure_upload_url: regexp_matches(/secure_proof_form/),
          recipient: guardian,
          secure_request_form: kind_of(SecureRequestForm),
          letter_recipient: guardian
        )
        .returns(@mailer_delivery)

      result = RequestProofResubmission.new(application: application, actor: @actor, proof_type: :income).call

      assert_predicate result, :success?
      form = result.data.fetch(:secure_request_forms).first
      assert_equal guardian, form.recipient
      assert_equal guardian, Notification.find_by!(notifiable: application, action: 'proof_resubmission_requested').recipient
    end

    test 'default proof resubmission follows separate dependent effective email path' do
      guardian = create(:constituent, email: "guardian.proof.#{SecureRandom.hex(3)}@example.com")
      dependent_email = "dependent.proof.#{SecureRandom.hex(3)}@example.com"
      dependent = create(:constituent, email: dependent_email, dependent_email: dependent_email)
      create(:guardian_relationship, guardian_user: guardian, dependent_user: dependent, relationship_type: 'Parent')
      application = create(:application, :in_progress,
                           user: dependent,
                           managing_guardian: guardian,
                           income_proof_status: :rejected)
      Current.paper_context = true
      create_rejected_proof_review_without_auto_resubmission(
        application: application,
        admin: @actor,
        proof_type: :income,
        rejection_reason: 'Missing income details'
      )
      Current.paper_context = false
      application.income_proof.purge if application.income_proof.attached?

      result = RequestProofResubmission.new(application: application, actor: @actor, proof_type: :income).call

      assert_predicate result, :success?
      form = result.data.fetch(:secure_request_forms).first
      assert_equal dependent, form.recipient
      assert_equal dependent_email, form.recipient_email
      assert_equal dependent, Notification.find_by!(notifiable: application, action: 'proof_resubmission_requested').recipient
    end

    test 'explicit multi-recipient proof resubmission creates one request per selected recipient' do
      guardian = create(:constituent)
      dependent = create(:constituent, dependent_email: guardian.email)
      create(:guardian_relationship, guardian_user: guardian, dependent_user: dependent, relationship_type: 'Parent')
      application = create(:application, :in_progress,
                           user: dependent,
                           managing_guardian: guardian,
                           income_proof_status: :rejected)
      Current.paper_context = true
      create_rejected_proof_review_without_auto_resubmission(
        application: application,
        admin: @actor,
        proof_type: :income,
        rejection_reason: 'Missing income details'
      )
      Current.paper_context = false
      application.income_proof.purge if application.income_proof.attached?

      result = assert_difference('SecureRequestForm.count', 2) do
        RequestProofResubmission.new(
          application: application,
          actor: @actor,
          proof_type: :income,
          recipient_ids: [dependent.id, guardian.id]
        ).call
      end

      assert_predicate result, :success?
      forms = result.data.fetch(:secure_request_forms)
      assert_equal [dependent.id, guardian.id], forms.map(&:recipient_id)
      assert_equal 1, forms.map(&:request_batch_id).uniq.size
      assert_equal [dependent.id, guardian.id],
                   Notification.where(notifiable: application, action: 'proof_resubmission_requested').order(:id).pluck(:recipient_id)
    end

    test 'sms request sends token-safe SMS and records requested channel' do
      @application.user.update!(phone: '410-555-0100', phone_type: 'text', communication_preference: 'email')
      SmsService.expects(:send_message).with(
        @application.user.phone,
        regexp_matches(/secure_proof_form/),
        sensitive: true,
        action: 'SmsService#proof_resubmission',
        delivery_context: has_entries('mail_action' => 'SmsService#proof_resubmission', 'channel' => 'sms'),
        context: has_entries(
          application_id: @application.id,
          recipient_id: @application.user_id,
          recipient_channel: 'sms'
        )
      ).returns(true)

      result = RequestProofResubmission.new(
        application: @application,
        actor: @actor,
        proof_type: :income,
        channel_overrides: { @application.user_id => 'sms' }
      ).call

      assert_predicate result, :success?
      form = result.data.fetch(:secure_request_forms).first
      notification = Notification.find_by!(
        notifiable: @application,
        action: 'proof_resubmission_requested',
        recipient: @application.user
      )
      assert_predicate form, :recipient_channel_sms?
      assert_equal 'sms', notification.metadata.fetch('channel')
      assert_equal 'sms', notification.metadata.fetch('recipient_channel')
      assert_equal 'sms', notification.metadata.fetch('requested_recipient_channel')
    end

    test 'resend after cooldown revokes prior link and creates replacement' do
      first_result = RequestProofResubmission.new(application: @application, actor: @actor, proof_type: :income).call
      original = first_result.data.fetch(:secure_request_forms).first

      travel_to original.sent_at + 2.hours do
        result = RequestProofResubmission.new(
          application: @application,
          actor: @actor,
          proof_type: :income,
          resend_of: original
        ).call

        assert_predicate result, :success?
      end

      assert_predicate original.reload, :revoked?
      assert_equal 1, SecureRequestForm.open_income_proof_for_recipient(
        application_id: @application.id,
        recipient_id: @application.user_id
      ).count
    end

    test 'public recovery is neutral during cooldown' do
      first_result = RequestProofResubmission.new(application: @application, actor: @actor, proof_type: :income).call
      original = first_result.data.fetch(:secure_request_forms).first

      result = RequestProofResubmission.new(
        application: @application,
        actor: @actor,
        proof_type: :income,
        resend_of: original,
        public_recovery: true
      ).call

      assert_predicate result, :success?
      assert_predicate original.reload, :status_sent?
    end

    test 'public recovery delivers the replacement without returning a bearer URL' do
      @mailer_delivery.expects(:deliver_now).once

      result = RequestProofResubmission.new(
        application: @application,
        actor: @actor,
        proof_type: :income,
        recipient_ids: [@application.user_id],
        public_recovery: true
      ).call

      assert_predicate result, :success?
      assert_not result.data.key?(:secure_upload_url)
      assert_equal 1, result.data.fetch(:secure_request_forms).size
    end

    test 'fails when proof type is unsupported' do
      result = RequestProofResubmission.new(
        application: @application,
        actor: @actor,
        proof_type: :disability_certification
      ).call

      assert_not result.success?
      assert_equal I18n.t('applications.proof_resubmission.messages.invalid_proof_type', locale: @actor.effective_locale),
                   result.message
    end

    test 'creates proof request and delivers generic proof request email when proof is still missing' do
      application = create(:application, :in_progress, id_proof_status: :not_reviewed)

      @mailer_delivery.expects(:deliver_now).returns(true)
      ApplicationNotificationsMailer
        .expects(:proof_requested)
        .with(
          application,
          :id,
          secure_upload_url: regexp_matches(/secure_proof_form/),
          recipient: application.user,
          secure_request_form: kind_of(SecureRequestForm),
          letter_recipient: application.user
        )
        .returns(@mailer_delivery)

      result = RequestProofResubmission.new(
        application: application,
        actor: @actor,
        proof_type: :id
      ).call

      assert_predicate result, :success?
      form = result.data.fetch(:secure_request_forms).first
      assert_predicate form, :kind_id_proof_resubmission?
      notification = Notification.find_by!(notifiable: application, action: 'proof_resubmission_requested')
      assert_equal 'id', notification.metadata.fetch('proof_type')
      assert_equal 'requested', notification.metadata.fetch('proof_request_display_mode')
      assert_not notification.metadata.key?('rejection_reason')
    end

    test 'stale rejected proof review does not force rejected request snapshot or email' do
      application = create(:application, :in_progress, id_proof_status: :not_reviewed)
      create_rejected_proof_review_without_auto_resubmission(
        application: application,
        admin: @actor,
        proof_type: :id,
        rejection_reason: 'Old blurry upload'
      )
      # The review factory attaches the proof with a direct row, so this object's attachment cache is stale.
      application.reload
      application.update!(id_proof_status: :not_reviewed)
      application.id_proof.purge if application.id_proof.attached?

      ApplicationNotificationsMailer.expects(:proof_rejected).never
      ApplicationNotificationsMailer
        .expects(:proof_requested)
        .with(
          application,
          :id,
          secure_upload_url: regexp_matches(/secure_proof_form/),
          recipient: application.user,
          secure_request_form: kind_of(SecureRequestForm),
          letter_recipient: application.user
        )
        .returns(@mailer_delivery)
      @mailer_delivery.expects(:deliver_now).returns(true)

      result = RequestProofResubmission.new(
        application: application,
        actor: @actor,
        proof_type: :id
      ).call

      assert_predicate result, :success?
      notification = Notification.find_by!(notifiable: application, action: 'proof_resubmission_requested')
      assert_equal 'requested', notification.metadata.fetch('proof_request_display_mode')
      assert_not notification.metadata.key?('rejection_reason')
    end

    test 'paper application with email preference sends secure proof request email with upload url' do
      application = create(:application, :in_progress, id_proof_status: :not_reviewed, submission_method: :paper)
      application.user.update!(communication_preference: :email)

      @mailer_delivery.expects(:deliver_now).returns(true)
      ApplicationNotificationsMailer
        .expects(:proof_requested)
        .with(
          application,
          :id,
          secure_upload_url: regexp_matches(/secure_proof_form/),
          recipient: application.user,
          secure_request_form: kind_of(SecureRequestForm),
          letter_recipient: application.user
        )
        .returns(@mailer_delivery)

      result = RequestProofResubmission.new(
        application: application,
        actor: @actor,
        proof_type: :id
      ).call

      assert_predicate result, :success?
      assert_predicate result.data.fetch(:secure_request_forms).first, :recipient_channel_email?
    end

    test 'letter preference proof request does not pass bearer url to mailer' do
      application = create(:application, :in_progress, id_proof_status: :not_reviewed)
      application.user.update!(communication_preference: :letter)

      @mailer_delivery.expects(:deliver_now).returns(true)
      ApplicationNotificationsMailer
        .expects(:proof_requested)
        .with(
          application,
          :id,
          secure_upload_url: nil,
          recipient: application.user,
          secure_request_form: kind_of(SecureRequestForm),
          letter_recipient: application.user
        )
        .returns(@mailer_delivery)

      result = RequestProofResubmission.new(
        application: application,
        actor: @actor,
        proof_type: :id
      ).call

      assert_predicate result, :success?
      assert_predicate result.data.fetch(:secure_request_forms).first, :recipient_channel_letter?
    end

    test 'fails when proof upload request is not needed' do
      application = create(:application, :in_progress, id_proof_status: :approved)

      result = RequestProofResubmission.new(
        application: application,
        actor: @actor,
        proof_type: :id
      ).call

      assert_not result.success?
      assert_equal I18n.t('applications.proof_resubmission.messages.request_not_needed', locale: @actor.effective_locale),
                   result.message
    end

    test 'staff resend during cooldown fails without creating replacement' do
      first_result = RequestProofResubmission.new(application: @application, actor: @actor, proof_type: :income).call
      original = first_result.data.fetch(:secure_request_forms).first

      result = assert_no_difference('SecureRequestForm.count') do
        RequestProofResubmission.new(
          application: @application,
          actor: @actor,
          proof_type: :income,
          resend_of: original
        ).call
      end

      assert_not result.success?
      assert_match(/minute/, result.message)
      assert_predicate original.reload, :status_sent?
    end

    test 'staff can send a replacement immediately after manually revoking the latest proof request' do
      application = create(:application, :in_progress, id_proof_status: :not_reviewed)
      original = create(
        :secure_request_form,
        :revoked,
        application: application,
        recipient: application.user,
        kind: :id_proof_resubmission,
        sent_at: Time.current
      )

      @mailer_delivery.expects(:deliver_now).returns(true)

      result = assert_difference('SecureRequestForm.count', 1) do
        RequestProofResubmission.new(
          application: application,
          actor: @actor,
          proof_type: :id
        ).call
      end

      assert_predicate result, :success?
      assert_predicate original.reload, :status_revoked?
      replacement = result.data.fetch(:secure_request_forms).first
      assert_predicate replacement, :kind_id_proof_resubmission?
      assert_predicate replacement, :status_sent?
    end

    test 'explicit email override stays email even when the recipient prefers letters' do
      @application.user.update!(communication_preference: 'letter')
      delivery = mock('proof-mailer-delivery')
      delivery.expects(:deliver_now).returns(true)
      ApplicationNotificationsMailer
        .expects(:proof_rejected)
        .with(
          @application,
          @proof_review,
          secure_upload_url: regexp_matches(/secure_proof_form/),
          recipient: @application.user,
          secure_request_form: kind_of(SecureRequestForm),
          letter_recipient: @application.user
        )
        .returns(delivery)

      result = RequestProofResubmission.new(
        application: @application,
        actor: @actor,
        proof_type: :income,
        channel_overrides: { @application.user_id => 'email' }
      ).call

      assert_predicate result, :success?
      assert_predicate result.data.fetch(:secure_request_forms).first, :recipient_channel_email?
    end

    test 'forged sms override for a voice phone fails without creating anything' do
      @application.user.update!(phone_type: 'voice')
      SmsService.expects(:send_message).never

      result = assert_no_difference(['SecureRequestForm.count', 'Notification.count']) do
        RequestProofResubmission.new(
          application: @application,
          actor: @actor,
          proof_type: :income,
          channel_overrides: { @application.user_id => 'sms' }
        ).call
      end

      assert_not result.success?
      assert_equal I18n.t('applications.proof_resubmission.messages.invalid_channel_override',
                          locale: @actor.effective_locale),
                   result.message
    end

    test 'no-route recipient fails before any form notification or delivery' do
      Current.paper_context = true
      user = create(:constituent, email: nil, phone: nil, communication_preference: 'letter')
      Current.paper_context = false
      user.update_columns(physical_address_1: nil, city: nil, state: nil, zip_code: nil)
      application = create(:application, :in_progress, id_proof_status: :not_reviewed, user: user)
      ApplicationNotificationsMailer.expects(:proof_requested).never
      SmsService.expects(:send_message).never

      result = assert_no_difference(['SecureRequestForm.count', 'Notification.count']) do
        RequestProofResubmission.new(application: application, actor: @actor, proof_type: :id).call
      end

      assert_not result.success?
      assert_equal I18n.t('applications.proof_resubmission.messages.no_contact_path',
                          locale: @actor.effective_locale),
                   result.message
    end

    test 'a merged recipient fails closed and never redirects the request to the survivor' do
      @application.user.update_columns(merged_into_user_id: create(:constituent).id)

      result = assert_no_difference('SecureRequestForm.count') do
        RequestProofResubmission.new(application: @application, actor: @actor, proof_type: :income).call
      end

      assert_not result.success?
      assert_equal I18n.t('applications.proof_resubmission.messages.recipient_no_longer_eligible',
                          locale: @actor.effective_locale),
                   result.message
    end

    test 'address-only constituent receives a letter proof request printed to the address owner' do
      Current.paper_context = true
      user = create(:constituent, email: nil, phone: nil, communication_preference: 'letter')
      Current.paper_context = false
      application = create(:application, :in_progress, id_proof_status: :not_reviewed, user: user)
      ApplicationNotificationsMailer.unstub(:proof_requested)
      SmsService.expects(:send_message).never

      result = assert_difference('PrintQueueItem.count', 1) do
        RequestProofResubmission.new(application: application, actor: @actor, proof_type: :id).call
      end

      assert_predicate result, :success?
      assert_predicate result.data.fetch(:secure_request_forms).first, :recipient_channel_letter?
      assert_equal user.id, PrintQueueItem.last.constituent_id
    end

    test 'resend fails closed when the historical email channel is no longer deliverable' do
      original = RequestProofResubmission.new(application: @application, actor: @actor, proof_type: :income).call
                                         .data.fetch(:secure_request_forms).first
      @application.user.update_column(:email, nil)

      result = assert_no_difference(['SecureRequestForm.count', 'Notification.count']) do
        travel_to original.sent_at + 2.hours do
          RequestProofResubmission.new(
            application: @application,
            actor: @actor,
            proof_type: :income,
            resend_of: original
          ).call
        end
      end

      assert_not result.success?
      assert_equal I18n.t('applications.proof_resubmission.messages.invalid_channel_override',
                          locale: @actor.effective_locale),
                   result.message
      assert_predicate original.reload, :status_sent?
      assert_not original.revoked?
    end

    test 'resend keeps the historical channel but snapshots the current email' do
      original = RequestProofResubmission.new(application: @application, actor: @actor, proof_type: :income).call
                                         .data.fetch(:secure_request_forms).first
      new_email = "moved.#{SecureRandom.hex(3)}@example.com"
      @application.user.update!(email: new_email)

      result = nil
      travel_to original.sent_at + 2.hours do
        result = RequestProofResubmission.new(
          application: @application,
          actor: @actor,
          proof_type: :income,
          resend_of: original
        ).call
      end

      assert_predicate result, :success?
      replacement = result.data.fetch(:secure_request_forms).first
      assert_predicate replacement, :recipient_channel_email?
      assert_equal new_email, replacement.recipient_email
      assert_predicate original.reload, :revoked?
    end

    test 'dependent proof request fails closed when the guardian contact owner is suspended' do
      _guardian, dependent, application = build_dependent_proof_application
      application.managing_guardian.update!(status: :suspended)

      result = assert_no_difference('SecureRequestForm.count') do
        RequestProofResubmission.new(application: application, actor: @actor, proof_type: :income,
                                     recipient_ids: [dependent.id]).call
      end

      assert_not result.success?
      # Defaults reject owner-ineligible routes as :no_contact_path before form creation.
      # Explicit overrides and resends reach the locked eligibility test and return :recipient_no_longer_eligible.
      assert_equal I18n.t('applications.proof_resubmission.messages.no_contact_path',
                          locale: @actor.effective_locale),
                   result.message
    end

    test 'dependent proof resend fails closed when the guardian contact owner was suspended after issuance' do
      _guardian, dependent, application = build_dependent_proof_application
      original = RequestProofResubmission.new(application: application, actor: @actor, proof_type: :income,
                                              recipient_ids: [dependent.id]).call
                                         .data.fetch(:secure_request_forms).first
      assert_predicate original, :recipient_channel_email?

      application.managing_guardian.update!(status: :suspended)

      result = assert_no_difference('SecureRequestForm.count') do
        travel_to original.sent_at + 2.hours do
          RequestProofResubmission.new(application: application, actor: @actor, proof_type: :income,
                                       resend_of: original).call
        end
      end

      assert_not result.success?
      assert_equal I18n.t('applications.proof_resubmission.messages.recipient_no_longer_eligible',
                          locale: @actor.effective_locale),
                   result.message
      assert_predicate original.reload, :status_sent?
      assert_not original.revoked?
    end

    test 'persists resolver delivery ownership on the form and notification metadata' do
      guardian, dependent, application = build_dependent_proof_application

      result = RequestProofResubmission.new(application: application, actor: @actor, proof_type: :income,
                                            recipient_ids: [dependent.id]).call

      assert_predicate result, :success?
      form = result.data.fetch(:secure_request_forms).first
      assert_equal guardian, form.delivery_owner
      assert_equal 'managing_guardian', form.delivery_source

      # AuditLogBuilder includes this notification action without consulting the audited flag.
      # The notification owns the durable audit of delivery.
      notification = Notification.find_by!(notifiable: application, action: 'proof_resubmission_requested',
                                           recipient: dependent)
      assert_equal guardian.id, notification.metadata['delivery_owner_id']
      assert_equal 'managing_guardian', notification.metadata['delivery_source']
    end

    private

    # Active dependent with a rejected income proof and guardian-owned contact and address.
    # Returns [guardian, dependent, application].
    def build_dependent_proof_application
      guardian = create(:constituent, email: "guardian.proof.#{SecureRandom.hex(4)}@example.com")
      dependent = create(
        :constituent,
        email: "dependent.proof.#{SecureRandom.hex(4)}@system.matvulcan.local",
        dependent_email: guardian.email
      )
      create(:guardian_relationship, guardian_user: guardian, dependent_user: dependent,
                                     relationship_type: 'Parent')
      application = create(:application, :in_progress, user: dependent, managing_guardian: guardian)
      Current.paper_context = true
      create_rejected_proof_review_without_auto_resubmission(
        application: application,
        admin: @actor,
        proof_type: :income,
        rejection_reason: 'Missing income details'
      )
      Current.paper_context = false
      application.income_proof.purge if application.income_proof.attached?
      [guardian, dependent, application]
    end
  end
end
