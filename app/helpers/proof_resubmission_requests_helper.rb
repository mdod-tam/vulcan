# frozen_string_literal: true

module ProofResubmissionRequestsHelper
  def show_secure_proof_resubmission_button?(application, proof_type, secure_request_forms: nil)
    proof_type = proof_type.to_s
    return false unless ProofReview.reviewable_proof_type?(proof_type)
    return false unless application.proof_request_issuable?(proof_type)

    forms = secure_request_forms || proof_secure_request_forms(application, proof_type)
    !(forms.any? { |form| proof_request_delivery_active?(form) } && proof_recovery_recipient_ids(forms).empty?)
  end

  def secure_proof_recipient_options(options, forms)
    return options unless forms.any? { |form| proof_request_delivery_active?(form) }

    recovery_ids = proof_recovery_recipient_ids(forms)
    options.select { |option| recovery_ids.include?(option[:recipient].id) }
  end

  def proof_recovery_recipient_ids(forms)
    latest_by_recipient = forms.group_by(&:recipient_id).values.map { |requests| requests.max_by { |form| [form.sent_at, form.id] } }
    revoked_ids = latest_by_recipient.select { |form| form.revoked? || (form.operator_revocable? && !proof_request_delivery_active?(form)) }
                                     .map(&:recipient_id)
    revoked_ids - forms.select { |form| proof_request_delivery_active?(form) }.map(&:recipient_id)
  end

  def proof_request_delivery_active?(form)
    form.recipient_channel_letter? ? form.postal_notice_outstanding? : form.active?
  end

  def secure_proof_resubmission_button_text(proof_type)
    "Send Secure #{proof_type.to_s.humanize} Upload Link"
  end

  def proof_secure_request_forms(application, proof_type)
    proof_type = proof_type.to_s
    return SecureRequestForm.none unless ProofReview.reviewable_proof_type?(proof_type)

    if application.association(:secure_request_forms).loaded?
      return application.secure_request_forms.select { |form| form.kind == "#{proof_type}_proof_resubmission" && !form.status_preparing_email? }
    end

    EmailDelivery::Visibility.preload(application.secure_request_forms
               .public_send("#{proof_type}_proof")
               .where.not(status: :preparing_email)
               .includes(:recipient, :delivery_owner)
               .order(sent_at: :desc))
  end

  def proof_secure_request_forms_label(proof_type)
    t("secure_proof_forms.proof_types.#{proof_type}",
      default: proof_type.to_s.humanize)
  end

  def secure_proof_email_switch_button(application, form, letter:)
    return unless form.postal_delivery_eligible?(application: application)

    candidate = Applications::SecureRequestRecipientResolver.new(
      application: application, recipient_ids: [form.recipient_id],
      channel_overrides: { form.recipient_id => :email }, permitted_channels: [:email]
    ).resolve.first
    return unless candidate&.success? && candidate.delivery_participants_eligible?

    stage = Applications::SecureRequestIssuance.preparing_email_switch_for(form, forms: application.secure_request_forms)
    expired_stage = stage if stage&.expired?
    confirmation = Applications::RequestProofResubmission.email_switch_confirmation(form, candidate, expired_stage: expired_stage)
    owner = secure_request_delivery_owner_label(candidate.email_owner, delivery_source: candidate.delivery_source)
    prompt = [
      "Send this proof request to #{candidate.email} for #{owner}?",
      (Applications::RequestProofResubmission::EMAIL_SWITCH_EXPIRED_WARNING if expired_stage),
      proof_email_switch_letter_warning(letter)
    ].compact.join(' ')

    action = expired_stage ? 'Send a new email' : 'Switch to email'
    button_to action, switch_to_email_admin_application_secure_request_form_path(application, form),
              params: { confirmation: confirmation }, class: 'btn btn-secondary btn-sm',
              form: { class: 'inline', data: { turbo_confirm: prompt, turbo_frame: '_top' } },
              aria: { label: secure_link_row_action_label(action, form, recipient: secure_request_issued_recipient_label(form)) }
  end

  private

  def proof_email_switch_letter_warning(letter)
    return 'The letter was put in outgoing mail. Sending email may give the recipient a second notice.' if letter&.mail_handoff_at?

    'The PDF was released for download. Check whether it was mailed, and discard any unused copies after the switch.' if letter&.released_at?
  end
end
