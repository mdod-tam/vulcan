# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'registration_email_verification', format: :text, locale: 'es') do |template|
  template.subject = 'Confirme su correo electrónico para continuar con MAT'
  template.description = 'Confirma el acceso a un correo electrónico antes del registro. El enlace no inicia sesión en una cuenta existente.'
  template.body = <<~TEXT
    Hola:

    Recibimos una solicitud para crear una cuenta con Maryland Accessible Telecommunications.

    Si usted solicitó la cuenta, use este enlace para confirmar su correo electrónico y continuar:
    {{ verification_url }}

    Este enlace vence el {{ expires_at }}.

    Si no solicitó crear una cuenta, ignore este correo. No tiene que hacer nada.
  TEXT
  template.variables = { 'required' => %w[verification_url expires_at], 'optional' => [] }
  template.version = 1
end
