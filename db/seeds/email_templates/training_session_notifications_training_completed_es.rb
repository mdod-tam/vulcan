# frozen_string_literal: true

EmailTemplate.find_or_create_by!(name: 'training_session_notifications_training_completed', format: :text, locale: 'es') do |template|
  template.subject = 'Su informe de capacitación está listo'
  template.description = 'Se envía cuando el capacitador presenta un informe de capacitación completada.'
  template.body = <<~TEXT
    {{ header_text }}

    Hola {{ recipient_full_name }}:

    Su capacitación con {{ trainer_full_name }} para {{ constituent_full_name }} se completó el {{ completed_date_formatted }} a las {{ completed_time_formatted }}.

    {{ report_access_text }}
    {{ report_url }}

    El resumen conserva el idioma en el que lo escribió su capacitador.

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text recipient_full_name constituent_full_name trainer_full_name
                     completed_date_formatted completed_time_formatted report_access_text report_url footer_text],
    'optional' => []
  }
  template.version = 1
end
