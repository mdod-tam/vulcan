# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'application_notifications_max_rejections_reached', format: :text, locale: 'es') do |template|
  template.subject = 'Actualización Importante del Estado de su Solicitud'
  template.description = 'Enviado cuando se archiva una solicitud porque se ha alcanzado el número máximo de intentos de revisión de documentos.'
  template.body = <<~TEXT
    {{ header_text }}

    Estimado/a {{ user_first_name }},

    Lamentamos informarle que su solicitud (ID: {{ application_id }}) ha sido archivada debido a que alcanzó el número máximo de intentos de revisión de documentos.

    Su solicitud actual no puede avanzar más en el proceso de revisión.

    ## Por qué se archivan las solicitudes

    Las solicitudes pueden archivarse cuando no podemos verificar la elegibilidad después de múltiples intentos. Esto se debe típicamente a:
    - Documentación faltante o incompleta
    - Incapacidad para verificar la residencia

    ## Futuras solicitudes

    Si presenta una nueva solicitud, tenga listo lo siguiente:
    - Comprobante de residencia actual en Maryland
    - Cualquier documentación de discapacidad requerida para el programa

    Si tiene alguna pregunta sobre esta decisión o necesita ayuda con una futura solicitud, comuníquese con nuestro equipo a {{ support_email }} o llame al (410) 767-6960.

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text user_first_name application_id footer_text support_email],
    'optional' => []
  }
  template.version = 1
end
Rails.logger.debug 'Seeded application_notifications_max_rejections_reached_es (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
