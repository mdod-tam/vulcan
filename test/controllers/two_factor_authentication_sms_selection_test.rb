# frozen_string_literal: true

require 'test_helper'

class TwoFactorAuthenticationSmsSelectionTest < ActionDispatch::IntegrationTest
  include ActiveSupport::Testing::TimeHelpers

  setup do
    @original_cache_store = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new

    @user = create(:constituent, email: 'sms-selection@example.com')
    @user.totp_credentials.create!(
      secret: ROTP::Base32.random_base32,
      nickname: 'Authenticator App',
      last_used_at: Time.current
    )
    @user.sms_credentials.create!(
      phone_number: '555-123-4567',
      last_sent_at: Time.current,
      verified_at: Time.current
    )
  end

  teardown do
    Rails.cache = @original_cache_store if @original_cache_store
  end

  test 'All off refuses a new SMS challenge while keeping authenticator verification available' do
    ensure_system_audit_actor!
    admin = create(:admin)
    EmailDelivery::ControlWriter.set(name: EmailDelivery::ALL_CONTROL, enabled: false, actor: admin, operation_id: SecureRandom.uuid)
    TwilioVerifyService.expects(:client).never
    start_password_step
    post select_sms_verification_two_factor_authentication_path
    assert_redirected_to verify_two_factor_authentication_path
    assert_equal I18n.t('outbound_delivery.sms_suppressed'), flash[:alert]
    assert_empty SmsVerificationAttempt.where(purpose: 'login')
    get verify_method_two_factor_authentication_path(type: 'totp')
    assert_response :success
  end

  test 'viewing authenticator app verification does not send SMS code' do
    TwilioVerifyService.expects(:send_verification).never

    start_password_step
    get verify_method_two_factor_authentication_path(type: 'totp')

    assert_response :success
    assert_select 'h1', text: I18n.t('two_factor_verification.totp.heading')
  end

  test 'viewing SMS verification page does not send SMS code' do
    TwilioVerifyService.expects(:send_verification).never

    start_password_step
    get verify_method_two_factor_authentication_path(type: 'sms')

    assert_response :success
    assert_select 'p', text: I18n.t('two_factor_verification.sms.instructions_unsent', phone: '4567')
    assert_select 'button', text: I18n.t('two_factor_verification.sms.send')
    assert_select 'input[type="submit"][value="Verify and sign in"]', count: 0
    assert_select 'button', text: I18n.t('two_factor_verification.sms.resend'), count: 0
  end

  test 'SMS-only sign in remains available with All off and records the exception' do
    @user.totp_credentials.destroy_all
    ensure_system_audit_actor!
    admin = create(:admin)
    EmailDelivery::ControlWriter.set(name: EmailDelivery::ALL_CONTROL, enabled: false, actor: admin, operation_id: SecureRandom.uuid)
    assert_difference -> { Event.where(action: 'essential_communication_submitted').count }, 1 do
      post sign_in_path, params: { email: @user.email, password: 'password1234' }
    end
    assert_redirected_to verify_method_two_factor_authentication_path(type: 'sms')
    assert SmsVerificationAttempt.exists?(purpose: 'login')
  end

  test 'choosing SMS sends one code and a later resend replaces its challenge' do
    start_password_step

    TwilioVerifyService.expects(:send_verification).once.with('555-123-4567', purpose: :login, owner: kind_of(String), locale: kind_of(Symbol), sms_credential_id: kind_of(Integer)).returns(
      success: true,
      verification_sid: 'TEST_SMS_SELECTION',
      status: 'pending', code_expires_at: 10.minutes.from_now.to_i
    )

    post select_sms_verification_two_factor_authentication_path

    assert_redirected_to verify_method_two_factor_authentication_path(type: 'sms')
    assert_response :see_other
    follow_redirect!
    assert_response :success
    assert_select '#sms-help', text: /phone ending in 4567/
    assert_not_includes response.body, '555-123-4567'
    assert_select 'input[type="submit"][value="Verify and sign in"]'

    travel 31.seconds
    TwilioVerifyService.expects(:send_verification).once.returns(
      success: true, verification_sid: 'TEST_SMS_RESENT', status: 'pending', code_expires_at: 10.minutes.from_now.to_i
    )
    post resend_sms_verification_two_factor_authentication_path
    assert_redirected_to verify_method_two_factor_authentication_path(type: 'sms')
    assert_equal I18n.t('two_factor_verification.sms.resent'), flash[:notice]
    assert_equal 'TEST_SMS_RESENT', session[TwoFactorAuth::SESSION_KEYS[:challenge]]
  end

  test 'choosing SMS verification again reuses active challenge without sending another code' do
    start_password_step

    TwilioVerifyService.expects(:send_verification).once.with('555-123-4567', purpose: :login, owner: kind_of(String), locale: kind_of(Symbol), sms_credential_id: kind_of(Integer)).returns(
      success: true,
      verification_sid: 'TEST_SMS_SELECTION_IDEMPOTENT',
      status: 'pending', code_expires_at: 10.minutes.from_now.to_i
    )

    post select_sms_verification_two_factor_authentication_path
    assert_redirected_to verify_method_two_factor_authentication_path(type: 'sms')

    post select_sms_verification_two_factor_authentication_path
    assert_redirected_to verify_method_two_factor_authentication_path(type: 'sms')
    assert_equal 'Enter the verification code we sent.', flash[:notice]
  end

  test 'terminal SMS Turbo failure redirects back to send-first state' do
    start_password_step

    TwilioVerifyService.expects(:send_verification).once.with('555-123-4567', purpose: :login, owner: kind_of(String), locale: kind_of(Symbol), sms_credential_id: kind_of(Integer)).returns(
      success: true,
      verification_sid: 'TEST_SMS_TERMINAL_FAILURE',
      status: 'pending', code_expires_at: 10.minutes.from_now.to_i
    )
    TwilioVerifyService.expects(:check_verification).once.returns(
      success: true,
      status: 'max_attempts_reached',
      valid: false
    )

    post select_sms_verification_two_factor_authentication_path
    assert_redirected_to verify_method_two_factor_authentication_path(type: 'sms')

    post process_verification_two_factor_authentication_path(type: 'sms'),
         params: { code: '000000' },
         headers: { 'Accept' => Mime[:turbo_stream].to_s }

    assert_redirected_to verify_method_two_factor_authentication_path(type: 'sms')
    assert_response :see_other

    follow_redirect!
    assert_response :success
    assert_select 'button', text: I18n.t('two_factor_verification.sms.send')
    assert_select 'input[type="submit"][value="Verify and sign in"]', count: 0
  end

  test 'SMS-only sign in sends one SMS code before showing verification page' do
    user = create(:constituent, email: 'sms-only-selection@example.com')
    user.sms_credentials.create!(
      phone_number: '555-987-6543',
      last_sent_at: Time.current,
      verified_at: Time.current
    )

    TwilioVerifyService.expects(:send_verification).once.with('555-987-6543', purpose: :login, owner: kind_of(String), locale: kind_of(Symbol), sms_credential_id: kind_of(Integer)).returns(
      success: true,
      verification_sid: 'TEST_SMS_ONLY_SELECTION',
      status: 'pending', code_expires_at: 10.minutes.from_now.to_i
    )

    post sign_in_path, params: {
      email: user.email,
      password: 'password1234'
    }

    assert_redirected_to verify_method_two_factor_authentication_path(type: 'sms')
    follow_redirect!
    assert_response :success
    assert_select '#sms-help', text: /phone ending in 6543/
    assert_not_includes response.body, '555-987-6543'
  end

  %i[en es].each do |locale|
    test "unavailable verification methods use #{locale} feedback" do
      post sign_in_path(locale: locale), params: { contact: @user.email, password: 'password1234' }
      get verify_method_two_factor_authentication_path(type: 'webauthn', locale: locale)
      assert_redirected_to setup_two_factor_authentication_path(locale: locale)
      assert_equal I18n.t('two_factor_verification.errors.key_unavailable', locale: locale), flash[:alert]
      @user.totp_credentials.destroy_all
      get verify_method_two_factor_authentication_path(type: 'totp', locale: locale)
      assert_equal I18n.t('two_factor_verification.errors.totp_unavailable', locale: locale), flash[:alert]
      get verify_method_two_factor_authentication_path(type: 'unknown', locale: locale)
      assert_redirected_to verify_two_factor_authentication_path(locale: locale)
      assert_equal I18n.t('two_factor_verification.errors.invalid_method', locale: locale), flash[:alert]

      [nil, 'unsupported'].each do |method|
        assert_no_difference('Session.count') do
          post verify_code_two_factor_authentication_path(locale: locale), params: { method: method, code: '123456' }, as: :json
        end
        assert_response :unprocessable_content
        assert_equal({ 'error' => I18n.t('two_factor_verification.errors.invalid_type', locale: locale) }, response.parsed_body)
      end
    end

    test "TOTP and SMS keep #{locale} through forms, errors, resend and verification" do
      post sign_in_path(locale: locale), params: { contact: @user.email, password: 'password1234' }
      assert_redirected_to verify_two_factor_authentication_path(locale: locale)
      follow_redirect!
      assert_select 'a[href=?]', verify_method_two_factor_authentication_path(type: 'totp', locale: locale)
      get verify_method_two_factor_authentication_path(type: 'totp', locale: locale)
      assert_select 'h1', I18n.t('two_factor_verification.totp.heading', locale: locale)
      assert_select 'form[action=?]', process_verification_two_factor_authentication_path(type: 'totp', locale: locale)
      post process_verification_two_factor_authentication_path(type: 'totp', locale: locale), params: { code: 'invalid' }
      assert_response :unprocessable_content
      assert_includes response.body, I18n.t('two_factor_verification.errors.invalid_code', locale: locale)

      TwilioVerifyService.expects(:send_verification).once.returns(success: true, verification_sid: 'TEST_LOCALE', status: 'pending', code_expires_at: 10.minutes.from_now.to_i)
      post select_sms_verification_two_factor_authentication_path(locale: locale)
      assert_redirected_to verify_method_two_factor_authentication_path(type: 'sms', locale: locale)
      follow_redirect!
      assert_select 'h1', I18n.t('two_factor_verification.sms.heading', locale: locale)
      assert_select 'form[action=?]', process_verification_two_factor_authentication_path(type: 'sms', locale: locale)
      assert_select 'form[action=?] button[disabled]', resend_sms_verification_two_factor_authentication_path(locale: locale)
      post resend_sms_verification_two_factor_authentication_path(locale: locale), headers: { 'Accept' => Mime[:turbo_stream].to_s }
      assert_response :success
      assert_select 'turbo-stream[target=sms_resend] #sms-wait[role=timer]'
      assert_select 'button[disabled]', I18n.t('two_factor_verification.sms.resend', locale: locale)

      travel 31.seconds
      TwilioVerifyService.expects(:send_verification).once.returns(success: false)
      post resend_sms_verification_two_factor_authentication_path(locale: locale), headers: { 'Accept' => Mime[:turbo_stream].to_s }
      assert_response :success
      assert_select 'turbo-stream[action=replace][target=sms_resend]'
      assert_includes response.body, I18n.t('two_factor_verification.sms.send_failed', locale: locale)

      TwilioVerifyService.expects(:check_verification).once.returns(success: true, status: 'pending', valid: false)
      post process_verification_two_factor_authentication_path(type: 'sms', locale: locale), params: { code: 'invalid' }
      assert_response :unprocessable_content
      assert_includes response.body, I18n.t('two_factor_verification.errors.invalid_code', locale: locale)
      TwilioVerifyService.expects(:check_verification).once.returns(success: true, status: 'approved', valid: true)
      assert_difference('Session.count', 1) do
        post process_verification_two_factor_authentication_path(type: 'sms', locale: locale), params: { code: '123456' }
      end
      assert_response :redirect
    end
  end

  private

  def start_password_step
    post sign_in_path, params: {
      email: @user.email,
      password: 'password1234'
    }

    assert_redirected_to verify_two_factor_authentication_path
  end
end
