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
    fill_in 'Phone Number', with: '410-555-0112'
    click_button 'Continue'

    assert_current_path verify_pending_sms_credential_two_factor_authentication_path
    assert_text '410-555-0112'
    assert_empty @user.sms_credentials
    take_screenshot('sms-after-reauthentication', full: true)

    fill_in 'Verification Code', with: '123456'
    click_button 'Verify'
    assert_text 'Text message verification added'
    assert_equal '410-555-0112', @user.sms_credentials.verified.sole.phone_number
  end

  test 'a double click during delivery submits one request and a failed send allows retry and correction' do
    visit new_credential_two_factor_authentication_path(type: 'sms')
    fill_in 'Phone Number', with: '410-555-0113'

    TwilioVerifyService.stub(:send_verification, { success: false }) do
      with_pending_submission do
        find_button('Continue').double_click
        assert_button 'Sending…', disabled: true
        take_screenshot('sms-sending', full: true)
      end
      assert_retry_ready
      take_screenshot('sms-send-failed', full: true)

      old_alert = find('[role=alert]', text: I18n.t('credential_setup.sms_send_failed'))
      click_button 'Continue'
      assert_selector('[role=alert]', text: I18n.t('credential_setup.sms_send_failed')) { |alert| alert != old_alert }
      assert_retry_ready
      take_screenshot('sms-unchanged-retry', full: true)
    end

    fill_in 'Phone Number', with: '410-555-0114'
    click_button 'Continue'
    assert_current_path verify_pending_sms_credential_two_factor_authentication_path
    assert_text '410-555-0114'
    assert_no_text '410-555-0113'
    assert_no_text I18n.t('credential_setup.sms_send_failed')
    take_screenshot('sms-corrected-number', full: true)
  end

  private

  def assert_retry_ready
    assert_selector '[role=alert]', text: I18n.t('credential_setup.sms_send_failed')
    assert_field 'Phone Number', with: '410-555-0113'
    assert_button 'Continue', disabled: false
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
