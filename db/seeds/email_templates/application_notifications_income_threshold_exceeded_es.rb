# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'application_notifications_income_threshold_exceeded', format: :text, locale: 'es') do |template|
  template.subject = 'Información Importante Sobre Su Solicitud MAT'
  template.description = 'Enviado cuando se rechaza una solicitud porque los ingresos superan el umbral de elegibilidad.'
  template.body = <<~TEXT
    {{ header_text }}

    Estimado/a {{ constituent_first_name }},

    Hemos revisado su solicitud para el programa de Telecomunicaciones Accesibles de Maryland.

    ## Solicitud rechazada

    Lamentablemente, no podemos aprobar su solicitud en este momento porque su ingreso anual reportado excede el límite de elegibilidad de nuestro programa.

    Tamaño de su hogar: {{ household_size }}
    Ingreso anual reportado: {{ annual_income_formatted }}
    Límite de ingresos máximo para el tamaño de su hogar: {{ threshold_formatted }}

    {{ additional_notes }}

    Si su situación financiera cambia, o si cree que esta determinación se tomó por error, puede enviar una nueva solicitud con información actualizada.

    Si tiene alguna pregunta o necesita ayuda, comuníquese con nuestro equipo a {{ support_email }} o llame al (410) 767-6960.

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text constituent_first_name annual_income_formatted household_size threshold_formatted footer_text support_email],
    'optional' => %w[additional_notes]
  }
  template.version = 1
end
Rails.logger.debug 'Seeded application_notifications_income_threshold_exceeded_es (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
