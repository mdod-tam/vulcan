# frozen_string_literal: true

require 'application_system_test_case'

class SmsEnrollmentTest < ApplicationSystemTestCase
  setup do
    @original_forgery_protection = ApplicationController.allow_forgery_protection
    ApplicationController.allow_forgery_protection = true
    @user = create(:constituent, :active)
    system_test_sign_in(@user)
  end

  teardown do
    ApplicationController.allow_forgery_protection = @original_forgery_protection
  end

  test 'a phone number submitted after reauthentication reaches verification without a reload' do
    @user.sessions.sole.update!(reauthenticated_at: 6.minutes.ago)
    visit new_credential_two_factor_authentication_path(type: 'sms')
    assert_current_path new_reauthentication_path(return_to: new_credential_two_factor_authentication_path(type: 'sms'))
    fill_in 'Current password', with: 'password1234'
    click_button 'Confirm and continue'

    assert_current_path new_credential_two_factor_authentication_path(type: 'sms')
    fill_in 'Mobile phone number', with: '410-555-0112'
    click_button 'Text me a code'

    assert_current_path verify_pending_sms_credential_two_factor_authentication_path
    assert_text '410-555-0112'
    assert_empty @user.sms_credentials
    take_screenshot('sms-after-reauthentication', full: true)

    fill_in '6-digit code', with: '123456'
    click_button 'Verify and add number'
    assert_text 'Text message verification added'
    assert_equal '410-555-0112', @user.sms_credentials.verified.sole.phone_number
  end

  test 'a double click during delivery submits one request and a failed send allows retry and correction' do
    visit new_credential_two_factor_authentication_path(type: 'sms')
    fill_in 'Mobile phone number', with: '410-555-0113'

    TwilioVerifyService.stub(:send_verification, { success: false }) do
      with_pending_submission do
        find_button('Text me a code').double_click
        assert_button 'Sending…', disabled: true
        take_screenshot('sms-sending', full: true)
      end
      assert_retry_ready
      take_screenshot('sms-send-failed', full: true)

      old_alert = find('[role=alert]', text: I18n.t('credential_setup.sms_send_failed'))
      click_button 'Text me a code'
      assert_selector('[role=alert]', text: I18n.t('credential_setup.sms_send_failed')) { |alert| alert != old_alert }
      assert_retry_ready
      take_screenshot('sms-unchanged-retry', full: true)
    end

    fill_in 'Mobile phone number', with: '410-555-0114'
    click_button 'Text me a code'
    assert_current_path verify_pending_sms_credential_two_factor_authentication_path
    assert_text '410-555-0114'
    assert_no_text '410-555-0113'
    assert_no_text I18n.t('credential_setup.sms_send_failed')
    take_screenshot('sms-corrected-number', full: true)
  end

  test 'a Spanish speaker can correct a pending number without enrolling the first phone' do
    @user.update!(locale: 'es')
    page.current_window.resize_to(320, 850)
    visit setup_two_factor_authentication_path
    assert_selector 'html[lang=es]', visible: :all
    take_screenshot('mfa-setup-es', html: true, full: true)
    click_link I18n.t('credential_setup.add_sms', locale: :es)
    %w[410-555-0115 410-555-0116].each_with_index do |phone, index|
      click_link I18n.t('credential_setup.correct', locale: :es) if index.positive?
      fill_in 'phone_number', with: phone
      send_button = find_button(I18n.t('two_factor_verification.sms.send', locale: :es))
      assert send_button.evaluate_script('this.scrollWidth <= this.clientWidth && this.scrollHeight <= this.clientHeight')
      take_screenshot('mfa-sms-send-narrow-es', html: true, full: true) if index.zero?
      send_button.click
      assert_text phone
      assert_selector 'html[lang=es]', visible: :all
      assert_text I18n.t('two_factor_verification.sms.sent', locale: :es)
      assert page.evaluate_script('document.documentElement.scrollWidth <= window.innerWidth')
      assert_empty @user.sms_credentials.reload
    end
    take_screenshot('mfa-confirm-corrected-es', html: true, full: true)
    fill_in 'code', with: '123456'
    click_button I18n.t('credential_setup.verify_phone', locale: :es)
    assert_text I18n.t('credential_setup.added.text', locale: :es)
    assert_equal '410-555-0116', @user.sms_credentials.verified.sole.phone_number
    take_screenshot('mfa-backup-es', html: true, full: true)
    click_link I18n.t('credential_setup.add_totp', locale: :es)
    assert_current_path new_reauthentication_path(return_to: new_credential_two_factor_authentication_path(type: 'totp'))
  end

  test 'removing a stale phone returns to the saved method and requires a new confirmation' do
    phone = @user.sms_credentials.create!(phone_number: '410-555-0178', verified_at: Time.current)
    @user.sessions.sole.update!(reauthenticated_at: 6.minutes.ago)
    visit edit_profile_path
    within("#sms_credential_#{phone.id}") { accept_confirm { click_button 'Remove' } }
    assert_selector '#reauthentication-title'
    assert_no_selector 'button[data-verification-method=sms]'
    assert_selector '#credential_id option:checked', text: /0178/, visible: :all
    take_screenshot('single-sms-reauthentication', html: true, full: true)
    fill_in 'Current password', with: 'password1234'
    click_button 'Send verification code'
    assert_text I18n.t('reauthentication.sms_sent')
    fill_in 'Verification code', with: '123456'
    click_button 'Confirm and continue'
    assert_selector "#sms_credential_#{phone.id} p:focus", text: I18n.t('credential_setup.still_saved')
    assert page.evaluate_script('document.activeElement.getBoundingClientRect().top >= 0')
    assert page.evaluate_script('document.activeElement.getBoundingClientRect().bottom <= innerHeight')
    take_screenshot('mfa-confirm-removal', html: true, full: true)
    dismiss_confirm { click_button 'Remove' }
    assert @user.sms_credentials.exists?(phone.id)
    accept_confirm { click_button 'Remove' }
    assert_text I18n.t('credential_setup.disabled')
    assert_empty @user.sms_credentials.reload
    take_screenshot('mfa-off', html: true, full: true)
  end

  test 'Back uses the remaining wait for a pending phone without sending another code' do
    visit new_credential_two_factor_authentication_path(type: 'sms')
    fill_in 'Mobile phone number', with: '410-555-0181'
    click_button 'Text me a code'
    assert_selector '#sms-wait'
    attempt = SmsVerificationAttempt.find_by!(purpose: 'setup', finished_at: nil)
    original_sid = attempt.verification_sid

    click_link I18n.t('credential_setup.correct')
    assert_field 'Mobile phone number'
    travel 10.seconds
    page.go_back
    assert_selector '#sms-wait'
    assert_includes 1..21, find_by_id('sms_resend')['data-registration-resend-seconds-value'].to_i
    assert_no_button I18n.t('two_factor_verification.sms.resend'), visible: :visible
    click_link I18n.t('credential_setup.correct')
    assert_field 'Mobile phone number'
    travel 21.seconds
    page.go_back
    assert_button I18n.t('two_factor_verification.sms.resend')
    assert_no_selector '#sms-wait'
    assert_equal original_sid, attempt.reload.verification_sid
    take_screenshot('mfa-sms-setup-back', html: true, full: true)
  end

  test 'colliding phone labels identify the same saved number through confirmation and removal' do
    first = @user.sms_credentials.create!(phone_number: '410-555-0194', verified_at: Time.current)
    second = @user.sms_credentials.create!(phone_number: '410-545-0194', verified_at: Time.current)
    @user.sessions.sole.update!(reauthenticated_at: 6.minutes.ago)
    visit edit_profile_path
    labels = { first => '410-•5•-0194', second => '410-•4•-0194' }
    labels.each do |phone, label|
      within("#sms_credential_#{phone.id}") do
        assert_text label
        assert_equal I18n.t('credential_setup.remove_name', method: I18n.t('reauthentication.sms'), name: label), find_button('Remove')['aria-label']
        dismiss_confirm(I18n.t('credential_setup.confirm_remove', name: label)) { click_button 'Remove' }
      end
    end
    take_screenshot('mfa-colliding-phones', html: true, full: true)
    within("#sms_credential_#{second.id}") { accept_confirm { click_button 'Remove' } }
    assert_select 'Registered phone number', options: labels.values
    select labels[second], from: 'Registered phone number'
    fill_in 'Current password', with: 'password1234'
    click_button 'Send verification code'
    assert_text I18n.t('reauthentication.sms_sent')
    fill_in 'Verification code', with: '123456'
    click_button 'Confirm and continue'
    assert_selector "#sms_credential_#{second.id} p:focus"
    within("#sms_credential_#{second.id}") do
      accept_confirm(I18n.t('credential_setup.confirm_remove', name: labels[second])) { click_button 'Remove' }
    end
    assert_no_selector "#sms_credential_#{second.id}"
    assert_selector "#sms_credential_#{first.id}", text: '•••• 0194'
    assert_equal first.id, @user.sms_credentials.reload.sole.id
  end

  private

  def assert_retry_ready
    assert_selector '[role=alert]', text: I18n.t('credential_setup.sms_send_failed')
    assert_field 'Mobile phone number', with: '410-555-0113'
    assert_button 'Text me a code', disabled: false
    assert_empty @user.sms_credentials
  end

  def with_pending_submission
    requests = Concurrent::AtomicFixnum.new
    release = Concurrent::Event.new
    callback = lambda do |*, payload|
      next unless payload[:controller] == 'TwoFactorCredentialsController' && payload[:action] == 'create_credential'

      requests.increment
      release.wait(10)
    end
    ActiveSupport::Notifications.subscribed(callback, 'start_processing.action_controller') do
      begin
        yield
      ensure
        release.set
      end
      assert_selector '[role=alert]', text: I18n.t('credential_setup.sms_send_failed')
      assert_equal 1, requests.value
    end
  end
end
