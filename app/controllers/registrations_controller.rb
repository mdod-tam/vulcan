# frozen_string_literal: true

class RegistrationsController < ApplicationController
  skip_before_action :authenticate_user!, :check_password_change_required, :enforce_required_mfa_enrollment, only: %i[new create]
  around_action :with_public_request_locale, only: %i[new create]
  before_action :prevent_registration_caching

  def new
    @verification = RegistrationVerification.new(email: session[:registration_email],
                                                 locale: public_form_locale_param || I18n.default_locale)
    @verification_requested = params[:check_email] == 'true' && @verification.email.present?
    @resend_wait_seconds = resend_wait_seconds if @verification_requested
  end

  def create
    @verification = RegistrationVerification.new(
      email: initiation_params[:email], locale: public_form_locale_param || I18n.default_locale,
      expires_at: RegistrationVerification::LIFETIME.from_now
    )
    return render :new, status: :unprocessable_content unless @verification.valid?

    start_wait_display
    issue_verification
    redirect_to sign_up_path(locale: public_form_locale_param, check_email: true),
                status: :see_other, notice: t('registration_verification.check_email')
  end

  private

  def initiation_params
    params.expect(user: %i[email locale])
  end

  # The waiting page reflects this browser's attempt. Issuance always uses the shared rate limits.
  def start_wait_display
    if @verification.email != session[:registration_email] || resend_wait_seconds.zero?
      session[:registration_wait_display_until] = AuthRateLimit::REGISTRATION_RESEND_WAIT.from_now.to_f
    end
    session[:registration_email] = @verification.email
  end

  def resend_wait_seconds
    [(session[:registration_wait_display_until].to_f - Time.current.to_f).ceil, 0].max
  end

  def issue_verification
    AuthRateLimit.check!(action: :registration, scope: :ip, request: request)
    AuthRateLimit.check_registration_cooldown!(@verification.email)
    AuthRateLimit.check!(action: :registration, scope: :contact, submitted_contact: @verification.email)
    denial, context = EmailDelivery.issuance('RegistrationMailer#email_verification')
    return if denial

    @verification.save!
    outcome = EmailDelivery.deliver_later(
      RegistrationMailer.with(registration_verification: @verification).email_verification,
      context: context
    )
    record_enqueue_outcome(outcome)
  rescue AuthRateLimit::ExceededError, ActiveRecord::ActiveRecordError, EmailDelivery::ConfigurationError => e
    Rails.logger.warn("Registration verification not issued: #{e.class.name}")
  rescue StandardError => e
    Rails.logger.warn("Registration verification delivery failed: #{e.class.name}")
    record_delivery_failure
  end

  def record_enqueue_outcome(outcome)
    @verification.with_lock do
      if @verification.delivery_status == 'pending'
        @verification.update!(delivery_status: outcome.in?(%i[queued deferred]) ? 'queued' : 'not_sent')
      end
    end
  end

  def record_delivery_failure
    @verification.update!(delivery_status: 'failed') if @verification.persisted?
  rescue ActiveRecord::ActiveRecordError
    Rails.logger.warn('Registration verification failure state could not be recorded')
  end

  def prevent_registration_caching
    response.headers['Cache-Control'] = 'no-store'
    response.headers['Referrer-Policy'] = 'no-referrer'
  end
end
