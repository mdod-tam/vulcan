# frozen_string_literal: true

class PasswordsController < ApplicationController
  skip_before_action :authenticate_user!
  skip_before_action :enforce_required_mfa_enrollment
  # The reset link and form carry the locale, so declare this first to cover the callbacks' redirect messages too.
  around_action :with_public_request_locale
  prepend_before_action :protect_password_page, only: %i[edit update]
  before_action :set_user_from_token, only: %i[edit]
  before_action :require_password_change_authorization, only: %i[edit update]
  before_action :limit_challenges, only: :update

  def new; end

  def edit; end

  def create
    @account_access_contact = account_access_contact.to_s.strip.presence
    if (rate_limit_scope = pre_lookup_account_access_rate_limit_scope(@account_access_contact))
      log_public_account_access_rate_limit(rate_limit_scope)
      return redirect_to_account_access_confirmation
    end

    user, delivery_method = find_user_for_account_access(@account_access_contact)
    attempt_account_access_delivery(user, delivery_method)

    redirect_to_account_access_confirmation
  end

  def update
    return update_password_from_token if params[:token].present?

    forced_password_change = current_user&.force_password_change?
    service = Users::PasswordUpdateService.new(
      current_user,
      params[:password_challenge],
      params[:password],
      params[:password_confirmation]
    )
    result = service.call
    handle_password_update_result(result, forced_password_change: forced_password_change)
  end

  private

  def handle_password_update_result(result, forced_password_change:)
    if result.success?
      handle_successful_password_update(result, forced_password_change: forced_password_change)
    else
      handle_failed_password_update(result)
    end
  end

  def handle_successful_password_update(result, forced_password_change:)
    session_record = _create_and_set_session_cookie(
      current_user,
      submitted_login_identifier: current_user.email,
      submitted_password: params[:password]
    )
    notice = result.message
    redirect_path = if session_record
                      password_update_redirect_path(user: session_record.user, forced_password_change: forced_password_change)
                    else
                      # Session creation rechecks a separate User instance; the request's user may be stale.
                      notice = locked_after_password_update_notice if current_user.reload.account_locked?
                      clear_session_authentication
                      sign_in_path
                    end
    flash[:notice] = notice
    respond_to_password_update_success(redirect_path: redirect_path)
  end

  # The password changed, but a locked account cannot start a session until the lock expires. The sign-in screen
  # stays generic, so only someone already signed in learns why this ends at sign-in.
  def locked_after_password_update_notice
    minutes = ((current_user.account_locked_until - Time.current) / 60).ceil
    t('passwords.updated_while_locked', count: [minutes, 1].max)
  end

  def respond_to_password_update_success(redirect_path:)
    respond_to do |format|
      format.turbo_stream { redirect_to redirect_path, status: :see_other, notice: flash[:notice] }
      format.html { redirect_to redirect_path, notice: flash[:notice] }
    end
  end

  def password_update_redirect_path(user:, forced_password_change:)
    return _dashboard_for(user) if user.second_factor_enabled?
    return setup_two_factor_authentication_path if mfa_required_for_role?(user)
    return welcome_path if forced_password_change

    _dashboard_for(user)
  end

  def handle_failed_password_update(result)
    flash.now[:alert] = result.message
    render :edit, status: :unprocessable_content
  end

  def protect_password_page
    response.headers['Cache-Control'] = 'no-store'
    response.headers['Referrer-Policy'] = 'no-referrer'
  end

  def limit_challenges
    return if params[:token].present? || !current_user

    AuthRateLimit.check!(action: :password_change, scope: :user, user_id: current_user.id)
  rescue AuthRateLimit::ExceededError
    flash.now[:alert] = t('passwords.rate_limited')
    render :edit, status: :too_many_requests
  end

  def set_user_from_token
    return if params[:token].blank?

    @user = User.find_by_token_for(:password_reset, params[:token])
    @user = nil unless @user&.public_login_active?
    redirect_to_new_password(t('passwords.invalid_reset_link')) unless @user
  end

  def require_password_change_authorization
    return if params[:token].present?
    return redirect_to_new_password(t('passwords.account_access_required')) unless current_user
    return if Rails.env.test? && session[:skip_2fa]

    require_mfa_reauthentication if mfa_required_for_current_user? && current_user.second_factor_enabled?
  end

  def redirect_to_new_password(alert)
    redirect_to new_password_path(locale: public_request_locale_param), alert: alert
  end

  def find_user_for_account_access(contact = account_access_contact.to_s.strip.presence)
    return [nil, nil] if contact.blank?

    User.find_for_account_access(contact)
  end

  def account_access_contact
    params[:contact].presence || params[:email].presence || params[:phone].presence
  end

  def attempt_account_access_delivery(user, delivery_method)
    return false if user.blank?

    handle_account_access_request(user, delivery_method)
  end

  def handle_account_access_request(user, delivery_method)
    if (scope = %i[user_ip user].find { |key| account_access_auth_rate_limited?(key, user: user) })
      log_account_access_attempt(user, delivery_method.presence || :none, 'rate_limited', rate_limit_scope: scope.to_s)
      return false
    end

    if delivery_method.blank?
      log_account_access_attempt(user, :none, 'delivery_unavailable')
      return false
    end

    return false unless send_account_access_instructions(user, delivery_method)

    log_account_access_attempt(user, delivery_method, 'sent')
    true
  end

  def pre_lookup_account_access_rate_limit_scope(contact)
    return :ip if account_access_auth_rate_limited?(:ip)
    return :contact_ip if contact.present? && account_access_auth_rate_limited?(:contact_ip, submitted_contact: contact)

    nil
  end

  def account_access_auth_rate_limited?(scope, submitted_contact: nil, user: nil)
    AuthRateLimit.check!(
      action: :account_access,
      scope: scope,
      request: request,
      submitted_contact: submitted_contact,
      user_id: user&.id
    )
    false
  rescue AuthRateLimit::ExceededError
    true
  end

  def log_account_access_attempt(user, delivery_method, status, metadata = {})
    PublicAuditActor.log_audit(
      action: "account_access_instructions_#{status}",
      auditable: user,
      metadata: account_access_audit_metadata.merge(
        { delivery_method: delivery_method.to_s }.merge(metadata)
      )
    )
  end

  def log_public_account_access_rate_limit(rate_limit_scope)
    PublicAuditActor.log_audit(
      action: 'account_access_instructions_rate_limited',
      metadata: account_access_audit_metadata.merge(rate_limit_scope: rate_limit_scope.to_s)
    )
  end

  def account_access_audit_metadata
    metadata = {
      request_ip_digest: AuthRateLimit.request_ip_digest(request),
      request_id: request.request_id
    }
    metadata[:submitted_contact_digest] = AuthRateLimit.contact_digest(@account_access_contact) if @account_access_contact.present?
    metadata
  end

  def send_account_access_instructions(user, delivery_method)
    if delivery_method == :sms
      action = 'SmsService#account_access'
      denial, context = EmailDelivery.issuance(action, channel: 'sms')
      denial&.raise_if_configuration_error!
      if denial
        log_account_access_attempt(user, delivery_method, 'suppressed')
        return false
      end
      SmsService.send_message(
        user.phone,
        account_access_sms_body(user),
        sensitive: true,
        action: action,
        delivery_context: context,
        context: { recipient_id: user.id, recipient_channel: 'account_access_sms' }
      )
    else
      outcome = EmailDelivery.deliver_later(UserMailer.with(user: user).password_reset)
      unless outcome == :queued
        status = case outcome
                 when :suppressed then 'suppressed'
                 when :configuration_error then 'configuration_error'
                 else 'delivery_failed'
                 end
        metadata = outcome == :configuration_error ? { reason: EmailDelivery::Current.denial_decision&.reason } : {}
        log_account_access_attempt(user, delivery_method, status, metadata)
        return false
      end
    end
    true
  rescue ApplicationMailer::DeliverySkipped
    log_account_access_attempt(user, delivery_method, 'suppressed')
    false
  rescue EmailDelivery::ConfigurationError => e
    log_account_access_attempt(user, delivery_method, 'configuration_error', reason: e.reason)
    false
  rescue StandardError => e
    log_account_access_attempt(user, delivery_method, 'delivery_failed')
    Rails.logger.warn(
      "Unable to send account access instructions for user #{user.id}: #{e.class}"
    )
    false
  end

  def account_access_sms_body(user)
    locale = account_access_sms_locale_for(user)
    token = user.generate_token_for(:password_reset)
    reset_url = edit_password_url(token: token, locale: locale, **canonical_public_url_options)

    I18n.t('passwords.account_access_sms.message', locale: locale, reset_url: reset_url)
  end

  def account_access_sms_locale_for(user)
    if user.respond_to?(:effective_locale)
      user.effective_locale.presence || user.locale
    else
      user.locale
    end.presence || I18n.default_locale
  end

  def update_password_from_token
    @user = User.find_by_token_for(:password_reset, params[:token])
    return redirect_to_new_password(t('passwords.invalid_reset_link')) unless @user

    if params[:password] != params[:password_confirmation]
      flash.now[:alert] = t('passwords.mismatch')
      return render :edit, status: :unprocessable_content
    end

    # Lock the user row before requalifying and consuming the token. The lock keeps a
    # concurrent merge and a concurrent reset-password submission from interleaving.
    # Either the merge commits first and this reload sees the retired record and fails
    # closed. Or the password update commits first and the merge waits on the same lock.
    token = params[:token]
    eligible = false
    update_succeeded = false
    ActiveRecord::Base.transaction do
      locked_user = User.lock_for_merge_integrity!(@user).fetch(@user.id)
      eligible = locked_user.public_login_active?
      next unless eligible

      # Re-resolve the token under lock. The unlocked lookup above proves only that the
      # token payload, bound to the password digest, was valid at that moment. A concurrent
      # password change in the window before the lock was granted would already have
      # invalidated it. That change may be a different reset token or an admin reset.
      # Re-verifying against the locked row's current state closes that gap.
      resolved_by_token = User.find_by_token_for(:password_reset, token)
      eligible = resolved_by_token.present? && resolved_by_token.id == locked_user.id
      next unless eligible

      @user = locked_user
      @user.assign_attributes(
        password: params[:password],
        password_confirmation: params[:password_confirmation],
        force_password_change: false,
        failed_attempts: 0,
        locked_at: nil
      )
      update_succeeded = @user.save(context: %i[update password_change])
    end

    return redirect_to_new_password(t('passwords.invalid_reset_link')) unless eligible

    if update_succeeded
      clear_session_authentication if current_user&.id == @user.id
      redirect_to sign_in_path(locale: public_request_locale_param), notice: t('passwords.updated')
    else
      flash.now[:alert] = Users::PasswordUpdateService.failure_message(@user)
      render :edit, status: :unprocessable_content
    end
  end

  def account_access_confirmation_message
    I18n.t(
      'portal_self_service.account_access.confirmation',
      support_email: account_access_support_email,
      support_phone: ProgramContact.support_phone_display
    )
  end

  def account_access_support_email
    ProgramContact.support_email
  end

  def redirect_to_account_access_confirmation
    redirect_to sign_in_path(locale: public_request_locale_param), notice: account_access_confirmation_message
  end
end
