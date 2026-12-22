# frozen_string_literal: true

# Manages WebAuthn, TOTP, and SMS credentials.
class TwoFactorCredentialsController < ApplicationController
  include TwoFactorVerification
  include TurboStreamResponseHandling

  before_action :authenticate_user!
  around_action :with_credential_locale
  before_action :require_recent_credential_authentication, except: :credential_success
  before_action :start_enrollment_authority, only: %i[new_credential webauthn_creation_options create_credential]
  skip_before_action :enforce_required_mfa_enrollment
  rescue_from Session::AuthenticationRequired, with: :require_credential_reauthentication

  # POST /two_factor_authentication/credentials/webauthn/options
  def webauthn_creation_options
    authenticator_type = params[:authenticator_type]

    ensure_webauthn_id!

    create_options = if authenticator_type == 'platform'
                       build_platform_create_options
                     else
                       build_cross_platform_create_options
                     end

    # Enrollment retains this challenge for attestation verification.
    TwoFactorAuth.store_challenge(
      session,
      :webauthn,
      create_options.challenge,
      { authenticator_type: authenticator_type }
    )

    render json: create_options
  end

  # GET /two_factor_authentication/credentials/:type/new
  def new_credential
    @type = params[:type]

    case @type
    when 'webauthn'
      render 'webauthn_credentials/new'
    when 'totp'
      @secret = TwoFactorAuth.start_totp_enrollment(session, user_id: current_user.id)

      generate_totp_qr_code

      render 'totp_credentials/new'
    when 'sms'
      render 'sms_credentials/new'
    else
      handle_error_response(
        html_redirect_path: setup_two_factor_authentication_path,
        error_message: t('credential_setup.invalid_type')
      )
    end
  end

  # POST /two_factor_authentication/credentials/:type
  def create_credential
    @type = params[:type]

    case @type
    when 'webauthn'
      create_webauthn_credential
    when 'totp'
      create_totp_credential
    when 'sms'
      create_sms_credential
    else
      handle_error_response(
        html_redirect_path: setup_two_factor_authentication_path,
        error_message: t('credential_setup.invalid_type')
      )
    end
  end

  # GET /two_factor_authentication/credentials/:type/success
  def credential_success
    @type = params[:type]

    case @type
    when 'webauthn'
      render 'webauthn_credentials/create_success'
    when 'totp'
      render 'totp_credentials/create_success'
    when 'sms'
      render 'sms_credentials/confirm_success'
    else
      redirect_to edit_profile_path
    end
  end

  # GET /two_factor_authentication/credentials/sms/verify
  def verify_pending_sms_credential
    return redirect_to_sms_setup unless pending_sms_phone_number

    set_pending_sms_view_context
    render 'sms_credentials/verify'
  end

  # POST /two_factor_authentication/credentials/sms/confirm
  def confirm_pending_sms_credential
    phone_number = pending_sms_phone_number
    return redirect_to_sms_setup unless phone_number

    if pending_sms_code_approved?(phone_number)
      create_confirmed_sms_credential
      redirect_to_sms_confirmation_success
    elsif @pending_sms_challenge_cleared
      redirect_to_sms_setup_with_message(pending_sms_error_message)
    else
      set_pending_sms_view_context(phone_number)
      handle_sms_confirmation_failure(pending_sms_error_message)
    end
  end

  # POST /two_factor_authentication/credentials/sms/resend
  def resend_pending_sms_code
    challenge = pending_sms_setup_challenge
    return redirect_to_sms_setup unless challenge

    resend_result = challenge.resend!
    if resend_result == :waiting
      handle_pending_sms_resend_wait(challenge.resend_wait_seconds)
    elsif resend_result == :sent
      handle_success_response(
        html_redirect_path: verify_pending_sms_credential_two_factor_authentication_path,
        html_message: t('two_factor_verification.sms.resent'),
        turbo_redirect_path: verify_pending_sms_credential_two_factor_authentication_path
      )
    else
      handle_error_response(
        html_redirect_path: verify_pending_sms_credential_two_factor_authentication_path,
        error_message: sms_delivery_error(resend_result)
      )
    end
  end

  # DELETE /two_factor_authentication/credentials/:type/:id
  def destroy_credential
    @type = params[:type]
    credential, credential_name = find_credential_for_destruction

    return unless credential

    destroy_and_log_credential(credential, credential_name)
  end

  private

  def with_credential_locale(&)
    I18n.with_locale(current_user.effective_message_locale || I18n.default_locale, &)
  end

  def require_recent_credential_authentication
    ActiveRecord::Base.transaction do
      user = User.lock_for_merge_integrity!(current_user).fetch(current_user.id)
      raise Session::AuthenticationRequired unless current_session

      current_session.require_recent_authentication!(token: presented_session_token, user: user)
    end
  end

  def start_enrollment_authority
    return if enrollment_authority_valid?(current_user)

    TwoFactorAuth.clear_challenge(session)
    session[:factor_enrollment_authority] = {
      'user_id' => current_user.id, 'session_id' => current_session.id,
      'token_digest' => Session.digest_token(presented_session_token),
      'security_version' => current_user.security_version,
      'nonce' => SecureRandom.hex(24), 'expires_at' => 10.minutes.from_now.to_i
    }
  end

  def enrollment_authority_valid?(user)
    authority = session[:factor_enrollment_authority]
    authority.is_a?(Hash) && authority['user_id'] == user.id && authority['session_id'] == current_session&.id &&
      authority['token_digest'] == Session.digest_token(presented_session_token) &&
      authority['security_version'] == user.security_version && authority['expires_at'].to_i > Time.current.to_i
  end

  def with_credential_authority(enrollment: true)
    ActiveRecord::Base.transaction do
      user = User.lock_for_merge_integrity!(current_user).fetch(current_user.id)
      current_session.require_recent_authentication!(token: presented_session_token, user: user)
      raise Session::AuthenticationRequired if enrollment && !enrollment_authority_valid?(user)

      @current_user = user
      yield user
    end
  end

  def require_credential_reauthentication
    path = if action_name == 'destroy_credential'
             edit_profile_path(review_method: "#{params[:type]}_credential_#{params[:id]}")
           elsif params[:type].present?
             new_credential_two_factor_authentication_path(type: params[:type])
           else
             edit_profile_path
           end
    redirect_path = new_reauthentication_path(return_to: path)
    respond_to do |format|
      format.json { render json: { error: t('reauthentication.required'), redirect_url: redirect_path }, status: :forbidden }
      format.any { redirect_to redirect_path, status: :see_other }
    end
  end

  def ensure_webauthn_id!
    return if current_user.webauthn_id.present?

    # The server generates this WebAuthn handle.
    # A column update avoids unrelated profile validation failures during MFA enrollment.
    # rubocop:disable Rails/SkipsModelValidations
    current_user.update_column(:webauthn_id, WebAuthn.generate_user_id)
    # rubocop:enable Rails/SkipsModelValidations
  end

  def find_credential_for_destruction
    credential_configs = {
      'webauthn' => { relation: :webauthn_credentials, name: t('credential_setup.key_method') },
      'totp' => { relation: :totp_credentials, name: t('reauthentication.totp') },
      'sms' => { relation: :sms_credentials, name: t('credential_setup.sms_method') }
    }

    config = credential_configs[@type]
    unless config
      redirect_to edit_profile_path, alert: t('credential_setup.invalid_type')
      return [nil, nil]
    end

    credential = current_user.send(config[:relation]).find_by(id: params[:id])
    unless credential
      redirect_to edit_profile_path, alert: t('credential_setup.not_found', method: config[:name])
      return [nil, nil]
    end

    [credential, config[:name]]
  end

  # The response helpers limit the RuboCop ABC size.
  def destroy_and_log_credential(credential, credential_name)
    removed = with_credential_authority(enrollment: false) do |user|
      target = credential.class.find_by(id: credential.id, user_id: user.id)
      next false unless target

      target.destroy!
      user.advance_security_version!
      AuditEventService.log(action: 'mfa_credential_removed', actor: user, auditable: user,
                            metadata: { credential_type: @type, credential_id: target.id })
      true
    end
    if removed
      handle_credential_destruction_success(credential_name, credential)
    else
      handle_credential_destruction_failure(credential_name, credential.id)
    end
  end

  # This method logs removal and sends an HTML or Turbo Stream response.
  #
  # @param credential_name [String] Friendly name (e.g., "Authenticator app")
  # @param credential [ApplicationRecord] The destroyed credential instance
  def handle_credential_destruction_success(credential_name, credential)
    success_message = t('credential_setup.removed', method: credential_name)

    Rails.logger.info(
      "[2FA_CREDENTIAL] #{credential_name} (ID: #{credential.id}) removed successfully for user #{current_user.id}"
    )

    respond_to do |format|
      format.html { redirect_to edit_profile_path, notice: success_message }
      format.turbo_stream do
        flash.now[:notice] = success_message
        render turbo_stream: [
          turbo_stream.update('flash', partial: 'shared/flash'),
          turbo_stream.remove(credential)
        ]
      end
    end
  end

  # This method logs failed removal and sends an error response.
  #
  # @param credential_name [String]
  # @param credential_id [Integer]
  def handle_credential_destruction_failure(credential_name, credential_id)
    Rails.logger.error(
      "[2FA_CREDENTIAL] Failed to remove #{credential_name.downcase} (ID: #{credential_id}) for user #{current_user.id}"
    )

    handle_error_response(
      html_redirect_path: edit_profile_path,
      error_message: t('credential_setup.remove_failed', method: credential_name)
    )
  end

  def create_webauthn_credential
    nested_params = process_webauthn_params
    webauthn_credential = create_webauthn_from_params(nested_params)

    credential = save_webauthn_credential(webauthn_credential)

    handle_webauthn_success(credential)
  rescue WebAuthn::Error => e
    handle_webauthn_error(e, 'verification')
  rescue Session::AuthenticationRequired
    raise
  rescue StandardError => e
    handle_webauthn_error(e, 'creation')
  end

  def create_totp_credential
    @secret = TwoFactorAuth.pending_totp_secret(session, user_id: current_user.id)
    unless @secret
      clear_challenge
      redirect_to new_credential_two_factor_authentication_path(type: 'totp'),
                  alert: t('two_factor_verification.errors.expired_totp_setup'), status: :see_other
      return
    end

    if totp_setup_code_valid?
      handle_totp_credential_success
    else
      handle_totp_verification_failure
    end
  end

  def create_sms_credential
    phone = params[:phone_number]

    return render_invalid_phone_error unless valid_phone_number?(phone)

    existing_credential = existing_sms_credential_for(phone)
    return handle_existing_verified_sms_credential(existing_credential) if existing_credential&.verified?

    @pending_credential = build_sms_credential(phone)
    @pending_credential = existing_credential if existing_credential.present?
    return handle_sms_credential_failure(@pending_credential) unless @pending_credential.valid?

    send_pending_sms_setup_verification(@pending_credential.phone_number)
  end

  def handle_totp_verification_failure
    message = t('two_factor_verification.errors.invalid_code')
    log_totp_setup_failure(message)

    generate_totp_qr_code

    handle_error_response(html_render_action: 'totp_credentials/new', error_message: message)
  end

  def render_invalid_phone_error
    handle_error_response(
      html_render_action: 'sms_credentials/new',
      error_message: t('credential_setup.invalid_phone')
    )
  end

  def build_sms_credential(phone)
    current_user.sms_credentials.new(
      phone_number: phone,
      last_sent_at: Time.current # The column has a NOT NULL constraint.
    )
  end

  def existing_sms_credential_for(phone)
    normalized_phone = PhoneNumber.normalize(phone)
    current_user.sms_credentials.find_by(phone_number: normalized_phone)
  end

  def handle_sms_credential_failure(credential)
    log_sms_credential_save_failure(credential)
    handle_error_response(
      html_render_action: 'sms_credentials/new',
      error_message: t('credential_setup.invalid_phone')
    )
  end

  def handle_existing_verified_sms_credential(_credential)
    handle_error_response(
      html_render_action: 'sms_credentials/new',
      error_message: t('credential_setup.already_added')
    )
  end

  def sms_delivery_error(outcome)
    return t("outbound_delivery.sms_#{outcome}") if %i[suppressed configuration_error].include?(outcome)

    t('credential_setup.sms_send_failed')
  end

  def send_pending_sms_setup_verification(phone_number)
    Rails.logger.info("[2FA_CREDENTIAL] SMS credential setup pending verification for user #{current_user.id}")

    challenge = pending_sms_setup_challenge(phone_number)
    outcome = challenge.prepare!
    case outcome
    when :active
      handle_success_response(
        html_redirect_path: verify_pending_sms_credential_two_factor_authentication_path,
        html_message: t('two_factor_verification.sms.active'),
        turbo_redirect_path: verify_pending_sms_credential_two_factor_authentication_path
      )
    when :sent
      handle_success_response(
        html_redirect_path: verify_pending_sms_credential_two_factor_authentication_path,
        html_message: t('two_factor_verification.sms.sent'),
        turbo_redirect_path: verify_pending_sms_credential_two_factor_authentication_path
      )
    when :sending
      handle_success_response(
        html_redirect_path: new_credential_two_factor_authentication_path(type: 'sms'),
        html_message: t('two_factor_verification.sms.sending')
      )
    else
      log_sms_send_failure
      handle_error_response(
        html_render_action: 'sms_credentials/new',
        error_message: sms_delivery_error(outcome)
      )
    end
  end

  def log_sms_send_failure
    Rails.logger.error("[2FA_CREDENTIAL] Failed to send SMS verification code during setup for user #{current_user.id}")
  end

  def log_sms_credential_save_failure(credential)
    Rails.logger.warn("[2FA_CREDENTIAL] Failed to build SMS credential for user #{current_user.id}, credential ID: #{credential.id}")
  end

  def log_totp_setup_failure(_message)
    Rails.logger.warn("[2FA_CREDENTIAL] TOTP credential setup verification failed for user #{current_user.id}")
    TwoFactorAuth.log_verification_failure(current_user.id, :totp, reason: :invalid_setup_code)
  end

  def totp_setup_code_valid?
    code = params[:code]
    return false unless code.is_a?(String) && code.match?(/\A[0-9]{6}\z/)

    @matched_totp_at = ROTP::TOTP.new(@secret).verify(code, drift_behind: 30, drift_ahead: 30)
  end

  def handle_totp_credential_success
    # The challenge clears only after the credential saves.
    credential = create_totp_credential_record
    log_totp_credential_created(credential) if credential.previously_new_record?
    TwoFactorAuth.clear_challenge(session)

    success_path = credential_success_two_factor_authentication_path(type: 'totp')
    success_message = t('credential_setup.app_saved')

    respond_to do |format|
      format.html { redirect_to success_path, notice: success_message }
      format.turbo_stream do
        flash[:notice] = success_message
        redirect_to success_path, status: :see_other
      end
    end
  end

  def create_totp_credential_record
    with_credential_authority do |user|
      raise Session::AuthenticationRequired unless TwoFactorAuth.pending_totp_secret(session, user_id: user.id) == @secret

      existing = user.totp_credentials.find { |credential| credential.secret == @secret }
      existing&.update!(last_used_at: [existing.last_used_at, Time.at(@matched_totp_at).utc].max)
      next existing if existing

      credential = user.totp_credentials.create!(
        secret: @secret,
        nickname: params[:nickname].presence || 'Authenticator App',
        last_used_at: Time.at(@matched_totp_at).utc
      )
      user.advance_security_version!
      AuditEventService.log(action: 'mfa_credential_added', actor: user, auditable: user,
                            metadata: { credential_type: 'totp', credential_id: credential.id })
      credential
    end
  end

  def log_totp_credential_created(credential)
    Rails.logger.info("[2FA_CREDENTIAL] TOTP credential created for user #{current_user.id}, credential ID: #{credential.id}")
  end

  def redirect_to_sms_confirmation_success
    success_path = credential_success_two_factor_authentication_path(type: 'sms')
    handle_success_response(
      html_redirect_path: success_path,
      html_message: t('credential_setup.phone_saved'),
      turbo_redirect_path: success_path
    )
  end

  def handle_sms_confirmation_failure(message)
    handle_error_response(
      html_render_action: 'sms_credentials/verify',
      error_message: message
    )
  end

  def pending_sms_code_approved?(phone_number)
    challenge = pending_sms_setup_challenge(phone_number)
    result = challenge.check(params[:code])
    @pending_sms_error_message = sms_setup_error_message(result)
    clear_pending_sms_challenge_if_terminal(challenge, result)
    result[:success] && result[:status] == 'approved'
  end

  def sms_setup_error_message(result)
    return sms_verification_error_message(result[:status]) if result[:success]

    t('two_factor_verification.errors.verification_service_unavailable')
  end

  def pending_sms_error_message
    @pending_sms_error_message || t('two_factor_verification.errors.invalid_code')
  end

  def clear_pending_sms_challenge_if_terminal(challenge, result)
    return unless result[:success]
    return if result[:status] == 'approved'
    return unless challenge.terminal_status?(result[:status])

    challenge.clear!
    @pending_sms_challenge_cleared = true
  end

  def create_confirmed_sms_credential
    phone_number = pending_sms_phone_number
    credential = with_credential_authority do |user|
      user.sms_credentials.find_or_initialize_by(phone_number: phone_number).tap do |sms_credential|
        new_authority = !sms_credential.verified?
        sms_credential.last_sent_at ||= Time.current
        sms_credential.verified_at ||= Time.current
        sms_credential.save! if sms_credential.new_record? || sms_credential.changed?
        if new_authority
          user.advance_security_version!
          AuditEventService.log(action: 'mfa_credential_added', actor: user, auditable: user,
                                metadata: { credential_type: 'sms', credential_id: sms_credential.id })
        end
      end
    end

    Rails.logger.info("[2FA_CREDENTIAL] SMS credential confirmed for user #{current_user.id}, credential ID: #{credential.id}")
    pending_sms_setup_challenge(phone_number)&.clear!
    credential
  end

  def pending_sms_phone_number
    TwoFactor::PendingSmsSetupChallenge.session_phone_number(session)
  end

  def pending_sms_setup_challenge(phone_number = pending_sms_phone_number)
    return if phone_number.blank?

    TwoFactor::PendingSmsSetupChallenge.new(
      session: session,
      user: current_user,
      phone_number: phone_number
    )
  end

  def set_pending_sms_view_context(phone_number = pending_sms_phone_number)
    @sms_phone_number = phone_number
    @sms_resend_wait_seconds = pending_sms_setup_challenge(phone_number).resend_wait_seconds
    @sms_confirm_path = confirm_pending_sms_credential_two_factor_authentication_path
    @sms_resend_path = resend_pending_sms_code_two_factor_authentication_path
  end

  def redirect_to_sms_setup
    redirect_to new_credential_two_factor_authentication_path(type: 'sms'),
                alert: t('credential_setup.phone_needed')
  end

  def redirect_to_sms_setup_with_message(message)
    redirect_to new_credential_two_factor_authentication_path(type: 'sms'),
                alert: message
  end

  def handle_pending_sms_resend_wait(wait_seconds)
    handle_error_response(
      html_redirect_path: verify_pending_sms_credential_two_factor_authentication_path,
      error_message: sms_resend_wait_message(wait_seconds)
    )
  end

  def process_webauthn_params
    params.expect(
      two_factor_credential: [:id, :rawId, :type, :authenticatorAttachment,
                              { response: [:clientDataJSON, :attestationObject, { transports: [] }],
                                clientExtensionResults: {} }]
    )
  end

  def create_webauthn_from_params(nested_params)
    WebAuthn::Credential.from_create(nested_params)
  end

  def verify_webauthn_challenge(webauthn_credential)
    challenge_data = TwoFactorAuth.retrieve_challenge(session)
    challenge = challenge_data[:challenge]
    webauthn_credential.verify(challenge)
  end

  def save_webauthn_credential(webauthn_credential)
    credential = with_credential_authority do |user|
      raise Session::AuthenticationRequired unless retrieve_challenge[:type].to_s == 'webauthn'

      verify_webauthn_challenge(webauthn_credential)
      saved = user.webauthn_credentials.create!(
        external_id: webauthn_credential.id, nickname: params[:credential_nickname].presence || 'Security Key',
        public_key: webauthn_credential.public_key, sign_count: webauthn_credential.sign_count
      )
      user.advance_security_version!
      AuditEventService.log(action: 'mfa_credential_added', actor: user, auditable: user,
                            metadata: { credential_type: 'webauthn', credential_id: saved.id })
      saved
    end

    TwoFactorAuth.clear_challenge(session)
    log_webauthn_credential_created(credential)
    credential
  end

  def log_webauthn_credential_created(credential)
    Rails.logger.info("[2FA_CREDENTIAL] WebAuthn credential created for user #{current_user.id}, credential ID: #{credential.id}")
  end

  def handle_webauthn_success(credential)
    render json: {
      status: 'ok',
      credential: {
        id: credential.id,
        nickname: credential.nickname,
        created_at: credential.created_at
      },
      redirect_url: credential_success_two_factor_authentication_path(type: 'webauthn')
    }
  end

  def handle_webauthn_error(error, error_type)
    case error_type
    when 'verification'
      Rails.logger.warn("[2FA_CREDENTIAL] WebAuthn credential verification failed for user #{current_user.id}: #{error.class.name}")
      render json: { error: t('security_key_verification.feedback.failed'), error_code: 'verification_failed' }, status: :unprocessable_content
    when 'creation'
      Rails.logger.error("[2FA_CREDENTIAL] Error creating WebAuthn credential for user #{current_user.id}: #{error.class.name}")
      render json: { error: t('security_key_verification.feedback.failed'), error_code: 'creation_failed' }, status: :unprocessable_content
    end
  end
end
