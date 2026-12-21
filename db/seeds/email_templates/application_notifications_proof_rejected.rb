# frozen_string_literal: true

template = EmailTemplate.find_or_initialize_by(name: 'application_notifications_proof_rejected', format: :text, locale: 'en')
template.subject = 'Action Needed: Please Submit a Corrected Document'
template.description = 'Sent when a specific piece of documentation submitted by the applicant has been rejected.'
template.body = <<~TEXT
  {{ header_text }}

  Dear {{ constituent_full_name }},

  We reviewed your {{ proof_type_formatted }}.

  {{ request_explanation }}

  Reason we could not accept this document:
  {{ rejection_reason }}
  {{ additional_instructions }}

  {{ remaining_attempts_message_text }}

  {{ default_options_text }}

  {{ archived_message_text }}

  {{ footer_text }}
TEXT
template.variables = {
  'required' => %w[header_text constituent_full_name proof_type_formatted rejection_reason footer_text request_explanation],
  'optional' => %w[organization_name secure_upload_url remaining_attempts_message_text additional_instructions default_options_text archived_message_text]
}
template.version = 4
template.save! if template.new_record? || template.changed?
Rails.logger.debug 'Seeded application_notifications_proof_rejected (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
