# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'registration_email_verification', format: :text, locale: 'en') do |template|
  template.subject = 'Confirm your email to continue with MAT'
  template.description = 'Confirms access to an email address before registration. This link does not sign in an existing account.'
  template.body = <<~TEXT
    Hello,

    We received a request to create an account with Maryland Accessible Telecommunications.

    If this was you, use this link to confirm your email and continue:
    {{ verification_url }}

    This link expires {{ expires_at }}.

    If you did not request this, ignore this email. No action will be taken.
  TEXT
  template.variables = { 'required' => %w[verification_url expires_at], 'optional' => [] }
  template.version = 1
end
