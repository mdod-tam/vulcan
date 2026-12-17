# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'application_notifications_proof_received', format: :text, locale: 'es') do |template|
  template.subject = 'Documento Recibido'
  template.description = 'Enviado cuando se ha recibido un documento enviado por el solicitante y está esperando revisión.'
  template.body = <<~TEXT
    {{ header_text }}

    Hola, {{ user_first_name }},

    Recibimos su comprobante de {{ proof_type_formatted }}. Le avisaremos cuando terminemos de revisarlo.

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text user_first_name proof_type_formatted footer_text],
    'optional' => %w[organization_name]
  }
  template.version = 1
end
Rails.logger.debug 'Seeded application_notifications_proof_received_es (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
