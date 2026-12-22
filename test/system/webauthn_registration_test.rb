# frozen_string_literal: true

require 'application_system_test_case'

class WebauthnRegistrationTest < ApplicationSystemTestCase
  setup do
    @original_forgery_protection = ApplicationController.allow_forgery_protection
    @original_app_host = Capybara.app_host
    @original_origins = WebAuthn.configuration.allowed_origins
    @original_rp_id = WebAuthn.configuration.rp_id
    ApplicationController.allow_forgery_protection = true
    Capybara.app_host = "http://localhost:#{Capybara.current_session.server.port}"
    WebAuthn.configuration.allowed_origins = [Capybara.app_host]
    WebAuthn.configuration.rp_id = 'localhost'
  end

  teardown do
    ApplicationController.allow_forgery_protection = @original_forgery_protection
    Capybara.app_host = @original_app_host
    WebAuthn.configuration.allowed_origins = @original_origins
    WebAuthn.configuration.rp_id = @original_rp_id
  end

  test 'new account enrolls a real browser credential through Turbo navigation with CSRF protection' do
    sign_up_and_open_enrollment
    fill_in 'Name for this device or key', with: 'My Laptop'

    click_button 'Continue to device or key setup'

    assert_current_path credential_success_two_factor_authentication_path(type: 'webauthn')
    assert_text 'Security key added'
    assert_equal ['My Laptop'], @user.reload.webauthn_credentials.pluck(:nickname)
    take_screenshot('webauthn-registration-success', html: true)
  end

  test 'cancelled authenticator shows an alert and permits enrollment with an edited name' do
    sign_up_and_open_enrollment
    fill_in 'Name for this device or key', with: 'My Laptop'
    page.execute_script <<~JS
      window.originalCredentialCreate = navigator.credentials.create.bind(navigator.credentials);
      navigator.credentials.create = () => Promise.reject(new DOMException('Cancelled', 'NotAllowedError'));
    JS

    click_button 'Continue to device or key setup'

    assert_selector '[role="alert"]', text: 'The operation was cancelled or timed out.'
    assert_field 'Name for this device or key', with: 'My Laptop'
    assert_button 'Continue to device or key setup', disabled: false
    take_screenshot('webauthn-registration-cancelled', html: true)

    page.execute_script 'navigator.credentials.create = window.originalCredentialCreate;'
    fill_in 'Name for this device or key', with: 'Renamed Laptop'
    click_button 'Continue to device or key setup'

    assert_current_path credential_success_two_factor_authentication_path(type: 'webauthn')
    assert_equal ['Renamed Laptop'], @user.reload.webauthn_credentials.pluck(:nickname)
  end

  { before: :en, during: :es }.each do |stage, locale|
    test "identity confirmation expires #{stage} the device prompt and setup can restart" do
      user = create(:constituent, :active, locale: locale.to_s)
      system_test_sign_in(user)
      setup_path = new_credential_two_factor_authentication_path(type: 'webauthn')
      visit setup_path
      enable_virtual_authenticator
      fill_in 'webauthn_credential_nickname', with: 'Laptop'
      proceed = I18n.t('credential_setup.key_continue', locale: locale)

      if stage == :during
        pause_device_prompt
        click_button proceed
        assert_selector 'html[data-key-ready=true]', visible: :all
      end
      user.sessions.sole.update!(reauthenticated_at: 6.minutes.ago)
      stage == :during ? page.execute_script('window.releasePrompt()') : click_button(proceed)

      assert_selector 'form [role=alert]', text: I18n.t('credential_setup.key_feedback.reauthenticate', locale: locale)
      assert_no_button proceed
      assert_selector 'a[data-add-credential-target=reauthenticate]:focus'
      assert_empty user.webauthn_credentials.reload
      take_screenshot("mfa-key-expired-#{locale}", html: true, full: true)
      click_link I18n.t('reauthentication.title', locale: locale)
      assert_current_path new_reauthentication_path(return_to: setup_path)
      fill_in 'password', with: 'password1234'
      click_button I18n.t('reauthentication.submit', locale: locale)
      assert_current_path setup_path

      fill_in 'webauthn_credential_nickname', with: 'Laptop'
      click_button proceed
      assert_current_path credential_success_two_factor_authentication_path(type: 'webauthn')
      assert_equal ['Laptop'], user.webauthn_credentials.reload.pluck(:nickname)
    end
  end

  private

  def pause_device_prompt
    page.execute_script <<~JS
      const create = navigator.credentials.create.bind(navigator.credentials);
      navigator.credentials.create = options => new Promise(resolve => {
        window.releasePrompt = () => resolve(create(options));
        document.documentElement.dataset.keyReady = 'true';
      });
    JS
  end

  def sign_up_and_open_enrollment
    email = "credential-#{SecureRandom.hex(6)}@example.com"
    visit registration_completion_path(email: email)
    page.execute_script 'window.registrationPageMarker = true;'
    fill_in 'First Name', with: 'Credential'
    fill_in 'Last Name', with: 'Tester'
    fill_in 'Password', with: 'Password123!', exact: true
    fill_in 'Confirm Password', with: 'Password123!'
    fill_in 'Date of Birth', with: '01/02/1990'
    select 'English', from: 'Language Preference'
    click_button 'Create Account'
    assert_current_path welcome_path
    @user = User.find_by_email(email)
    assert @user
    click_link 'Set Up Two-Factor Authentication'
    click_on 'Set up a device or security key'
    assert_text 'Add a device or security key'
    assert page.evaluate_script('window.registrationPageMarker'), 'Enrollment should retain the Turbo JavaScript context'
    enable_virtual_authenticator
  end

  def enable_virtual_authenticator
    browser_page = page.driver.browser.page
    browser_page.command('WebAuthn.enable')
    options = {
      protocol: 'ctap2', transport: 'internal', hasResidentKey: true,
      hasUserVerification: true, isUserVerified: true, automaticPresenceSimulation: true
    }
    browser_page.command('WebAuthn.addVirtualAuthenticator', options: options)
  end
end
