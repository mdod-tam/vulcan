# frozen_string_literal: true

require_relative 'email_template_migration_helpers'

class InstallRegistrationVerificationEmailTemplates < ActiveRecord::Migration[8.1]
  NAME = 'registration_email_verification'
  VARIABLES = { 'required' => %w[verification_url expires_at], 'optional' => [] }.freeze

  # The release snapshot matches the signup templates shipped in the seeds.
  TEMPLATES = {
    'en' => {
      subject: 'Confirm your email to continue with MAT',
      description: 'Confirms access to an email address before registration. This link does not sign in an existing account.',
      body: <<~TEXT
        Hello,

        We received a request to create an account with Maryland Accessible Telecommunications.

        If this was you, use this link to confirm your email and continue:
        %<verification_url>s

        This link expires %<expires_at>s.

        If you did not request this, ignore this email. No action will be taken.
      TEXT
    },
    'es' => {
      subject: 'Confirme su correo electrónico para continuar con MAT',
      description: 'Confirma el acceso a un correo electrónico antes del registro. El enlace no inicia sesión en una cuenta existente.',
      body: <<~TEXT
        Hola:

        Recibimos una solicitud para crear una cuenta con Maryland Accessible Telecommunications.

        Si usted solicitó la cuenta, use este enlace para confirmar su correo electrónico y continuar:
        %<verification_url>s

        Este enlace vence el %<expires_at>s.

        Si no solicitó crear una cuenta, ignore este correo. No tiene que hacer nada.
      TEXT
    }
  }.freeze

  def up
    TEMPLATES.each do |locale, attributes|
      EmailTemplateMigrationHelpers::Record.create_or_find_by!(
        name: NAME, format: EmailTemplateMigrationHelpers::TEXT_EMAIL_FORMAT, locale: locale
      ) do |template|
        template.assign_attributes(attributes.merge(variables: VARIABLES, version: 1, syntax: 0, enabled: true))
      end
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration, 'Signup verification templates may contain administrator edits.'
  end
end
