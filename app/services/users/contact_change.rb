# frozen_string_literal: true

module Users
  # Account changes promote a verified primary contact. Staff corrections to dependent
  # correspondence share the proof requirement without promoting a login identifier.
  class ContactChange
    STAFF_PROOF_FIELDS = %i[identity_verified association_verified method reference].freeze

    def self.primary_attributes_changed?(user, attributes)
      attrs = attributes.to_h.stringify_keys
      (attrs.key?('email') && User.normalize_email(attrs['email']) != user.email) ||
        (attrs.key?('phone') && normalized_phone(attrs['phone']) != user.phone) ||
        (attrs.key?('phone_type') && (User.phone_types.key(attrs['phone_type']) || attrs['phone_type']) != user.phone_type)
    end

    def self.normalized_phone(value)
      value.present? ? PhoneNumber.normalize(value) || value.to_s.strip : nil
    end

    def initialize(user:, actor:, session:, token:)
      @user = user
      @actor = actor
      @session = session
      @token = token
    end

    def request!(attributes)
      row = nil
      User.transaction do
        lock_users!
        require_self!
        cancel_pending!
        row = build_request(attributes)
        row.prepare_requested_deliveries!
        row.save!
        audit!('account_contact_change_requested', row)
      end
      row
    end

    def complete!(row)
      User.transaction do
        lock_users!
        require_self!
        row.lock!
        row.require_current!(locked_user: @user)
        raise ContactChangeRequest::Refused unless row.session_id == @session.id && row.ready? && !row.staff_assistance?

        promote!(row)
      end
      row
    end

    def resend!(row)
      User.transaction do
        lock_users!
        require_self!
        row.lock!
        row.require_current!(locked_user: @user)
        raise ContactChangeRequest::Refused unless row.session_id == @session.id

        row.prepare_requested_deliveries!
        row.save!
      end
      row
    end

    def confirm_sms!(row, code:)
      authorize_request!(row)
      result = TwilioVerifyService.check_verification(row.proposed_value, code, verification_sid: row.sms_verification_sid,
                                                                                purpose: :contact_change, owner: row.sms_owner)
      raise ContactChangeRequest::Refused unless result[:success] && result[:status] == 'approved'

      User.transaction do
        lock_users!
        require_self!
        row.lock!
        row.require_current!(locked_user: @user)
        raise ContactChangeRequest::Refused unless row.session_id == @session.id && row.sms? && row.sms_expires_at&.future?

        row.update!(new_confirmed_at: Time.current)
        audit!('account_contact_ownership_confirmed', row, proof: 'sms')
      end
      row
    end

    def send_sms!(row)
      authorize_request!(row)
      raise ContactChangeRequest::Refused unless row.sms?

      result = TwilioVerifyService.send_verification(row.proposed_value, purpose: :contact_change, owner: row.sms_owner, locale: row.locale)
      raise ContactChangeRequest::Refused unless result[:success] && result[:verification_sid].present?

      User.transaction do
        lock_users!
        require_self!
        row.lock!
        row.require_current!(locked_user: @user)
        row.update!(sms_verification_sid: result[:verification_sid],
                    sms_expires_at: [row.expires_at, Time.zone.at(result.fetch(:code_expires_at))].min)
      end
      row
    end

    def staff_update!(attributes, verification:)
      rows = []
      User.transaction do
        lock_users!
        authorize_staff!(verification)
        raise ContactChangeRequest::Refused if @user.synthetic_dependent_account?

        cancel_pending!
        changes = contact_changes(attributes)
        @user.update!(attributes.except('email', 'phone', 'phone_type'))
        changes.each do |attrs|
          row = build_request(attrs)
          row.old_confirmation_required = false
          row.new_confirmed_at = Time.current
          row.old_confirmed_at = Time.current
          row.save!
          promote!(row, proof: staff_proof_metadata(verification))
          rows << row
        end
      end
      rows
    end

    def staff_correct_correspondence!(email:, phone:, version:, verification:)
      User.transaction do
        lock_users!
        authorize_staff!(verification)
        raise Session::AuthenticationRequired unless @session.mfa_verified?(token: @token, user: @actor)
        raise ContactChangeRequest::Refused unless @user.correctable_dependent_contact?
        raise ContactChangeRequest::Refused unless version == @user.updated_at.utc.iso8601(6)

        changes = correspondence_changes(email, phone)
        @user.update!(changes)
        channels = []
        channels << :email if changes.key?(:dependent_email)
        channels << :sms if changes.key?(:dependent_phone)
        revoked = revoke_superseded_requests(channels)
        AuditEventService.log(action: 'dependent_correspondence_corrected', actor: @actor, auditable: @user,
                              metadata: { operation_id: SecureRandom.uuid, fields: changes.keys, revoked_requests: revoked,
                                          verification: staff_proof_metadata(verification) })
        revoked
      end
    end

    def authorize_request!(row)
      User.transaction do
        lock_users!
        require_self!
        row.lock!
        row.require_current!(locked_user: @user)
        raise ContactChangeRequest::Refused unless row.session_id == @session.id
      end
    end

    private

    def lock_users!
      users = User.lock_for_merge_integrity!(@user, @actor)
      @user = users.fetch(@user.id)
      @actor = users.fetch(@actor.id)
      @session.require_recent_authentication!(token: @token, user: @actor)
    end

    def require_self!
      raise ContactChangeRequest::Refused unless @actor.id == @user.id && @user.public_login_active?
    end

    def build_request(attributes)
      attrs = attributes.to_h.with_indifferent_access
      kind = attrs[:kind].to_s
      row = ContactChangeRequest.new(user: @user, session: @session, kind: kind,
                                     old_value: kind == 'email' ? @user.email : @user.phone,
                                     proposed_value: attrs[:proposed_value], phone_type: attrs[:phone_type],
                                     notification_email: @user.real_email? ? @user.email : nil,
                                     locale: (@user.effective_message_locale || I18n.default_locale).to_s,
                                     security_version: @user.security_version,
                                     old_confirmation_required: kind == 'email' && !@user.second_factor_enabled?,
                                     expires_at: ContactChangeRequest::LIFETIME.from_now)
      row.validate!
      raise ContactChangeRequest::Refused if row.proposed_value == row.old_value && (kind == 'email' || row.phone_type == @user.phone_type)

      row
    end

    def contact_changes(attributes)
      changes = []
      changes << { kind: 'email', proposed_value: attributes['email'] } if attributes.key?('email') && User.normalize_email(attributes['email']) != @user.email
      if (attributes.key?('phone') && self.class.normalized_phone(attributes['phone']) != @user.phone) ||
         (attributes.key?('phone_type') && attributes['phone_type'] != @user.phone_type)
        changes << { kind: 'phone', proposed_value: attributes.fetch('phone', @user.phone),
                     phone_type: attributes.fetch('phone_type', @user.phone_type) }
      end
      changes
    end

    def promote!(row, proof: nil)
      attributes = if row.kind == 'email'
                     { email: row.proposed_value }
                   else
                     { phone: row.proposed_value, phone_type: row.proposed_value.present? ? row.phone_type : 'contact_email' }
                   end
      @user.update!(attributes)
      @user.advance_security_version!
      row.completed_at = Time.current
      row.prepare_completed_deliveries!
      row.save!
      sessions_count = @user.sessions.count
      audit!('account_contact_change_completed', row, revoked_sessions_count: sessions_count, verification: proof)
      @user.sessions.reload.each(&:destroy!)
    end

    def cancel_pending!
      ContactChangeRequest.unresolved.where(user_id: @user.id).find_each do |row|
        row.update!(canceled_at: Time.current)
        audit!('account_contact_change_canceled', row)
      end
    end

    def correspondence_changes(email, phone)
      changes = {}
      if email.present?
        email = User.normalize_email(email)
        raise ContactChangeRequest::Refused unless User.real_email_address?(email) && email.length <= 254
        raise ContactChangeRequest::Refused if User.exists_with_email?(email, excluding_id: @user.id)

        changes[:dependent_email] = email unless email == User.normalize_email(@user.dependent_email)
      end
      if phone.present?
        phone = PhoneNumber.normalize(phone)
        raise ContactChangeRequest::Refused unless PhoneNumber.real?(phone)
        raise ContactChangeRequest::Refused if User.exists_with_phone?(phone, excluding_id: @user.id)

        changes[:dependent_phone] = phone unless phone == PhoneNumber.normalize(@user.dependent_phone)
      end
      raise ContactChangeRequest::Refused if changes.empty?

      changes
    end

    # The old mailbox or phone may already have a working link. Do not retarget a sent request.
    def revoke_superseded_requests(channels)
      SecureRequestForm.where(recipient_id: @user.id, recipient_channel: channels, status: %i[sent preparing_email],
                              submitted_at: nil, revoked_at: nil)
                       .order(:id).lock.to_a.count { |form| form.revoke!(actor: @actor, reason: :correspondence_corrected) }
    end

    def authorize_staff!(verification)
      raise ContactChangeRequest::Refused unless @actor.admin? && @actor.id != @user.id
      raise ContactChangeRequest::Refused if @user.merged? || @user.system_audit_account? || @user.admin?

      require_staff_proof!(verification)
    end

    def require_staff_proof!(verification)
      data = verification.to_h.with_indifferent_access
      unless [true, '1'].include?(data[:identity_verified]) && [true, '1'].include?(data[:association_verified]) &&
             data[:method].to_s.strip.length.between?(3, 120) && data[:reference].to_s.strip.length.between?(3, 240)
        raise ContactChangeRequest::Refused
      end
    end

    def staff_proof_metadata(verification)
      data = verification.to_h.with_indifferent_access
      { method: data[:method].to_s.strip, reference: data[:reference].to_s.strip,
        identity_verified: true, new_contact_association_verified: true }
    end

    def audit!(action, row, **extra)
      AuditEventService.log(action: action, actor: @actor, auditable: @user,
                            metadata: { operation_id: "contact-change:#{row.id}:#{action}", contact_change_request_id: row.id, kind: row.kind,
                                        target_digest: AuthRateLimit.contact_digest(row.proposed_value) }.merge(extra))
    end
  end
end
