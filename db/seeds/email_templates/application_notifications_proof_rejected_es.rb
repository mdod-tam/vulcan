# frozen_string_literal: true

template = EmailTemplate.find_or_initialize_by(name: 'application_notifications_proof_rejected', format: :text, locale: 'es')
template.subject = 'Acción requerida: envíe un documento corregido'
template.description = 'Enviado cuando se ha rechazado un documento específico enviado por el solicitante.'
template.body = <<~TEXT
  {{ header_text }}

  Estimado/a {{ constituent_full_name }},

  Revisamos su {{ proof_type_formatted }}.

  {{ request_explanation }}

  Motivo por el que no pudimos aceptar este documento:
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
Rails.logger.debug 'Seeded application_notifications_proof_rejected_es (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
