# frozen_string_literal: true

require 'test_helper'

module Admin
  class ApplicationProofResubmissionRequestsControllerTest < ActionDispatch::IntegrationTest
    setup do
      ensure_system_audit_actor!
      @admin = create(:admin)
      @recipient = create(:constituent, communication_preference: :letter)
      @application = create(:application, user: @recipient, status: :awaiting_proof)
      result = Applications::RequestProofResubmission.new(application: @application, actor: @admin, proof_type: :id).call
      assert_predicate result, :success?
      @paper = result.data.fetch(:secure_request_forms).sole
      @letter = @paper.print_queue_items.sole
      sign_in_for_integration_test(@admin, bypass_mfa_enrollment: true)
    end

    test 'switch keeps the same recipient and closes the unused paper request after email handoff' do
      confirmation, form = switch_confirmation
      assert_includes form['data-turbo-confirm'], @recipient.email

      assert_emails 1 do
        post switch_path, params: { confirmation: confirmation }
      end

      assert_response :see_other
      assert_includes flash[:notice], 'Email accepted for delivery'
      assert_predicate @paper.reload, :revoked?
      assert_predicate @letter.reload, :canceled?
      email_request = @application.secure_request_forms.id_proof.open_requests.sole
      assert_predicate email_request, :recipient_channel_email?
      assert_equal @recipient.id, email_request.recipient_id
      assert_equal @recipient.id, email_request.delivery_owner_id
      assert_equal [@recipient.email], ActionMailer::Base.deliveries.last.to
      assert Notification.where(action: 'proof_resubmission_requested', recipient: @recipient, notifiable: @application)
                         .with_delivery_handoff.exists?(delivery_status: :submitted)

      assert_no_emails { post switch_path, params: { confirmation: confirmation } }
      assert_response :see_other
    end

    test 'known email rejection keeps an unreleased letter available for printing' do
      confirmation, = switch_confirmation
      ApplicationNotificationsMailer.expects(:proof_requested).returns(stub(deliver_now: false))

      assert_no_difference('Notification.count') do
        post switch_path, params: { confirmation: confirmation }
      end

      assert_response :see_other
      assert_includes flash[:alert], 'The paper request stays open.'
      assert_predicate @paper.reload, :postal_request_open?
      assert_predicate @letter.reload, :pending?
      assert_nil @letter.released_at
      assert_empty @application.secure_request_forms.status_preparing_email
    end

    test 'an unexpected error before an attempt is recorded reports app frames and retires the failed stage' do
      confirmation, = switch_confirmation
      failure = NoMethodError.new('private email and token')
      failure.set_backtrace(["#{Rails.root.join('app/services/applications/request_proof_resubmission.rb')}:140:in 'deliver_email'"])
      reports = []
      reporter = ->(error, handled:, context:) { reports << [error, handled, context] }

      Rails.error.stub(:report, reporter) do
        EmailDelivery.stub(:deliver_now!, ->(*, **) { raise failure }) do
          assert_no_emails { post switch_path, params: { confirmation: confirmation } }
        end
      end

      assert_includes flash[:alert], 'Email could not be sent'
      assert_predicate @paper.reload, :postal_request_open?
      stage = @application.secure_request_forms.recipient_channel_email.sole
      assert_predicate stage, :revoked?
      event = Event.where(action: stage.revocation_audit_action)
                   .find_by!("metadata->>'secure_request_form_id' = ?", stage.id.to_s)
      assert_equal 'delivery_failure', event.metadata.fetch('reason')
      error, handled, context = reports.sole
      assert handled
      assert_equal 'NoMethodError', error.message
      assert_includes error.backtrace.join, 'app/services/applications/request_proof_resubmission.rb'
      assert_equal [stage.id], context.fetch(:secure_request_form_ids)
    end

    test 'a stale warning prevents the switch after another staff action releases the PDF' do
      old_confirmation, = switch_confirmation
      post release_admin_print_queue_path(@letter)
      assert_response :success

      assert_no_emails { post switch_path, params: { confirmation: old_confirmation } }
      assert_includes flash[:alert], 'Review the current email destination and letter status'
      assert_predicate @paper.reload, :postal_request_open?

      current_confirmation, form = switch_confirmation
      assert_includes form['data-turbo-confirm'], 'The PDF was released for download'
      assert_emails 1 do
        post switch_path, params: { confirmation: current_confirmation }
      end

      assert_predicate @paper.reload, :revoked?
      assert_predicate @letter.reload, :downloaded_copy_to_resolve?
    end

    test 'an unconfirmed handoff cannot send twice and a later provider receipt completes the switch' do
      confirmation, = switch_confirmation
      token = 'staged-email-test-token'
      attempt = leave_switch_waiting(confirmation, token: token)
      assert_includes flash[:alert], 'Email acceptance could not be confirmed'
      assert_predicate @letter.reload, :pending?

      assert_no_emails { post switch_path, params: { confirmation: confirmation } }
      assert_predicate @paper.reload, :postal_request_open?

      attempt.update!(state: 'accepted', provider_message_id: 'confirmed-provider-message', accepted_at: Time.current)
      assert_no_emails { post switch_path, params: { confirmation: confirmation } }
      assert_includes flash[:notice], 'Email accepted for delivery'
      assert_predicate @letter.reload, :canceled?
      assert_equal 'submitted', attempt.reload.notification.delivery_status
      assert_predicate SecureRequestForm.from_public_token(token), :active_for_public_use?
    end

    { 'without a receipt' => false, 'with a late receipt' => true }.each do |scenario, late_receipt|
      test "an expired email switch #{scenario} requires confirmation of a new send" do
        confirmation, = switch_confirmation
        old_token = 'expired-email-switch-token'
        attempt = leave_switch_waiting(confirmation, token: old_token)
        expired_stage = attempt.origin
        expired_stage.update!(expires_at: 2.minutes.from_now.change(usec: 0))
        old_confirmation, = switch_confirmation

        travel_to(expired_stage.expires_at) do
          attempt.update!(state: 'accepted', provider_message_id: 'late-provider-message', accepted_at: Time.current) if late_receipt

          assert_no_emails { post switch_path, params: { confirmation: old_confirmation } }
          assert_includes flash[:alert], 'Its link expired'
          assert_predicate @paper.reload, :postal_request_open?
          assert_predicate @letter.reload, :pending?

          new_confirmation, form = switch_confirmation
          assert_equal 'Send a new email', form.at_css('button').text
          assert_includes form['data-turbo-confirm'], @recipient.email
          assert_includes form['data-turbo-confirm'], 'The earlier email may have arrived. Its link expired.'

          new_token = 'replacement-email-switch-token'
          SecureRequestForm.stub(:generate_public_token, new_token) do
            assert_emails(1) { post switch_path, params: { confirmation: new_confirmation } }
          end

          assert_predicate expired_stage.reload, :revoked?
          assert_not_predicate SecureRequestForm.from_public_token(old_token), :active_for_public_use?
          assert_predicate SecureRequestForm.from_public_token(new_token), :active_for_public_use?
          assert_nil attempt.reload.notification_id
          assert_predicate @paper.reload, :revoked?
          assert_predicate @letter.reload, :canceled?
          event = Event.where(action: expired_stage.revocation_audit_action)
                       .find_by!("metadata->>'secure_request_form_id' = ?", expired_stage.id.to_s)
          assert_equal 'email_switch_expired', event.metadata.fetch('reason')
        end
      end
    end

    private

    def leave_switch_waiting(confirmation, token:)
      attempt = nil
      timeout_after_claim = lambda do |_delivery, context:|
        pending = @application.secure_request_forms.find(context.fetch('secure_request_form_id'))
        assert_predicate pending, :status_preparing_email?
        assert_nil SecureRequestForm.from_public_token(token)
        assert_predicate @paper.reload, :postal_request_open?
        attempt = pending.email_delivery_attempts.create!(
          correlation_id: EmailDeliveryAttempt.correlation_for(context), recipient_key: EmailDeliveryAttempt.recipient_key(@recipient.email),
          destination: @recipient.email, server_id: '23', mail_action: context.fetch('mail_action'), attempted_at: Time.current
        )
        raise Postmark::TimeoutError
      end

      SecureRequestForm.stub(:generate_public_token, token) do
        EmailDelivery.stub(:deliver_now!, timeout_after_claim) do
          post switch_path, params: { confirmation: confirmation }
        end
      end
      attempt
    end

    def switch_path
      switch_to_email_admin_application_secure_request_form_path(@application, @paper)
    end

    def switch_confirmation
      get admin_application_path(@application)
      assert_response :success
      form = css_select("form[action='#{switch_path}']").sole
      [form.at_css('input[name=confirmation]')['value'], form]
    end
  end
end
