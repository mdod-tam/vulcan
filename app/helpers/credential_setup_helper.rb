# frozen_string_literal: true

module CredentialSetupHelper
  def backup_sign_in_methods(user, added:)
    unconfigured_sign_in_methods(
      webauthn: %i[device security_key].include?(added) || user.webauthn_credentials.exists?,
      totp: added == :app || user.totp_credentials.exists?,
      sms: added == :text || user.sms_credentials.verified.exists?
    )
  end

  def unconfigured_sign_in_methods(webauthn:, totp:, sms:)
    { webauthn:, totp:, sms: }.reject { |_method, enrolled| enrolled }.keys
  end
end
