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
      SecureRequestForm.stubs(:generate_public_token).returns(token)
      timeout_after_claim = lambda do |_delivery, context:|
        pending = @application.secure_request_forms.find(context.fetch('secure_request_form_id'))
        assert_predicate pending, :status_preparing_email?
        assert_nil SecureRequestForm.from_public_token(token)
        assert_predicate @paper.reload, :postal_request_open?
        @attempt = pending.email_delivery_attempts.create!(
          correlation_id: EmailDeliveryAttempt.correlation_for(context), recipient_key: EmailDeliveryAttempt.recipient_key(@recipient.email),
          destination: @recipient.email, server_id: '23', mail_action: context.fetch('mail_action'), attempted_at: Time.current
        )
        raise Postmark::TimeoutError
      end

      EmailDelivery.stub(:deliver_now!, timeout_after_claim) do
        post switch_path, params: { confirmation: confirmation }
      end
      assert_includes flash[:alert], 'Email acceptance could not be confirmed'
      assert_predicate @letter.reload, :pending?

      assert_no_emails { post switch_path, params: { confirmation: confirmation } }
      assert_predicate @paper.reload, :postal_request_open?

      @attempt.update!(state: 'accepted', provider_message_id: 'confirmed-provider-message', accepted_at: Time.current)
      assert_no_emails { post switch_path, params: { confirmation: confirmation } }
      assert_includes flash[:notice], 'Email accepted for delivery'
      assert_predicate @letter.reload, :canceled?
      assert_equal 'submitted', @attempt.reload.notification.delivery_status
      assert_predicate SecureRequestForm.from_public_token(token), :active_for_public_use?
    end

    private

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
