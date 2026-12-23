# frozen_string_literal: true

# Mailer used solely for sending test previews of EmailTemplates to admins.
class AdminTestMailer < ApplicationMailer
  def test_email
    @user = params[:user]
    recipient_email = params[:recipient_email] || @user.email
    subject = "[TEST] #{params[:subject]} (Template: #{params[:template_name]})"
    # Active Job serializes the generated fragment as a String. Sanitize it
    # again at the handoff rather than trusting HTML from job arguments.
    if params[:html].present?
      # Keep the starting step and any deliberate gaps in numbered instructions.
      html = view_context.sanitize(params[:html], tags: %w[h1 h2 p br a ul ol li], attributes: %w[href start value])
    end
    mail_with_text_body({ to: recipient_email, subject: subject }, params[:body], html: html, locale: params[:locale])
  end
end
