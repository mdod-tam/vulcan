# frozen_string_literal: true

require 'application_system_test_case'
require 'support/system_test_evidence'

class ReauthenticationAccessibilityTest < ApplicationSystemTestCase
  include SystemTestEvidence

  test 'keyboard users can open and switch among the offered method cards after a failed confirmation' do
    user = create(:constituent, :active)
    system_test_sign_in(user)
    user.totp_credentials.create!(secret: ROTP::Base32.random, nickname: 'Authenticator')
    create(:webauthn_credential, user: user, nickname: 'Login key')
    user.sms_credentials.create!(phone_number: '410-555-0191', verified_at: Time.current)

    user.sms_credentials.create!(phone_number: '410-555-0192', verified_at: Time.current)
    page.current_window.resize_to(320, 850)
    visit new_reauthentication_path(return_to: edit_profile_path)
    wait_for_stimulus_controller('reauthentication')
    assert_selector 'h1', text: 'Confirm your identity'
    assert_no_selector 'select[name=factor_type]'
    assert_selector 'section button[data-verification-method]', count: 3
    assert_no_field 'Verification code'
    assert page.evaluate_script('document.documentElement.scrollWidth <= window.innerWidth')
    accessible_buttons = page.driver.browser.page.command('Accessibility.getFullAXTree').fetch('nodes').filter_map do |node|
      node.dig('name', 'value') if node.dig('role', 'value') == 'button'
    end
    assert_empty ['Enter an app code', 'Open device or key prompt', 'Choose a phone for a text'] - accessible_buttons

    find_field('Current password').send_keys(:tab)
    assert_selector 'button[data-verification-method=totp]:focus-visible'
    assert_operator page.evaluate_script('parseFloat(getComputedStyle(document.activeElement).outlineWidth)'), :>=, 2
    take_screenshot('reauthentication-method-cards-keyboard', html: true)

    find('button[data-verification-method=totp]').send_keys(:enter)
    assert_selector '#reauthentication-totp-code:focus'
    assert_no_button 'Send verification code'
    fill_in 'Current password', with: 'wrong-password'
    fill_in 'Verification code', with: '123456'
    click_button 'Confirm and continue'

    assert_selector '[role=alert]', text: 'We could not confirm your identity.'
    assert_field 'Verification code', with: ''
    assert_field 'Current password', with: ''
    assert_selector '#reauthentication-totp-fields:not([hidden])'
    assert_no_selector 'button[data-verification-method=totp]'
    assert_selector "input[name=return_to][value='#{edit_profile_path}']", visible: :hidden

    find('button[data-verification-method=sms]').send_keys(:enter)
    assert_selector 'select[name=credential_id]:focus'
    select '•••• 0192', from: 'Registered phone number'
    assert_selector '#credential_id option:checked', text: /0192/, visible: :all
    assert_selector '#reauthentication-totp-fields[hidden][disabled]', visible: :hidden
    assert_button 'Send verification code'
    assert_field 'Verification code'
    assert_equal [''], page.evaluate_script('new FormData(document.querySelector("form[data-controller=reauthentication]")).getAll("code")')
    take_evidence_screenshot('reauthentication-sms-after-retry', full: true, html: true)
  end

  test 'the sole device method opens directly and announces a refused attempt in Spanish' do
    user = create(:constituent, :active)
    system_test_sign_in(user)
    create(:webauthn_credential, user: user, nickname: 'Login key')

    visit new_reauthentication_path(locale: :es)
    wait_for_stimulus_controller('reauthentication')
    assert_selector 'html[lang=es]', visible: :all
    assert_selector 'section button[data-verification-method]', count: 1, text: I18n.t('reauthentication.webauthn_action', locale: :es)
    assert_text 'Dispositivo o llave de seguridad'
    assert_no_field 'Código de verificación'
    take_screenshot('reauthentication-sole-method-es', html: true)

    fill_in 'Contraseña actual', with: 'wrong-password'
    find('button[data-verification-method=webauthn]').send_keys(:enter)
    assert_selector '[role=status][aria-live=polite]:focus', text: 'No pudimos confirmar su identidad.'
    assert_button I18n.t('reauthentication.webauthn_action', locale: :es), disabled: false
  end
end
