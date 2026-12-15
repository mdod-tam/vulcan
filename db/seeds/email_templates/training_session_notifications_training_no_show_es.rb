# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'training_session_notifications_training_no_show', format: :text, locale: 'es') do |template|
  template.subject = 'Ausencia en Sesión de Entrenamiento'
  template.description = 'Enviado al usuario cuando no se ha presentado a su sesión de capacitación programada.'
  template.body = <<~TEXT
    {{ header_text }}

    Hola {{ constituent_full_name }},

    Notamos que no asistió a su sesión de entrenamiento programada para el {{ scheduled_date_time_formatted }}. Si necesita reprogramar, comuníquese con su entrenador al {{ trainer_email }} o con nuestro equipo de soporte a {{ support_email }}.

    Gracias,
    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text constituent_full_name scheduled_date_time_formatted trainer_email
                     support_email footer_text],
    'optional' => []
  }
  template.version = 1
end
Rails.logger.debug 'Seeded training_session_notifications_training_no_show_es (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
