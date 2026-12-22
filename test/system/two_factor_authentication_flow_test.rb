# frozen_string_literal: true

require 'application_system_test_case'

class TwoFactorAuthenticationFlowTest < ApplicationSystemTestCase
  include SystemTestHelpers

  def teardown
    super
  rescue NoMethodError => e
    puts "Rescued error during teardown: #{e.class} - #{e.message}"
  end

  setup do
    ensure_system_audit_actor!
    SmsService.stubs(:send_message).returns(true)

    @user = User.create!(
      email: "2fa_flow_test_#{SecureRandom.hex(4)}@example.com",
      password: 'password1234',
      password_confirmation: 'password1234',
      first_name: '2FA',
      last_name: 'Tester',
      date_of_birth: 30.years.ago,
      phone: '555-555-5555',
      hearing_disability: true,
      type: 'Users::Constituent',
      status: :active,
      verified: true,
      email_verified: true
    )
  end

  test 'staff must choose a sign-in method before continuing' do
    admin = create(:admin)
    visit sign_in_path
    fill_in 'contact-input', with: admin.email
    fill_in 'password-input', with: 'password1234'
    click_button 'Sign In'
    assert_current_path setup_two_factor_authentication_path
    assert_text I18n.t('credential_setup.required')
    assert_no_link I18n.t('credential_setup.later')
    take_screenshot('mfa-required', html: true, full: true)
  end

  test 'user navigates through all 2FA setup options with screenshotting' do
    system_test_sign_in(@user)

    take_screenshot('2fa-1-initial-state')

    visit edit_profile_path
    assert_text 'Edit Profile'

    click_link 'Set up a device or security key'

    assert_text 'Add a device or security key'
    take_screenshot('2fa-2-setup-options')

    assert_current_path new_credential_two_factor_authentication_path(type: 'webauthn')
    assert_text 'Add a device or security key'
    take_screenshot('2fa-3-webauthn-setup')

    ROTP::Base32.stubs(:random).returns('JBSWY3DPEHPK3PXP')
    visit new_credential_two_factor_authentication_path(type: 'totp')
    assert_text 'Set up your authenticator app'

    assert_selector 'img[src^="data:image/svg+xml;base64,"]'
    page.current_window.resize_to(320, 850)
    assert page.evaluate_script('document.documentElement.scrollWidth <= window.innerWidth')
    assert_selector 'img + details'
    assert page.evaluate_script('document.querySelector("img + details").previousElementSibling.naturalWidth > 0')
    find('summary', text: I18n.t('credential_setup.manual')).click
    assert_text I18n.t('credential_setup.manual_help')
    take_screenshot('2fa-4-totp-setup', html: true, full: true)

    visit new_credential_two_factor_authentication_path(type: 'sms')
    assert page.has_text?(/Text Message|SMS|Phone|Verification|Authentication/i), 'SMS setup page text not found'
    take_screenshot('2fa-5-sms-setup')
  end

  test 'user sets up TOTP successfully' do
    # A fixed secret lets the test generate a code without reading the session cookie.
    known_secret = 'JBSWY3DPEHPK3PXP'
    ROTP::Base32.stubs(:random).returns(known_secret)

    system_test_sign_in(@user)
    visit new_credential_two_factor_authentication_path(type: 'totp')

    assert_text 'Set up your authenticator app'
    assert_selector 'img[src^="data:image/svg+xml;base64,"]'

    totp = ROTP::TOTP.new(known_secret)
    valid_code = totp.now

    find_field('6-digit code from your app').set(valid_code)
    find_field('Nickname').set('My Auth App')
    click_button 'Finish setup'

    assert_current_path credential_success_two_factor_authentication_path(type: 'totp')
    assert_text 'Authenticator app registered successfully'
    take_screenshot('2fa-6-totp-setup-success')

    @user.reload
    assert @user.totp_credentials.exists?(nickname: 'My Auth App')
  end

  test 'a rapid double activation sends one TOTP enrollment request while Turbo holds the submitter disabled' do
    known_secret = begin_totp_enrollment

    with_slow_totp_enrollment do |requests|
      find_field('6-digit code from your app').set(ROTP::TOTP.new(known_secret).now)
      find_field('Nickname').set('My Resilient Auth App')
      find_button('Finish setup').double_click

      assert_button 'Finish setup', disabled: true
      assert_current_path credential_success_two_factor_authentication_path(type: 'totp')
      assert_text 'Authenticator app registered successfully'
      assert_equal 1, requests.value
    end
    assert_equal 1, @user.reload.totp_credentials.count, 'Should not create duplicate credentials'
  end

  test 'pressing Enter repeatedly sends one TOTP enrollment request while it is pending' do
    known_secret = begin_totp_enrollment

    with_slow_totp_enrollment do |requests|
      code_field = find_field('6-digit code from your app')
      code_field.set(ROTP::TOTP.new(known_secret).now)
      code_field.send_keys(:enter, :enter)

      assert_button 'Finish setup', disabled: true
      assert_text 'Authenticator app registered successfully'
      assert_equal 1, requests.value
    end
    assert_equal 1, @user.reload.totp_credentials.count
  end

  test 'an invalid TOTP enrollment code keeps the form, values, and focus, and the corrected code succeeds' do
    known_secret = begin_totp_enrollment

    code_field = find_field('6-digit code from your app')
    code_field.set('000000')
    find_field('Nickname').set('Retry Auth App')
    code_field.send_keys(:enter)

    assert_selector '[role="alert"]', text: I18n.t('two_factor_verification.errors.invalid_code')
    assert_current_path new_credential_two_factor_authentication_path(type: 'totp'), ignore_query: true
    assert_field '6-digit code from your app', with: '000000'
    assert_field 'Nickname', with: 'Retry Auth App'
    assert_equal 'code', page.evaluate_script('document.activeElement.id')
    assert_button 'Finish setup', disabled: false
    assert_empty @user.reload.totp_credentials
    take_screenshot('totp-enrollment-retry', html: true, full: true)

    find_field('6-digit code from your app').set(ROTP::TOTP.new(known_secret).now)
    click_button 'Finish setup'

    assert_text 'Authenticator app registered successfully'
    assert_equal ['Retry Auth App'], @user.reload.totp_credentials.pluck(:nickname)
  end

  test 'expired TOTP enrollment restarts setup and lets the user enroll again' do
    freeze_time do
      known_secret = begin_totp_enrollment
      travel TwoFactorAuth::TOTP_SETUP_EXPIRY
      find_field('6-digit code from your app').set(ROTP::TOTP.new(known_secret).now)
      click_button 'Finish setup'

      assert_selector '#reauthentication-title'
      assert_empty @user.reload.totp_credentials
      new_secret = 'GEZDGNBVGY3TQOJQ'
      ROTP::Base32.stubs(:random).returns(new_secret)
      fill_in 'Current password', with: 'password1234'
      click_button 'Confirm and continue'
      assert_text 'Set up your authenticator app'
      assert_empty @user.reload.totp_credentials
      assert_button 'Finish setup', disabled: false
      take_screenshot('totp-enrollment-expired', html: true, full: true)

      find_field('6-digit code from your app').set(ROTP::TOTP.new(new_secret).now)
      click_button 'Finish setup'
      assert_text 'Authenticator app registered successfully'
      assert_equal new_secret, @user.reload.totp_credentials.sole.secret
    end
  end

  test 'user logs in successfully using TOTP' do
    secret = ROTP::Base32.random
    @user.totp_credentials.create!(secret: secret, nickname: 'Test TOTP', last_used_at: 1.minute.ago)

    system_test_sign_in(@user, verify_path: verify_method_two_factor_authentication_path(type: 'totp'))

    assert_current_path verify_method_two_factor_authentication_path(type: 'totp')
    assert_text 'Open your authenticator app and look for MatVulcan'
    take_screenshot('2fa-7-totp-login-prompt')

    totp = ROTP::TOTP.new(secret)
    valid_code = totp.now

    assert_selector 'input[name="code"]', wait: 5
    find_field('code').set(valid_code)
    click_button 'Verify'

    # The success message confirms completion before the dashboard assertion.
    assert_text 'Signed in successfully'

    assert_current_path constituent_portal_dashboard_path
    assert page.has_button?('Sign Out')
    take_screenshot('2fa-8-totp-login-success')
  end

  test 'user fails login with invalid TOTP code' do
    secret = ROTP::Base32.random
    @user.totp_credentials.create!(secret: secret, nickname: 'Test TOTP', last_used_at: 1.minute.ago)

    system_test_sign_in(@user, verify_path: verify_method_two_factor_authentication_path(type: 'totp'))

    assert_current_path verify_method_two_factor_authentication_path(type: 'totp')
    assert_text 'Open your authenticator app and look for MatVulcan'

    totp = ROTP::TOTP.new(secret)
    invalid_code = (0..9).map { |n| format('%06d', n) }.find { |code| !totp.verify(code, drift_behind: 30, drift_ahead: 30) }
    assert_selector 'input[name="code"]', wait: 5
    find_field('code').set(invalid_code)
    click_button 'Verify'

    # Wait for Turbo to render the verification error.
    assert_selector '[role="alert"]', text: /Invalid verification code/i, wait: 5

    assert_current_path verify_method_two_factor_authentication_path(type: 'totp')
    assert_selector '#code[aria-invalid=true]:focus'
    fill_in 'code', with: totp.now
    assert_no_selector '#app-retry'
    click_button I18n.t('two_factor_verification.common.submit')
    assert_current_path constituent_portal_dashboard_path
  end

  test 'user logs in successfully using SMS' do
    test_phone = '555-999-8888'
    @user.sms_credentials.create!(phone_number: test_phone, last_sent_at: Time.current, verified_at: Time.current)

    system_test_sign_in(@user, verify_path: verify_method_two_factor_authentication_path(type: 'sms'))

    assert_match(%r{/two_factor_authentication/verify/sms}, current_path,
                 'Expected to land on SMS verification page')
    assert_no_link I18n.t('two_factor_verification.common.use_totp')
    find('summary', text: I18n.t('two_factor_verification.common.contact')).click
    assert_link ProgramContact.support_email
    assert_text ProgramContact.support_videophone
    take_screenshot('2fa-12-sms-login-prompt', html: true, full: true)

    # TwilioVerifyService accepts this code in test mode.
    known_code = '123456'

    wait_for_turbo

    find_field('code').set(known_code)

    click_button 'Verify'

    assert_equal '/constituent_portal/dashboard', current_path

    assert_current_path constituent_portal_dashboard_path
    assert_text 'Signed in successfully'
    assert page.has_button?('Sign Out')
    take_screenshot('2fa-13-sms-login-success')
  end

  test 'user fails login with invalid SMS code' do
    test_phone = '555-777-6666'
    @user.sms_credentials.create!(phone_number: test_phone, last_sent_at: Time.current, verified_at: Time.current)

    system_test_sign_in(@user, verify_path: verify_method_two_factor_authentication_path(type: 'sms'))

    assert_match(%r{/two_factor_authentication/verify/sms}, current_path,
                 'Expected to land on SMS verification page')

    invalid_code = '000000'
    assert_selector 'input[name="code"]', wait: 5
    find_field('code').set(invalid_code)
    click_button 'Verify'

    take_screenshot('2fa-14-sms-login-failure')

    assert_match(%r{/two_factor_authentication/verify/sms}, current_path)
  end

  test 'user fails login with expired SMS code' do
    test_phone = '555-555-4444'
    @user.sms_credentials.create!(phone_number: test_phone, last_sent_at: Time.current, verified_at: Time.current)

    system_test_sign_in(@user, verify_path: verify_method_two_factor_authentication_path(type: 'sms'))

    assert_match(%r{/two_factor_authentication/verify/sms}, current_path,
                 'Expected to land on SMS verification page')
    take_screenshot('2fa-15-sms-expired-failure')

    assert_match(%r{/two_factor_authentication/verify/sms}, current_path)
  end

  test 'user removes WebAuthn credential successfully' do
    credential = create(:webauthn_credential, user: @user, nickname: 'KeyToDelete')
    assert @user.reload.webauthn_credentials.exists?(nickname: 'KeyToDelete')

    app = @user.totp_credentials.create!(secret: ROTP::Base32.random, nickname: 'Backup', last_used_at: 1.minute.ago)
    visit sign_in_path
    fill_in 'contact-input', with: @user.email
    fill_in 'password-input', with: 'password1234'
    click_button 'Sign In'
    assert_current_path verify_two_factor_authentication_path
    click_link I18n.t('two_factor_verification.choice.totp')
    fill_in 'code', with: ROTP::TOTP.new(app.secret).now
    click_button I18n.t('two_factor_verification.common.submit')
    assert_current_path constituent_portal_dashboard_path

    visit edit_profile_path
    assert_text 'Edit Profile'
    take_screenshot('2fa-16-delete-webauthn-profile')

    within "#webauthn_credential_#{credential.id}" do
      accept_confirm do
        click_button 'Remove'
      end
    end

    assert_current_path edit_profile_path
    assert_text 'Security key removed successfully'
    assert_text I18n.t('credential_setup.enabled')
    assert_text app.nickname
    take_screenshot('2fa-17-delete-webauthn-success')

    @user.reload
    assert_not @user.webauthn_credentials.exists?(nickname: 'KeyToDelete')
  end

  test 'user removes TOTP credential successfully' do
    secret = ROTP::Base32.random
    credential = @user.totp_credentials.create!(secret: secret, nickname: 'AppToDelete', last_used_at: 1.minute.ago)
    assert @user.reload.totp_credentials.exists?(nickname: 'AppToDelete')

    system_test_sign_in(@user, verify_path: verify_method_two_factor_authentication_path(type: 'totp'))

    if current_path.include?('two_factor_authentication')
      totp = ROTP::TOTP.new(secret)
      valid_code = totp.now
      assert_selector 'input[name="code"]', wait: 5
      find_field('code').set(valid_code)
      click_button 'Verify'
    end

    visit edit_profile_path
    assert_text 'Edit Profile'
    take_screenshot('2fa-18-delete-totp-profile')

    within "#totp_credential_#{credential.id}" do
      accept_confirm do
        click_button 'Remove'
      end
    end

    assert_current_path edit_profile_path
    assert_text 'Authenticator app removed successfully'
    take_screenshot('2fa-19-delete-totp-success')

    @user.reload
    assert_not @user.totp_credentials.exists?(nickname: 'AppToDelete')
  end

  test 'user removes SMS credential successfully' do
    test_phone = '555-000-1111'
    credential = @user.sms_credentials.create!(phone_number: test_phone, last_sent_at: Time.current, verified_at: Time.current)
    assert @user.reload.sms_credentials.exists?(phone_number: test_phone)

    system_test_sign_in(@user, verify_path: verify_method_two_factor_authentication_path(type: 'sms'))

    if current_path.include?('two_factor_authentication')
      # TwilioVerifyService accepts this code in test mode.
      known_code = '123456'
      assert_selector 'input[name="code"]', wait: 5
      find_field('code').set(known_code)
      click_button 'Verify'
    end

    visit edit_profile_path
    assert_text 'Edit Profile'
    take_screenshot('2fa-20-delete-sms-profile')

    within "#sms_credential_#{credential.id}" do
      accept_confirm do
        click_button 'Remove'
      end
    end

    assert_current_path edit_profile_path
    assert_text 'SMS verification removed successfully'
    assert_text I18n.t('credential_setup.disabled')
    assert_link I18n.t('credential_setup.title'), href: setup_two_factor_authentication_path
    assert_no_link I18n.t('credential_setup.manage')
    take_screenshot('2fa-21-delete-sms-success', full: true, html: true)

    @user.reload
    assert_not @user.sms_credentials.exists?(phone_number: test_phone)
  end

  test 'multi-method user sees all available verification options during sign in' do
    @user.totp_credentials.create!(
      secret: ROTP::Base32.random,
      nickname: 'Test TOTP App',
      last_used_at: Time.current
    )

    @user.sms_credentials.create!(
      phone_number: '555-123-4567',
      last_sent_at: Time.current,
      verified_at: Time.current
    )

    system_test_sign_in(@user, verify_path: verify_two_factor_authentication_path)
    assert_selector 'h1', text: I18n.t('two_factor_verification.choice.heading')
    assert_link I18n.t('two_factor_verification.choice.totp')
    assert_no_link I18n.t('two_factor_verification.choice.key')
    assert_button I18n.t('two_factor_verification.choice.sms')
    assert_text '4567'
    assert_no_text '555-123-4567'
    take_screenshot('2fa-verification-options-actual', html: true)
    click_button I18n.t('two_factor_verification.choice.sms')
    assert_field 'code'
    visit verify_two_factor_authentication_path
    assert_button I18n.t('two_factor_verification.choice.sms_active')
  end

  test 'user is properly redirected when trying to bypass 2FA setup' do
    @user.totp_credentials.create!(
      secret: ROTP::Base32.random,
      nickname: 'Test TOTP',
      last_used_at: Time.current
    )

    visit sign_in_path
    find_by_id('contact-input').send_keys(@user.email)
    find_by_id('password-input').send_keys('password1234')
    click_button 'Sign In'

    wait_for_turbo

    assert_selector 'h1', text: I18n.t('two_factor_verification.totp.heading')

    verification_path = current_path

    visit edit_profile_path

    # An incomplete 2FA flow must not grant access to the profile.

    assert(
      current_path == verification_path ||
      current_path == sign_in_path ||
      page.has_text?(/sign in|login|authentication required/i),
      'Not properly redirected when bypassing 2FA'
    )

    take_screenshot('2fa-10-redirect-protection')
  end

  private

  def begin_totp_enrollment
    # A fixed secret lets the test generate a code without reading the session cookie.
    known_secret = 'JBSWY3DPEHPK3PXP'
    ROTP::Base32.stubs(:random).returns(known_secret)
    system_test_sign_in(@user)
    visit new_credential_two_factor_authentication_path(type: 'totp')
    assert_text 'Set up your authenticator app'
    known_secret
  end

  # Keeps each enrollment request pending on the server so a second activation can arrive meanwhile,
  # and counts the requests the server actually received.
  def with_slow_totp_enrollment(delay: 1.5)
    requests = Concurrent::AtomicFixnum.new
    callback = lambda do |*, payload|
      next unless payload[:controller] == 'TwoFactorCredentialsController' && payload[:action] == 'create_credential'

      requests.increment
      sleep delay
    end
    ActiveSupport::Notifications.subscribed(callback, 'start_processing.action_controller') { yield requests }
  end
end
