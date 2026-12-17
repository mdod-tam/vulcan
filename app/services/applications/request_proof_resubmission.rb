# frozen_string_literal: true

module Applications
  class RequestProofResubmission < BaseService
    include SecureFormLocaleResolver
    include SecureRequestDeliveryPolicy

    MESSAGE_SCOPE = 'applications.proof_resubmission.messages'
    PROOF_KIND_BY_TYPE = {
      id: :id_proof_resubmission,
      residency: :residency_proof_resubmission,
      income: :income_proof_resubmission
    }.freeze

    EMAIL_SWITCH_NOT_CONFIRMED = 'Email acceptance could not be confirmed. The paper request stays open.'
    EMAIL_SWITCH_COMMIT_UNCONFIRMED = 'Email was accepted, but the switch could not be confirmed. Review the request before trying again.'
    EMAIL_SWITCH_EXPIRED_WARNING = 'The earlier email may have arrived. Its link expired.'

    class StaleEmailSwitch < StandardError; end

    attr_reader :application, :actor, :proof_type, :recipient_ids, :channel_overrides, :resend_of, :public_recovery

    # rubocop:disable-next Metrics/ParameterLists
    def initialize(application:, actor:, proof_type:, recipient_ids: nil, channel_overrides: {}, resend_of: nil,
                   public_recovery: false, proof_review: nil)
      super()
      @application = application
      @actor = actor
      @proof_type = proof_type.to_sym
      @recipient_ids = recipient_ids
      @channel_overrides = channel_overrides
      @resend_of = resend_of
      @public_recovery = public_recovery
      @proof_review = proof_review
      return unless proof_review
      return if proof_review.application_id == application.id && proof_review.proof_type == proof_type.to_s && proof_review.status_rejected?

      raise ArgumentError, 'The rejection decision must belong to this application and proof'
    end

    def self.delivery_warning(code)
      key = case code
            when 'inactive_recipient' then :inactive_recipient
            when 'temporary' then :temporary_delivery_failure
            else :resubmission_not_delivered
            end
      I18n.t(key, scope: 'admin.proof_reviews.create', locale: :en)
    end

    def self.delivery_confirmed_for_review?(proof_review)
      proof_type = proof_review.proof_type.to_sym
      return false unless PROOF_KIND_BY_TYPE.key?(proof_type)

      # Link expiry and submission do not undo a recorded delivery handoff. This does not prove receipt.
      Notification.where(action: 'proof_resubmission_requested', notifiable: proof_review.application)
                  .where("metadata->>'proof_review_id' = ?", proof_review.id.to_s)
                  .with_delivery_handoff.exists?
    end

    def call
      with_recipient_issuance_errors do
        Letters::Delivery.reconcile_pending!(scope: PrintQueueItem.unreleased.where(application_id: application.id)) unless resend_of
        return failure(message(:invalid_proof_type)) unless proof_kind
        return failure(message(:request_not_needed)) unless requestable_proof_state?

        send_requests do
          # Repeat the preliminary proof-state check under the issuance lock.
          raise SecureRequestIssuance::Refused, :request_not_needed unless requestable_proof_state?
          raise SecureRequestIssuance::Refused, :request_not_needed if @proof_review && !@proof_review.current_rejection?(application: application)
        end
      end
    end

    def self.email_switch_confirmation(form, candidate, expired_stage: nil)
      form.signed_id(purpose: email_switch_purpose(form, candidate, expired_stage), expires_in: 30.minutes)
    end

    def self.current_email_switch_confirmation?(confirmation, form, candidate, expired_stage:)
      SecureRequestForm.find_signed(confirmation, purpose: email_switch_purpose(form, candidate, expired_stage))&.id == form.id
    end

    def self.email_switch_purpose(form, candidate, expired_stage)
      letter = form.print_queue_items.max_by(&:id)
      details = [
        'proof_email_switch', form.id, candidate.email_owner.id, candidate.delivery_source,
        EmailDeliveryAttempt.recipient_key(candidate.email), letter&.id, letter&.released_at,
        letter&.printed_at, letter&.mail_handoff_at, letter&.mail_discarded_at, letter&.canceled_at
      ]
      details << expired_stage.id if expired_stage
      details.join(':')
    end
    private_class_method :email_switch_purpose

    def switch_to_email(confirmation:)
      accepted = false
      delivery = nil
      result = with_recipient_issuance_errors do
        delivery = prepare_email_switch(confirmation)
        return delivery_denial_result([]) unless delivery

        submission = submit_prepared_email(delivery)
        return failure('Email could not be sent. The paper request stays open.') if submission == :rejected
        return failure(EMAIL_SWITCH_NOT_CONFIRMED) unless submission == :accepted

        accepted = true
        with_email_switch_candidate do |candidate|
          issuance.activate_email_switch!(delivery.secure_request_form, candidate: candidate, tracking_metadata: proof_tracking_metadata)
        end
        success('Email accepted for delivery. Paper request closed.')
      end
      return result unless accepted && result.failure?

      failure(EMAIL_SWITCH_COMMIT_UNCONFIRMED)
    rescue StaleEmailSwitch => e
      failure(e.message)
    rescue ActiveRecord::ActiveRecordError => e
      report_delivery_failure(e, [delivery].compact, include_backtrace: true)
      failure(accepted ? EMAIL_SWITCH_COMMIT_UNCONFIRMED : EMAIL_SWITCH_NOT_CONFIRMED)
    end

    private

    def prepare_email_switch(confirmation)
      with_email_switch_candidate do |candidate|
        issued = issuance.prepared_email_switch
        stage = issued&.secure_request_form
        expired_stage = stage if stage&.expired?
        verify_email_switch_confirmation!(confirmation, candidate, expired_stage: expired_stage)
        next build_delivery(issued, candidate) if issued && !expired_stage

        if delivery_denied_for?(candidate)
          denied_candidates << candidate
          next
        end

        build_delivery(issuance.prepare_email_switch!(candidate: candidate, expired_stage: expired_stage), candidate)
      end
    end

    def verify_email_switch_confirmation!(confirmation, candidate, expired_stage:)
      return if self.class.current_email_switch_confirmation?(confirmation, resend_of, candidate, expired_stage: expired_stage)

      message = if expired_stage
                  "#{EMAIL_SWITCH_EXPIRED_WARNING} Review the destination and choose Send a new email."
                else
                  'Review the current email destination and letter status before switching.'
                end
      raise StaleEmailSwitch, message
    end

    def with_email_switch_candidate
      validate = lambda do
        raise SecureRequestIssuance::Refused, :request_conflict unless resend_of&.recipient_channel_letter? && requestable_proof_state?
      end
      with_delivery_candidates(validate, resend_channel: :email) { |candidates| yield candidates.sole }
    end

    def submit_prepared_email(delivery)
      # A repeat may finish a submitted request, but the original token exists only in the sending request.
      return email_switch_acceptance_recorded?(delivery) ? :accepted : :unconfirmed if delivery.raw_token.nil?

      mail = deliver_email(delivery)
      return :accepted if mail&.perform_deliveries && (!mail.delivery_method.is_a?(Mail::Postmark) || mail['X-PM-Message-Id'].present?)

      raise EmailDelivery::NotAccepted
    rescue StandardError => e
      report_delivery_failure(e, [delivery], include_backtrace: true)
      return :accepted if email_switch_acceptance_recorded?(delivery)

      attempts = delivery.secure_request_form.email_delivery_attempts.to_a
      return :unconfirmed unless attempts.all?(&:retryable?)

      delivery.secure_request_form.revoke!(actor: actor, reason: :delivery_failure)
      :rejected
    end

    def email_switch_acceptance_recorded?(delivery)
      form = delivery.secure_request_form
      attempts = form.email_delivery_attempts.where(recipient_key: EmailDeliveryAttempt.recipient_key(form.recipient_email))
      attempts.where.not(provider_message_id: nil).or(attempts.where.not(accepted_at: nil)).exists?
    end

    def notify_admins_of_income_request(form)
      return unless proof_type == :income && application.status_approved?

      notices = Notification.where(action: 'income_proof_update_requested', notifiable: application)
                            .where("metadata->>'request_batch_id' = ?", form.request_batch_id)
      User.admins.find_each do |admin|
        next if notices.exists?(recipient_id: admin.id)

        NotificationService.create_and_deliver!(type: 'income_proof_update_requested', recipient: admin, actor: actor,
                                                notifiable: application, deliver: false,
                                                metadata: { secure_request_form_id: form.id, request_batch_id: form.request_batch_id })
      end
    end

    def issuance
      @issuance ||= SecureRequestIssuance.new(
        application: application,
        actor: actor,
        resend_of: resend_of,
        kind: proof_kind,
        form_scope: "#{proof_type}_proof"
      )
    end

    def proof_kind
      PROOF_KIND_BY_TYPE[proof_type]
    end

    def latest_rejection_review
      @latest_rejection_review ||= begin
        reviews = application.proof_reviews
        reviews.where(proof_type: proof_type, status: :rejected)
               .recent
               .first
      end
    end

    def requestable_proof_state?
      application.proof_request_issuable?(proof_type)
    end

    def current_proof_status
      application.public_send("#{proof_type}_proof_status")
    end

    def create_delivery(candidate, request_batch_id)
      issued = issuance.replace_request!(
        candidate: candidate, request_batch_id: request_batch_id, notification_type: 'proof_resubmission_requested',
        tracking_metadata: proof_tracking_metadata
      )
      notify_admins_of_income_request(issued.secure_request_form)
      build_delivery(issued, candidate)
    end

    def proof_tracking_metadata
      {
        proof_type: proof_type.to_s,
        proof_review_id: proof_request_rejected? ? latest_rejection_review&.id : nil,
        proof_request_display_mode: proof_request_display_mode,
        rejection_reason: proof_request_rejection_reason,
        rejection_reason_code: proof_request_rejection_reason_code
      }.compact
    end

    def build_delivery(issued, candidate)
      Delivery.new(
        secure_request_form: issued.secure_request_form,
        raw_token: issued.raw_token,
        candidate: candidate,
        proof_review: proof_request_rejected? ? latest_rejection_review : nil,
        context: authorization_for(candidate).last,
        notification_id: issued.notification_id
      )
    end

    def proof_request_display_mode
      proof_request_rejected? ? 'rejected' : 'requested'
    end

    def proof_request_rejected?
      current_proof_status == 'rejected'
    end

    def proof_request_rejection_reason
      return unless proof_request_rejected?

      latest_rejection_review&.rejection_reason
    end

    def proof_request_rejection_reason_code
      return unless proof_request_rejected?

      latest_rejection_review&.rejection_reason_code
    end

    def deliver_email(delivery)
      # deliver_now keeps the raw bearer URL out of Active Job arguments.
      context = delivery_context_for(delivery)
      context['secure_request_form_id'] = delivery.secure_request_form.id if delivery.secure_request_form.status_preparing_email?
      EmailDelivery.deliver_now!(
        proof_request_mail(
          delivery,
          secure_upload_url: secure_url_for(delivery.raw_token)
        ),
        context: context
      )
    end

    def delivery_mail_action
      proof_request_rejected? ? 'ApplicationNotificationsMailer#proof_rejected' : 'ApplicationNotificationsMailer#proof_requested'
    end

    def sms_action = 'SmsService#proof_resubmission'

    def deliver_letter(delivery, finalize_request: nil)
      mailer = finalize_request ? ApplicationNotificationsMailer.with(finalize_letter_request: finalize_request) : ApplicationNotificationsMailer
      EmailDelivery.deliver_now!(proof_request_mail(delivery, secure_upload_url: nil, mailer: mailer), context: delivery_context_for(delivery))
    end

    def delivery_failure_context(error, deliveries)
      context = super.merge(proof_type: proof_type.to_s)
      return context if context[:configuration_error] || context[:recipient_channels] != ['email']

      context.merge(email_failure: email_failure_code(error))
    end

    def email_failure_code(error)
      return 'inactive_recipient' if error.is_a?(Postmark::InactiveRecipientError)
      return 'temporary' if error.is_a?(EmailDelivery::RetryableFailure) || EmailDelivery::RetryableFailure.transient?(error)

      'unknown'
    end

    def delivery_failure_result(data)
      return super if public_recovery || data[:failed_recipient_channels].exclude?('email')

      # Mixed failures need a status check before staff retry any recipient.
      codes = data[:delivery_failures].pluck(:email_failure).uniq
      code = codes.size == 1 ? codes.first : 'unknown'
      failure(self.class.delivery_warning(code), data.merge(delivery_failure_code: code))
    end

    def public_recovery_message = message(:resent, user: resend_of&.recipient || actor)

    def secure_url_for(raw_token)
      SecureFormPolicy.public_url(:secure_proof_form_url, raw_token)
    end

    def sms_message(secure_url, secure_request_form)
      locale = secure_request_form.delivery_locale

      I18n.t(
        'secure_proof_forms.sms.message',
        locale: locale,
        secure_url: secure_url,
        proof_type: I18n.t("secure_proof_forms.proof_types.#{proof_type}", locale: locale),
        hours: SecureFormPolicy.link_expiration_hours
      )
    end

    # The mailer must use the form's channel and encrypted contact snapshot, not the recipient's preferences.
    # letter_recipient supplies the resolver's address owner for print delivery.
    def proof_request_mail(delivery, secure_upload_url:, mailer: ApplicationNotificationsMailer)
      if delivery.proof_review.present?
        mailer.proof_rejected(
          application,
          delivery.proof_review,
          secure_upload_url: secure_upload_url,
          recipient: delivery.secure_request_form.recipient,
          secure_request_form: delivery.secure_request_form,
          letter_recipient: delivery.candidate.address_owner
        )
      else
        mailer.proof_requested(
          application,
          proof_type,
          secure_upload_url: secure_upload_url,
          recipient: delivery.secure_request_form.recipient,
          secure_request_form: delivery.secure_request_form,
          letter_recipient: delivery.candidate.address_owner
        )
      end
    end
  end
end
