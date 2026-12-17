# frozen_string_literal: true

template = EmailTemplate.find_or_initialize_by(name: 'certifying_professional_request_certification', format: :text, locale: 'es')
template.subject = 'SOLICITUD DE FORMULARIO DE CERTIFICACIÓN DE DISCAPACIDAD'
template.description = 'Enviado a un profesional certificador solicitándole que complete y envíe un formulario de certificación de discapacidad para un solicitante.'
template.body = <<~TEXT
  SOLICITUD DE FORMULARIO DE CERTIFICACIÓN DE DISCAPACIDAD

  Hola,

  Le escribimos para solicitarle que complete un formulario de certificación de discapacidad para este solicitante, {{ constituent_full_name }}, quien está solicitando al Programa de Telecomunicaciones Accesibles de Maryland recibir equipos de telecomunicaciones accesibles para apoyar el uso independiente del teléfono.

  {{ request_count_message }}

  INFORMACIÓN DEL SOLICITANTE:
  - Nombre: {{ constituent_full_name }}
  - Fecha de Nacimiento: {{ constituent_dob_formatted }}
  - Teléfono: {{ constituent_phone_formatted }}
  - Correo electrónico: {{ constituent_email }}
  - Dirección: {{ constituent_address_formatted }}
  - ID de Solicitud: {{ application_id }}

  Para calificar para la asistencia a través de MAT, este solicitante requiere documentación de que tiene una discapacidad que le dificulta usar un teléfono estándar. El formulario de certificación es esencial para que este solicitante califique para los dispositivos de telecomunicaciones accesibles que necesita. Para completar este formulario:

  {{ certification_submission_instructions }}

  Si tiene preguntas o necesita ayuda, comuníquese con nuestro equipo a {{ support_email }} o llame al (410) 767-6960.

  Gracias por su pronta atención a este importante asunto.

  Atentamente,
  Programa de Telecomunicaciones Accesibles de Maryland

  ---

  Este correo electrónico fue enviado con respecto a la Solicitud \#{{ application_id }} en nombre de {{ constituent_full_name }}.
  AVISO DE CONFIDENCIALIDAD: Este correo electrónico puede contener información de salud confidencial protegida por las leyes de privacidad estatales y federales.
TEXT
template.variables = {
  'required' => %w[constituent_full_name request_count_message constituent_dob_formatted constituent_phone_formatted constituent_email
                   constituent_address_formatted application_id certification_submission_instructions support_email],
  'optional' => []
}
template.version ||= 1
template.save!
Rails.logger.debug 'Seeded certifying_professional_request_certification_es (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
