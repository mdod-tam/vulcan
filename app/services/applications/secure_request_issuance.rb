# frozen_string_literal: true

module Applications
  # Lock inventory, recipient resolution, and per-recipient replacement for applicant/guardian
  # proof and provider-info links. SecureFormReplacement owns cooldown, revocation, and token creation.
  # The caller keeps workflow validation and delivery inside/outside the lock, respectively.
  class SecureRequestIssuance
    IssuedRequest = Data.define(:secure_request_form, :raw_token, :notification_id)

    class Refused < StandardError
      attr_reader :reason

      def initialize(reason)
        @reason = reason
        super(reason.to_s)
      end
    end

    class CooldownActive < StandardError
      attr_reader :minutes

      def initialize(minutes)
        @minutes = minutes
        super('secure-request resend cooldown active')
      end
    end

    def initialize(application:, actor:, kind:, form_scope:, resend_of: nil)
      @integrity = SecureRequestIssuanceIntegrity.new(application: application, actor: actor, resend_of: resend_of)
      @kind = kind
      @form_scope = form_scope
    end

    def with_locked_context
      @integrity.with_locked_context do |context|
        @context = context
        raise Refused, :recipient_no_longer_eligible unless context.actor.admin? && context.actor.public_login_active?

        if context.resend_of&.recipient_channel_letter? &&
           (context.resend_of.application_id != context.application.id || context.resend_of.kind != @kind.to_s ||
             !context.resend_of.postal_delivery_eligible?(application: context.application))
          raise Refused, :request_conflict
        end

        yield context
      end
    end

    def resolve_recipients!(recipient_ids:, channel_overrides:, resend_channel: nil)
      repair_managing_guardian!
      candidates = recipient_resolver(recipient_ids, channel_overrides, resend_channel).resolve
      requested_count = Array(recipient_ids).compact_blank.size
      raise Refused, :unknown_recipient if recipient_ids.present? && @context.resend_of.blank? && candidates.size != requested_count

      raise Refused, candidates.find(&:failure_reason).failure_reason if candidates.any?(&:failure_reason)
      raise Refused, :no_recipient if candidates.blank?

      candidates.each { |candidate| candidate.recipient = @context.locked_users.fetch(candidate.recipient.id) }
      raise Refused, :recipient_no_longer_eligible unless candidates.all?(&:delivery_participants_eligible?)

      candidates
    end

    def preview_replacement(candidate)
      IssuedRequest.new(secure_request_form: SecureRequestForm.new(request_attributes(candidate)), raw_token: nil, notification_id: nil)
    end

    def replacement_snapshot(candidate)
      application = @context.application
      [application.updated_at, application.user.updated_at, candidate.recipient.updated_at,
       candidate.address_owner.id, candidate.address_owner.updated_at]
    end

    # The caller's issuance transaction also owns replacement revocations and tracking.
    def replace_request!(candidate:, request_batch_id:, notification_type:, tracking_metadata: {})
      open_requests = open_requests_for(candidate.recipient.id)
      prior_ids = open_requests.ids
      raise Refused, :request_conflict if @context.resend_of&.recipient_channel_letter? && prior_ids.exclude?(@context.resend_of.id)

      if @context.resend_of.blank? && open_requests.recipient_channel_letter.includes(:print_queue_items).any?(&:postal_notice_outstanding?)
        raise Refused, :request_conflict
      end

      issued = SecureFormReplacement.replace!(
        open: open_requests,
        actor: @context.actor,
        attributes: request_attributes(candidate),
        request_batch_id: request_batch_id
      )
      notification = track_request!(issued.secure_request_form, notification_type, tracking_metadata)
      Letters::Delivery.cancel_replaced_requests!(prior_ids, actor: @context.actor)
      IssuedRequest.new(secure_request_form: issued.secure_request_form, raw_token: issued.raw_token, notification_id: notification.id)
    end

    def self.preparing_email_switch_for(paper, forms:)
      batch_id = email_switch_batch_id(paper)
      return forms.find { |form| form.status_preparing_email? && form.request_batch_id == batch_id } if forms.loaded?

      forms.status_preparing_email.find_by(request_batch_id: batch_id)
    end

    def self.email_switch_batch_id(paper)
      "proof-email-switch-#{paper.id}"
    end

    def prepared_email_switch
      form = self.class.preparing_email_switch_for(@context.resend_of, forms: @context.application.secure_request_forms.lock)
      return unless form

      IssuedRequest.new(secure_request_form: form, raw_token: nil, notification_id: nil)
    end

    def prepare_email_switch!(candidate:, expired_stage: nil)
      expired_stage&.revoke!(actor: @context.actor, reason: :email_switch_expired)
      attributes = request_attributes(candidate).merge(
        status: :preparing_email, request_batch_id: self.class.email_switch_batch_id(@context.resend_of), expires_at: SecureFormPolicy.expires_at,
        sent_at: Time.current, requested_by: @context.actor
      )
      issued = SecureRequestForm.create_with_public_token!(attributes)
      IssuedRequest.new(secure_request_form: issued.secure_request_form, raw_token: issued.raw_token, notification_id: nil)
    end

    def activate_email_switch!(form, candidate:, tracking_metadata:)
      form.lock!
      unless form.status_preparing_email? && !form.expired? && form.recipient_id == candidate.recipient.id &&
             form.delivery_owner_id == candidate.email_owner.id && form.recipient_email == candidate.email &&
             form.delivery_source == candidate.delivery_source.to_s
        raise Refused, :request_conflict
      end

      paper = @context.resend_of
      paper.revoke!(actor: @context.actor, reason: :replacement_request)
      Letters::Delivery.cancel_closed_requests!([paper.id], actor: @context.actor)
      form.update!(status: :sent, sent_at: Time.current, expires_at: SecureFormPolicy.expires_at)
      notice = track_request!(form, 'proof_resubmission_requested', tracking_metadata)
      form.email_delivery_attempts.find_each { |attempt| attempt.update!(notification: notice) }
      notice.record_delivery_handoff!(channel: :email)
    end

    private

    def track_request!(form, notification_type, tracking_metadata)
      notification = NotificationService.create_and_deliver!(
        type: notification_type,
        recipient: form.recipient,
        actor: @context.actor,
        notifiable: @context.application,
        metadata: tracking_notification_metadata(form).merge(tracking_metadata),
        channel: form.recipient_channel.to_sym,
        audit: true,
        deliver: false
      )
      raise Refused, :request_conflict unless notification

      notification
    end

    def recipient_resolver(recipient_ids, channel_overrides, resend_channel)
      resend = @context.resend_of
      SecureRequestRecipientResolver.new(
        application: @context.application,
        recipient_ids: resend.present? ? [resend.recipient_id] : recipient_ids,
        channel_overrides: resend.present? ? { resend.recipient_id => resend_channel || resend.recipient_channel } : channel_overrides,
        known_recipients: @context.known_recipients,
        guardian_relationships: @context.guardian_relationships
      )
    end

    def repair_managing_guardian!
      application = @context.application
      relationships = @context.guardian_relationships
      return if application.managing_guardian_id.present? || relationships.empty?

      raise Refused, :needs_managing_guardian unless relationships.one?

      application.update!(managing_guardian_id: relationships.first.guardian_id)
      AuditEventService.log(action: 'managing_guardian_assigned', actor: @context.actor, auditable: application,
                            metadata: { guardian_id: application.managing_guardian_id, operation_id: SecureRandom.uuid })
    end

    def open_requests_for(recipient_id)
      SecureRequestForm.public_send("open_#{@form_scope}_for_recipient",
                                    application_id: @context.application.id, recipient_id: recipient_id)
    end

    def tracking_notification_metadata(form)
      {
        secure_request_form_id: form.id,
        application_id: form.application_id,
        recipient_id: form.recipient_id,
        recipient_role: form.recipient_role,
        recipient_channel: form.recipient_channel,
        requested_recipient_channel: form.recipient_channel,
        delivery_owner_id: form.delivery_owner_id,
        delivery_source: form.delivery_source,
        request_batch_id: form.request_batch_id,
        expires_at: form.expires_at.iso8601
      }.compact
    end

    def request_attributes(candidate)
      {
        application: @context.application,
        kind: @kind,
        recipient: candidate.recipient,
        recipient_email: candidate.email,
        recipient_phone: candidate.phone,
        recipient_channel: candidate.channel,
        recipient_role: candidate.recipient_role,
        recipient_relationship_type: candidate.recipient_relationship_type,
        delivery_owner: candidate.delivery_owner,
        delivery_source: candidate.delivery_source&.to_s
      }
    end
  end
end
