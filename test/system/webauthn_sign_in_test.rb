# frozen_string_literal: true

require 'application_system_test_case'

class WebauthnSignInTest < ApplicationSystemTestCase
  include SystemTestAuthentication

  setup do
    ensure_system_audit_actor!
  end

  # Teardown can raise NoMethodError during browser cleanup; the error is logged instead of failing the test.
  def teardown
    super
  rescue NoMethodError => e
    puts "Rescued error during teardown: #{e.class} - #{e.message}"
  end

  test 'registration redirects to welcome page with 2FA setup option' do
    reset_session!

    visit registration_completion_path(email: 'new_2fa_user@example.com')
    assert_text I18n.t('registration_verification.complete_title')

    fill_in 'First Name', with: '2FA'
    fill_in 'Last Name', with: 'Tester'
    fill_in 'Password', with: 'password1234'
    fill_in 'Confirm Password', with: 'password1234'

    # The native date field uses YYYY-MM-DD.
    fill_in 'Date of Birth', with: '1990-01-01'

    select 'English', from: 'Language Preference'

    # Email is the default delivery preference, so this case needs no address.

    click_button 'Create Account'

    assert_current_path welcome_path
    assert_text 'Welcome to Maryland Accessible Telecommunications'
    assert_selector 'a', text: 'Set Up Two-Factor Authentication'

    click_link 'Skip and Continue to Dashboard'
    assert_current_path constituent_portal_dashboard_path

    assert_selector '.bg-warning-100', text: I18n.t('credential_setup.title')
  end

  test 'user with WebAuthn gets redirected to verification page' do
    user = create(:constituent, :with_webauthn_credential, :active)
    user.update!(email_verified: true, verified: true, webauthn_id: WebAuthn.generate_user_id)

    visit sign_in_path
    wait_for_network_idle

    within('form[action="/sign_in"]') do
      fill_in 'contact-input', with: user.email
      fill_in 'password-input', with: 'password1234'
      click_button 'Sign In'
    end

    wait_for_network_idle

    expected_path = verify_method_two_factor_authentication_path(type: 'webauthn')
    assert_current_path expected_path

    assert_selector 'h1', text: 'Confirm your sign-in'
    assert_no_link 'Use an authenticator app'
    assert_no_button 'Text me a code'
    assert_no_selector 'h2', text: 'Other ways to sign in'
    assert_selector 'details[open] summary', text: 'Need help signing in?'
    assert_link 'Request a device or security key reset', href: lost_security_key_path
    assert_selector 'details a[href^="mailto:"]'
    assert_selector 'details a[href^="tel:"]', count: 2
    take_screenshot('webauthn-verification-without-backups', html: true, full: true)
  end

  test 'welcome page links to security key enrollment' do
    user = User.create!(
      email: 'webauthn_test@example.com',
      password: 'password1234',
      password_confirmation: 'password1234',
      first_name: 'WebAuthn',
      last_name: 'Tester',
      date_of_birth: 30.years.ago,
      phone: '555-555-5555',
      hearing_disability: true,
      type: 'Users::Constituent'
    )

    system_test_sign_in(user)
    visit welcome_path

    assert_selector 'a', text: 'Set Up Two-Factor Authentication'
    click_link 'Set Up Two-Factor Authentication'

    assert_current_path setup_two_factor_authentication_path

    # Match the WebAuthn setup URL to avoid other security links.
    find('a[href*="two_factor_authentication"][href*="credentials/webauthn"]', text: /Security Key|WebAuthn|Add Key/i).click
    assert_current_path new_credential_two_factor_authentication_path(type: 'webauthn')
  end

  test 'security key success page confirms setup for an enrolled user' do
    user = User.create!(
      email: "webauthn_setup_ui_#{SecureRandom.hex(4)}@example.com",
      password: 'password1234', password_confirmation: 'password1234',
      first_name: 'WebAuthn', last_name: 'SetupUI', type: 'Users::Constituent',
      date_of_birth: 30.years.ago, phone: '555-111-2222'
    )
    user.update!(webauthn_id: WebAuthn.generate_user_id)

    system_test_sign_in(user)
    visit new_credential_two_factor_authentication_path(type: 'webauthn')
    assert_text 'Add a device or security key'

    # The fixture establishes enrollment; SecurityKeyFeedbackTest submits a real attestation.
    create(:webauthn_credential, user: user, nickname: 'My UI Key')

    visit credential_success_two_factor_authentication_path(type: 'webauthn')

    assert_text 'Security key added', wait: 10
    take_screenshot('webauthn-setup-ui-success')

    user.reload
    assert user.webauthn_credentials.exists?(nickname: 'My UI Key')
    assert user.second_factor_enabled?

    visit welcome_path
    assert_current_path constituent_portal_dashboard_path
    assert_selector '.bg-warning-100', text: I18n.t('credential_setup.manage')
  end

  test 'WebAuthn verification page displays correctly with proper UI elements' do
    user = create(:constituent, email: "webauthn_ui_test_#{Time.now.to_i}_#{rand(10_000)}@example.com")
    user.update!(email_verified: true, verified: true, webauthn_id: WebAuthn.generate_user_id)

    credential = create(:webauthn_credential, user: user, nickname: 'Login Key')
    assert credential.persisted?
    user.totp_credentials.create!(secret: ROTP::Base32.random_base32, nickname: 'Authenticator')
    user.sms_credentials.create!(phone_number: '410-555-1234', verified_at: Time.current)

    system_test_sign_in(user, verify_path: verify_two_factor_authentication_path)
    find_link(href: verify_method_two_factor_authentication_path(type: 'webauthn')).click

    assert_current_path verify_method_two_factor_authentication_path(type: 'webauthn')
    assert_selector 'h1', text: 'Confirm your sign-in'
    assert_selector '#security-key-instructions strong', text: 'Verify sign-in'
    assert_selector 'dt', text: 'Phone, tablet, or computer'
    assert_selector 'dd', text: 'fingerprint, Face ID'
    assert_selector 'dt', text: 'Physical security key'
    assert_selector 'dd', text: 'enter its PIN'
    assert_selector 'h2', text: 'Other ways to sign in'
    assert_button 'Verify sign-in', exact: true, disabled: false
    assert_link 'Use an authenticator app', href: verify_method_two_factor_authentication_path(type: 'totp')
    within "form[action='#{select_sms_verification_two_factor_authentication_path}'][method='post']" do
      assert_button 'Text me a code'
    end
    assert_selector 'details:not([open]) summary', text: 'Need help signing in?'
    assert_no_link 'Request a device or security key reset'
    take_screenshot('webauthn-verification-page', html: true, full: true)

    page.current_window.resize_to(320, 800)
    find_link('Use an authenticator app').send_keys(%i[shift tab])
    assert_selector 'button[data-credential-authenticator-target="verificationButton"]:focus-visible'
    assert_operator page.evaluate_script('parseFloat(getComputedStyle(document.activeElement).outlineWidth)'), :>=, 2
    assert page.evaluate_script('document.documentElement.scrollWidth <= window.innerWidth')
    find_button('Verify sign-in', exact: true).send_keys(:tab)
    assert_selector 'a:focus-visible', text: 'Use an authenticator app'
    take_screenshot('webauthn-verification-keyboard-narrow', html: true, full: true)
    find_link('Use an authenticator app').send_keys(:tab)
    assert_selector 'button:focus-visible', text: 'Text me a code'
    find_button('Text me a code').send_keys(:tab)
    assert_selector 'summary:focus-visible', text: 'Need help signing in?'
    find('details summary').send_keys(:enter)
    assert_link 'Request a device or security key reset', href: lost_security_key_path
    click_link 'Request a device or security key reset'
    assert_current_path lost_security_key_path
  end

  test 'security key verification links to the recovery request form' do
    user = create(:user, :confirmed)
    user.update!(webauthn_id: WebAuthn.generate_user_id) if user.webauthn_id.blank?

    credential = create(:webauthn_credential, user: user, nickname: 'Recovery Key')
    assert credential.persisted?

    system_test_sign_in(user)

    assert_current_path verify_method_two_factor_authentication_path(type: 'webauthn')
    assert_selector 'h1', text: 'Confirm your sign-in'
    take_screenshot('webauthn-recovery-link-prompt')

    assert_button 'Verify sign-in', exact: true

    assert_text I18n.t('portal_self_service.account_recovery.title')

    click_link I18n.t('portal_self_service.account_recovery.title')
    assert_current_path lost_security_key_path
    assert_selector 'form[action="/request_security_key_reset"]'
    assert_selector '#account-recovery-contact'
    take_screenshot('webauthn-recovery-request-form')
  end
end
