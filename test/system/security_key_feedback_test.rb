# frozen_string_literal: true

require 'application_system_test_case'
require 'webauthn/fake_client'

class SecurityKeyFeedbackTest < ApplicationSystemTestCase
  %i[en es].each do |locale|
    test "security key failures remain private and retry completes sign in in #{locale}" do
      @locale = locale
      original_origins = WebAuthn.configuration.allowed_origins
      original_rp_id = WebAuthn.configuration.rp_id
      visit sign_in_path(locale: locale)
      capture('security-key-sign-in')
      origin = URI.parse(page.current_url)
      WebAuthn.configuration.allowed_origins = ["#{origin.scheme}://#{origin.host}:#{origin.port}"]
      WebAuthn.configuration.rp_id = origin.host
      client = WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
      user = create(:constituent, email_verified: true, verified: true)
      registration = client.create(challenge: SecureRandom.urlsafe_base64(32), rp_id: origin.host)
      credential = WebAuthn::Credential.from_create(registration)
      create(:webauthn_credential, user: user, external_id: credential.id, public_key: credential.public_key)

      user.totp_credentials.create!(secret: ROTP::Base32.random_base32, nickname: 'Authenticator')
      user.sms_credentials.create!(phone_number: '410-555-1234', verified_at: Time.current)

      fill_in 'contact-input', with: user.email
      fill_in 'password-input', with: 'password1234'
      click_button I18n.t('sessions.form.submit', locale: locale)
      assert_current_path verify_two_factor_authentication_path(locale: locale)
      assert_selector 'h1', text: I18n.t('two_factor_verification.choice.heading', locale: locale)
      capture('security-key-method-choice')
      exercise_code_methods(user.totp_credentials.sole)
      click_link I18n.t('two_factor_verification.common.use_key', locale: locale)
      assert_current_path verify_method_two_factor_authentication_path(type: 'webauthn', locale: locale)
      assert_selector "html[lang='#{locale}']", visible: :all
      assert_selector 'h1', text: I18n.t('security_key_verification.page.heading', locale: locale)
      assert_selector '#security-key-feedback[role="status"][aria-live="polite"][aria-atomic="true"]', visible: :all
      assert_selector 'button[aria-describedby~="security-key-feedback"][aria-describedby~="security-key-instructions"]'
      assert_selector '#security-key-instructions strong', text: verification_button
      assert_selector 'h2', text: I18n.t('security_key_verification.page.alternatives', locale: locale)
      assert_selector 'details:not([open]) summary', text: I18n.t('security_key_verification.page.help', locale: locale)
      capture('security-key-ready')
      page.current_window.resize_to(390, 844)
      capture('security-key-ready-mobile')
      page.current_window.resize_to(1200, 900)

      page.execute_script(<<~JS)
        const originalFetch = window.fetch;
        window.fetch = (...args) => {
          window.fetch = originalFetch;
          return Promise.reject(new TypeError('Simulated offline options request'));
        };
      JS
      click_button verification_button
      assert_feedback(:optionsError)
      capture('security-key-options-failure')

      install_authenticator_prompt
      click_button verification_button
      assert_button verification_button, disabled: true
      assert_selector '#security-key-feedback', text: feedback(:preparing)
      assert_selector 'button[aria-disabled="true"]'
      assert_selector 'html[data-key-prompt="ready"]', visible: :all
      capture('security-key-pending')
      page.execute_script("window.keyPrompt.reject(new DOMException('User cancelled', 'NotAllowedError'))")
      @retry = true
      assert_feedback(:NotAllowedError)
      assert_selector '#security-key-feedback strong', text: I18n.t('security_key_verification.page.incomplete', locale: locale)
      assert_no_selector '#security-key-instructions strong'
      capture('security-key-cancelled')
      page.current_window.resize_to(390, 844)
      capture('security-key-retry-mobile')
      page.current_window.resize_to(320, 850)
      find('details summary').click
      assert_link I18n.t('portal_self_service.account_recovery.title', locale: locale)
      assert_selector 'details', text: I18n.t('security_key_verification.page.review', locale: locale)
      assert page.evaluate_script('document.documentElement.scrollWidth <= window.innerWidth')
      capture('security-key-retry-help')
      find('details summary').click
      page.current_window.resize_to(1200, 900)

      click_button verification_button
      assertion = sign_assertion(client, origin.host)
      assertion['id'] = assertion['rawId'] = Base64.urlsafe_encode64('unknown-key', padding: false)
      finish_prompt(assertion)
      assert_feedback(:failed)
      assert_no_selector '#security-key-feedback strong'
      assert_no_text 'Credential not found'
      assert_button verification_button, disabled: false
      assert_current_path verify_method_two_factor_authentication_path(type: 'webauthn', locale: locale)
      page.current_window.resize_to(390, 844)
      capture('security-key-server-rejection-narrow')

      click_button verification_button
      assertion = sign_assertion(client, origin.host)
      user.update!(status: :suspended)
      finish_prompt(assertion)
      assert_selector '#security-key-feedback', text: code_copy('errors.user_session')
      assert_button verification_button, disabled: false
      assert_equal 0, user.webauthn_credentials.sole.reload.sign_count
      assert_empty user.sessions
      capture('security-key-missing-session-narrow')
      user.update!(status: :active)

      click_button verification_button
      assert_selector '#security-key-feedback', text: code_copy('errors.user_session')
      assert_button verification_button, disabled: false
      assert_no_selector 'html[data-key-prompt="ready"]', visible: :all
      capture('security-key-cleared-session-narrow')

      @retry = false
      visit sign_in_path(locale: locale)
      fill_in 'contact-input', with: user.email
      fill_in 'password-input', with: 'password1234'
      click_button I18n.t('sessions.form.submit', locale: locale)
      click_link I18n.t('two_factor_verification.choice.key', locale: locale)
      assert_current_path verify_method_two_factor_authentication_path(type: 'webauthn', locale: locale)
      install_authenticator_prompt

      TwoFactorAuthenticationsController.any_instance.expects(:_create_and_set_session_cookie).returns(nil)
      click_button verification_button
      finish_prompt(sign_assertion(client, origin.host))
      assert_feedback(:session_failed)
      capture('security-key-session-failure-narrow')
      TwoFactorAuthenticationsController.any_instance.unstub(:_create_and_set_session_cookie)

      visit sign_in_path(locale: locale)
      fill_in 'contact-input', with: user.email
      fill_in 'password-input', with: 'password1234'
      click_button I18n.t('sessions.form.submit', locale: locale)
      click_link I18n.t('two_factor_verification.choice.key', locale: locale)
      install_authenticator_prompt
      click_button verification_button
      finish_prompt(sign_assertion(client, origin.host, sign_count: 2))
      assert_current_path constituent_portal_dashboard_path, ignore_query: true
      assert_selector 'h1', text: 'Dashboard'
      assert_equal 2, user.webauthn_credentials.sole.reload.sign_count
      capture('security-key-retry-signed-in')
    ensure
      WebAuthn.configuration.allowed_origins = original_origins
      WebAuthn.configuration.rp_id = original_rp_id
    end
  end

  test 'public locale stays on verification while setup retains its default language' do
    @locale = :es
    user = create(:constituent, email_verified: true, verified: true)
    visit sign_in_path(locale: :es)
    fill_in 'contact-input', with: user.email
    fill_in 'password-input', with: 'password1234'
    click_button I18n.t('sessions.form.submit', locale: :es)
    assert_current_path constituent_portal_dashboard_path(locale: :es)
    visit setup_two_factor_authentication_path(locale: :es)
    assert_selector 'html[lang=en]', visible: :all
    assert_selector 'h1', text: I18n.t('credential_setup.title')
    capture('mfa-setup-default-language')

    user.totp_credentials.create!(secret: ROTP::Base32.random_base32, nickname: 'Authenticator')
    user.sms_credentials.create!(phone_number: '410-555-1234', verified_at: Time.current)
    visit setup_two_factor_authentication_path(locale: :es)
    assert_text I18n.t('two_factor_verification.already_secured', locale: :en)
    capture('mfa-already-secured-default-language')

    click_button 'Sign Out', match: :first
    assert_current_path sign_in_path
    visit sign_in_path(locale: :es)
    fill_in 'contact-input', with: user.email
    fill_in 'password-input', with: 'password1234'
    click_button I18n.t('sessions.form.submit', locale: :es)
    assert_current_path verify_two_factor_authentication_path(locale: :es)
    visit verify_method_two_factor_authentication_path(type: 'unknown', locale: :es)
    assert_selector 'html[lang=es]', visible: :all
    assert_text I18n.t('two_factor_verification.errors.invalid_method', locale: :es)
    page.current_window.resize_to(390, 844)
    capture('mfa-invalid-method-narrow')
  end

  test 'security key enrollment uses live options and persists the returned credential and nickname' do
    @locale = :en
    original_origins = WebAuthn.configuration.allowed_origins
    original_rp_id = WebAuthn.configuration.rp_id
    user = create(:constituent, email_verified: true, verified: true)
    system_test_sign_in(user)
    visit new_credential_two_factor_authentication_path(type: 'webauthn')
    origin = URI.parse(page.current_url)
    WebAuthn.configuration.allowed_origins = ["#{origin.scheme}://#{origin.host}:#{origin.port}"]
    WebAuthn.configuration.rp_id = origin.host
    client = WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
    page.execute_script(<<~'JS')
      navigator.credentials.create = ({publicKey}) => new Promise(resolve => {
        window.enrollmentPrompt = {
          resolve,
          challenge: btoa(String.fromCharCode(...new Uint8Array(publicKey.challenge)))
            .replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
        };
        document.documentElement.dataset.enrollmentPrompt = 'ready';
      });
    JS
    fill_in 'webauthn_credential_nickname', with: 'Office key'
    click_button 'Continue to device or key setup'
    assert_selector 'html[data-enrollment-prompt="ready"]', visible: :all
    assert_button 'Continue to device or key setup', disabled: true
    capture('security-key-enrollment-pending')
    registration = client.create(challenge: page.evaluate_script('window.enrollmentPrompt.challenge'), rp_id: origin.host)
    assert_difference 'user.webauthn_credentials.count', 1 do
      page.execute_script(<<~JS, registration)
        const data = arguments[0];
        const buffer = value => Uint8Array.from(atob(value.replace(/-/g, '+').replace(/_/g, '/')), c => c.charCodeAt(0)).buffer;
        data.rawId = buffer(data.rawId);
        for (const key of ['clientDataJSON', 'attestationObject']) data.response[key] = buffer(data.response[key]);
        data.getClientExtensionResults = () => ({});
        window.enrollmentPrompt.resolve(data);
      JS
      assert_current_path credential_success_two_factor_authentication_path(type: 'webauthn')
    end
    credential = user.webauthn_credentials.reload.sole
    assert_equal 'Office key', credential.nickname
    assert_equal registration.fetch('id'), credential.external_id
    capture('security-key-enrollment-saved')
  ensure
    WebAuthn.configuration.allowed_origins = original_origins
    WebAuthn.configuration.rp_id = original_rp_id
  end

  test 'exhausted SMS checks block another text beyond the usual wait and a later sign-in succeeds' do
    @locale = :en
    user = create(:constituent, :active)
    user.sms_credentials.create!(phone_number: '410-555-0164', verified_at: Time.current)
    system_test_sign_in(user, verify_path: verify_method_two_factor_authentication_path(type: 'sms'))
    assert_field code_copy('common.code_label')
    attempt = exhaust_sms_checks('+14105550164')
    assert_no_link code_copy('common.use_totp')
    assert_no_link code_copy('common.use_key')
    assert_selector 'summary', text: code_copy('common.contact')
    capture('mfa-sms-exhausted-only')
    travel 35.seconds
    click_button code_copy('sms.send')
    assert_text code_copy('sms.send_failed')
    assert_no_field code_copy('common.code_label')
    assert_nil attempt.reload.finished_at

    travel_to attempt.ownership_expires_at + 1.second
    click_button code_copy('sms.send')
    assert_current_path sign_in_path
    fill_in 'contact-input', with: user.email
    fill_in 'password-input', with: 'password1234'
    click_button 'Sign In'
    assert_field code_copy('common.code_label')
    assert_text code_copy('sms.sent')
    assert_not_nil attempt.reload.finished_at
    page.current_window.resize_to(390, 844)
    capture('mfa-sms-retry-narrow')
    fill_in code_copy('common.code_label'), with: '123456'
    click_button code_copy('common.submit')
    assert_current_path user_dashboard_path(user)
  end

  private

  def exhaust_sms_checks(destination)
    attempt = SmsVerificationAttempt.find_by!(purpose: 'login', finished_at: nil)
    response = { sid: attempt.verification_sid, service_sid: attempt.service_sid, to: destination, channel: 'sms', status: 'max_attempts_reached' }
    TwilioVerifyService.stubs(:provider_check).returns(response)
    fill_in code_copy('common.code_label'), with: '000000'
    click_button code_copy('common.submit')
    assert_text code_copy('errors.max_attempts_reached')
    TwilioVerifyService.unstub(:provider_check)
    assert_no_field code_copy('common.code_label')
    assert_equal SmsVerificationAttempt::MAX_CHECKS, attempt.reload.checks_count
    assert_nil attempt.finished_at
    attempt
  end

  def exercise_code_methods(credential)
    click_link I18n.t('two_factor_verification.choice.totp', locale: @locale)
    assert_current_path verify_method_two_factor_authentication_path(type: 'totp', locale: @locale)
    assert_selector 'h1', text: code_copy('totp.heading')
    capture('mfa-totp-ready')
    totp = ROTP::TOTP.new(credential.secret)
    invalid_code = (0..10).map { |n| format('%06d', n) }.find { |code| !totp.verify(code, drift_behind: 30, drift_ahead: 30) }
    fill_in code_copy('common.code_label'), with: invalid_code
    click_button code_copy('common.submit')
    assert_text code_copy('errors.invalid_code')
    assert_selector '#code[aria-invalid=true]:focus'
    assert_selector '#app-retry', text: code_copy('totp.retry')
    assert_equal [0, 6], page.evaluate_script('[document.activeElement.selectionStart, document.activeElement.selectionEnd]')
    assert_field code_copy('common.code_label')
    page.current_window.resize_to(390, 844)
    capture('mfa-totp-invalid-narrow')
    page.current_window.resize_to(1200, 900)

    click_button code_copy('common.use_sms')
    assert_current_path verify_method_two_factor_authentication_path(type: 'sms', locale: @locale)
    assert_text code_copy('sms.sent')
    assert_selector 'h1', text: code_copy('sms.heading')
    capture('mfa-sms-sent')
    assert_selector '#sms-wait[role=timer]', text: /0:\d{2}/
    assert_no_button code_copy('sms.resend'), visible: :visible
    assert_no_text '410-555-1234'
    assert_text '1234'
    capture('mfa-sms-resend-wait')
    click_link code_copy('common.use_totp')
    assert_selector '#app-help'
    travel 31.seconds do
      page.go_back
      assert_button code_copy('sms.resend')
      click_button code_copy('sms.resend')
      assert_selector '#sms_resend', text: code_copy('sms.resent')
      assert_selector '#sms-wait[role=timer]'
      capture('mfa-sms-resent')
      exhaust_sms_checks('+14105551234')
      assert_link code_copy('common.use_totp')
      assert_link code_copy('common.use_key')
      page.current_window.resize_to(390, 844)
      capture('mfa-sms-expired-narrow')
    end
    page.current_window.resize_to(1200, 900)
  end

  def code_copy(key)
    I18n.t("two_factor_verification.#{key}", locale: @locale)
  end

  def verification_button
    I18n.t(@retry ? 'security_key_verification.page.retry' : 'security_key_verification.page.submit', locale: @locale)
  end

  def feedback(key, locale: @locale)
    I18n.t("security_key_verification.feedback.#{key}", locale: locale)
  end

  def assert_feedback(key, locale: @locale)
    assert_selector '#security-key-feedback', text: feedback(key, locale: locale)
    assert_button verification_button, disabled: false
    assert_selector 'button[aria-disabled="false"]'
  end

  def install_authenticator_prompt
    page.execute_script(<<~'JS')
      navigator.credentials.get = ({publicKey}) => new Promise((resolve, reject) => {
        const bytes = String.fromCharCode(...new Uint8Array(publicKey.challenge));
        window.keyPrompt = {
          resolve,
          reject: error => { document.documentElement.dataset.keyPrompt = ''; reject(error); },
          challenge: btoa(bytes).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
        };
        document.documentElement.dataset.keyPrompt = 'ready';
      });
    JS
  end

  def sign_assertion(client, rp_id, sign_count: 1)
    assert_selector 'html[data-key-prompt="ready"]', visible: :all
    challenge = page.evaluate_script('window.keyPrompt.challenge')
    client.get(challenge: challenge, rp_id: rp_id, user_verified: true, sign_count: sign_count)
  end

  def finish_prompt(assertion)
    page.execute_script(<<~JS, assertion)
      const data = arguments[0];
      const buffer = value => Uint8Array.from(atob(value.replace(/-/g, '+').replace(/_/g, '/')), c => c.charCodeAt(0)).buffer;
      data.rawId = buffer(data.rawId);
      for (const key of ['clientDataJSON', 'authenticatorData', 'signature', 'userHandle']) {
        data.response[key] = data.response[key] ? buffer(data.response[key]) : null;
      }
      data.getClientExtensionResults = () => ({});
      document.documentElement.dataset.keyPrompt = '';
      window.keyPrompt.resolve(data);
    JS
  end

  def capture(label)
    assert_empty page.evaluate_script('window.__systemTestErrors')
    label = "#{label}-#{@locale}"
    @screenshot_artifact_label = label
    increment_unique
    page.save_screenshot(image_path, full: true) # rubocop:disable Lint/Debugger -- Required authentication feedback evidence.
    File.write(image_path.sub(/\.png\z/, '.html'), page.html)
    write_screenshot_sidecar(image_path, label: label, html_saved: true)
    puts screenshot_log_message(image_path)
  ensure
    @screenshot_artifact_label = nil
  end
end
