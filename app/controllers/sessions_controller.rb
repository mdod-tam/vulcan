# frozen_string_literal: true

class SessionsController < ApplicationController
  include TwoFactorVerification

  skip_before_action :authenticate_user!, only: %i[new create]
  skip_before_action :enforce_required_mfa_enrollment
  around_action :with_public_request_locale, only: %i[new create]

  def new
    respond_to do |format|
      format.any(:html, :turbo_stream) do
        if current_user
          redirect_to(_dashboard_for(current_user))
        else
          render :new, formats: [:html], content_type: 'text/html'
        end
      end
    end
  end

  def create
    limit_message = sign_in_rate_limit_message
    return reject_sign_in(limit_message, field: :base) if limit_message

    user = User.find_by_login_identifier(login_contact_param)

    return reject_sign_in if user&.account_locked?

    unless user&.authenticate(params[:password])
      user&.record_failed_login!
      return reject_sign_in
    end

    unless user.second_factor_enabled?
      return sign_in(
        user,
        submitted_login_identifier: login_contact_param,
        submitted_password: params[:password]
      )
    end

    setup_two_factor_session(user)
    redirect_to_two_factor_verification(user)
  end

  def destroy
    TwoFactorAuth.abort_authentication(session)

    if current_user&.sessions
      session_to_destroy = current_user.sessions.for_token(cookies.signed[:session_token]).take
      session_to_destroy&.destroy
    end

    cookies.delete(:session_token)

    respond_to do |format|
      format.html { redirect_to sign_in_path, notice: 'Signed out successfully' }
      format.turbo_stream { redirect_to sign_in_path, notice: 'Signed out successfully' }
    end
  end

  private

  def default_url_options
    super.merge(locale: public_request_locale_param)
  end

  def login_contact_param
    params[:contact].presence || params[:email].presence
  end

  def sign_in_rate_limit_message
    AuthRateLimit.check!(action: :sign_in_attempt, scope: :ip, request: request)
    nil
  rescue AuthRateLimit::UnavailableError
    invalid_credentials_message
  rescue AuthRateLimit::ExceededError => e
    if e.first_excess?
      PublicAuditActor.log_audit(
        action: 'sign_in_attempt_rate_limited',
        metadata: public_auth_rate_limit_metadata(submitted_contact: login_contact_param)
      )
    end
    t('controllers.sessions.rate_limited')
  end

  def reject_sign_in(message = invalid_credentials_message, field: :contact)
    @errors = { field => message }
    render_form_errors(message)
  end

  def public_auth_rate_limit_metadata(submitted_contact:)
    metadata = {
      request_ip_digest: AuthRateLimit.request_ip_digest(request),
      request_id: request.request_id
    }
    metadata[:submitted_contact_digest] = AuthRateLimit.contact_digest(submitted_contact) if submitted_contact.present?
    metadata
  end

  def render_form_errors(message)
    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: turbo_stream.replace('sign_in_form', partial: 'sessions/form')
      end
      format.html do
        redirect_to sign_in_path(locale: public_request_locale_param), alert: message
      end
    end
  end

  def invalid_credentials_message
    t('controllers.sessions.invalid_credentials')
  end

  def setup_two_factor_session(user)
    cookies.delete(:session_token)
    TwoFactorAuth.clear_challenge(session)
    TwoFactorAuth.start_authentication(session, user)
    return_path = session[:return_to]
    return_path = nil if return_path&.include?('sign_in') || return_path == '/'
    TwoFactorAuth.store_return_path(session, return_path)
  end

  def redirect_to_two_factor_verification(user)
    available_methods = count_available_two_factor_methods(user)

    case available_methods
    when 0
      redirect_to setup_two_factor_authentication_path
    when 1
      redirect_to_single_two_factor_method(user)
    else
      redirect_to verify_two_factor_authentication_path
    end
  end

  def count_available_two_factor_methods(user)
    [
      user.totp_credentials.exists?,
      user.sms_credentials.verified.exists?,
      user.webauthn_credentials.exists?
    ].count(true)
  end

  def redirect_to_single_two_factor_method(user)
    if user.totp_credentials.exists?
      redirect_to verify_method_two_factor_authentication_path(type: 'totp')
    elsif user.sms_credentials.verified.exists?
      redirect_to_sms_verification_or_sign_in(user)
    elsif user.webauthn_credentials.exists?
      redirect_to verify_method_two_factor_authentication_path(type: 'webauthn')
    end
  end

  def redirect_to_sms_verification_or_sign_in(user)
    sms_challenge_result = ensure_sms_challenge_for_user(user.sms_credentials.verified.first, user)

    case sms_challenge_result
    when :active
      redirect_to verify_method_two_factor_authentication_path(type: 'sms'),
                  notice: t('two_factor_verification.sms.active')
    when :sent
      redirect_to verify_method_two_factor_authentication_path(type: 'sms'),
                  notice: t('two_factor_verification.sms.sent')
    when :sending
      redirect_to verify_method_two_factor_authentication_path(type: 'sms'),
                  notice: t('two_factor_verification.sms.sending')
    else
      TwoFactorAuth.abort_authentication(session)
      redirect_to sign_in_path,
                  alert: t('two_factor_verification.sms.sign_in_send_failed')
    end
  end
end
