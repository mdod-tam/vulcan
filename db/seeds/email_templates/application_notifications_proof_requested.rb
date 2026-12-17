# frozen_string_literal: true

template = EmailTemplate.find_or_initialize_by(name: 'application_notifications_proof_requested', format: :text, locale: 'en')
template.subject = 'Action Needed: Please Submit Your {{ proof_type_formatted }}'
template.description = 'Sent when staff requests a proof document, including updated income proof.'
template.body = <<~TEXT
  {{ header_text }}

  Dear {{ constituent_full_name }},

  {{ request_explanation }}

  {{ default_options_text }}

  {{ footer_text }}
TEXT
template.variables = {
  'required' => %w[header_text constituent_full_name proof_type_formatted default_options_text footer_text request_explanation],
  'optional' => %w[organization_name secure_upload_url]
}
template.version = 2
template.save! if template.new_record? || template.changed?
Rails.logger.debug 'Seeded application_notifications_proof_requested (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
