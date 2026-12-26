# frozen_string_literal: true

require 'application_system_test_case'

class RegistrationsTest < ApplicationSystemTestCase
  include ActiveJob::TestHelper

  setup do
    load_seeded_email_templates('registration_email_verification', 'application_notifications_registration_confirmation')
    ActionMailer::Base.deliveries.clear
  end

  test 'email first registration corrects a rejected password before creating the account' do
    email = "browser-registration-#{SecureRandom.hex(6)}@example.test"
    visit sign_up_path
    assert_no_selector 'input[type=password]'
    assert_no_selector 'input[name="user[phone]"]'
    fill_in 'Email Address', with: 'invalid-address'
    assert_not find('input[name="user[email]"]').evaluate_script('this.checkValidity()')
    fill_in 'Email Address', with: email
    perform_enqueued_jobs { click_button I18n.t('registration_verification.send_link') }
    assert_text I18n.t('registration_verification.check_email')
    assert_selector 'h1', text: I18n.t('registration_verification.check_email_title')
    assert_text email
    assert_button I18n.t('registration_verification.resend'), disabled: true
    assert_text 'The link will expire in 60 minutes.'
    assert_link I18n.t('registration_verification.change_email')
    assert_nil User.find_by_email(email)
    take_screenshot('registration-email-sent', html: true)

    mail = ActionMailer::Base.deliveries.find { |item| item.to == [email] }
    assert mail, 'The request sends its proof through the mail delivery boundary'
    link = Nokogiri::HTML5(mail.html_part.decoded).at_css('a')
    assert_equal 'Verify your email address', link.text
    assert_includes decoded_text_part(mail), link['href']
    uri = URI.parse(link['href'])
    visit uri.request_uri
    assert_text I18n.t('registration_verification.complete_title')
    fill_in 'First Name', with: 'Browser'
    fill_in 'Middle Initial', with: 'B'
    fill_in 'Last Name', with: 'Registrant'
    fill_in 'Date of Birth', with: '02/30/1990'
    select 'English', from: 'Language Preference'
    fill_in 'Password', with: 'password1234', exact: true
    fill_in 'Confirm Password', with: 'password5678'
    choose 'pref_letter'
    fill_in 'user_physical_address_1', with: '12 Original Street'
    fill_in 'user_physical_address_2', with: 'Unit 2'
    fill_in 'user_city', with: 'Baltimore'
    select 'Maryland', from: 'user_state'
    fill_in 'user_zip_code', with: '21201'
    check 'newsletter_signup'
    click_button 'Create Account'
    assert_selector '#user_password_confirmation-error'
    assert_field 'First Name', with: 'Browser'
    assert_field 'Middle Initial', with: 'B'
    assert_field 'Last Name', with: 'Registrant'
    assert_field 'Date of Birth', with: '02/30/1990'
    assert_selector '#user_locale option:checked', text: 'English'
    assert_checked_field 'pref_letter'
    assert_checked_field 'newsletter_signup'
    assert_field 'user_physical_address_1', with: '12 Original Street', disabled: false
    assert_field 'user_physical_address_2', with: 'Unit 2', disabled: false
    assert_field 'user_city', with: 'Baltimore', disabled: false
    assert_selector '#user_state option:checked', text: 'Maryland'
    assert_field 'user_zip_code', with: '21201', disabled: false
    assert_nil User.find_by_email(email)
    take_screenshot('registration-completion-validation', html: true)

    fill_in 'First Name', with: 'Corrected'
    fill_in 'Middle Initial', with: 'C'
    fill_in 'Last Name', with: 'Applicant'
    fill_in 'Date of Birth', with: '02/16/1991'
    select 'Spanish', from: 'Language Preference'
    assert_selector '#user_locale option:checked', text: 'Spanish'
    fill_in 'Password', with: 'password1234', exact: true
    fill_in 'Confirm Password', with: 'password1234'
    choose 'pref_email'
    assert_selector '#address_fields[aria-hidden=true]', visible: :all
    assert_selector '#user_physical_address_1[disabled]', visible: :all
    choose 'pref_letter'
    assert_field 'user_physical_address_1', with: '12 Original Street', disabled: false
    assert_selector '#user_physical_address_1[required][aria-required=true]'
    fill_in 'user_physical_address_1', with: '24 Corrected Street'
    fill_in 'user_physical_address_2', with: 'Unit 4'
    fill_in 'user_city', with: 'Arlington'
    select 'Virginia', from: 'user_state'
    fill_in 'user_zip_code', with: '22201'
    choose 'pref_email'
    assert_selector '#user_physical_address_1[disabled]', visible: :all
    choose 'pref_letter'
    assert_field 'user_physical_address_1', with: '24 Corrected Street', disabled: false
    assert_field 'user_physical_address_2', with: 'Unit 4', disabled: false
    assert_field 'user_city', with: 'Arlington', disabled: false
    assert_selector '#user_state option:checked', text: 'Virginia'
    assert_field 'user_zip_code', with: '22201', disabled: false
    uncheck 'newsletter_signup'
    take_screenshot('registration-corrected-letter-address', html: true, full: true)
    click_button 'Create Account'
    assert_current_path welcome_path
    user = User.find_by_email(email)
    assert user&.authenticate('password1234')
    assert_nil user.phone
    assert_equal 'Corrected', user.first_name
    assert_equal 'C', user.middle_initial
    assert_equal 'Applicant', user.last_name
    assert_equal Date.new(1991, 2, 16), user.date_of_birth
    assert_equal 'es', user.locale
    assert_equal 'letter', user.communication_preference
    assert_equal '24 Corrected Street', user.physical_address_1
    assert_equal 'Unit 4', user.physical_address_2
    assert_equal 'Arlington', user.city
    assert_equal 'VA', user.state
    assert_equal '22201', user.zip_code
    assert_not user.newsletter_signup
    assert RegistrationVerification.order(:id).last.consumed_at
    take_screenshot('registration-completed', html: true)
  end

  test 'expired email link returns to a usable initiation form in Spanish' do
    verification = RegistrationVerification.create!(email: 'expired-browser@example.test', locale: 'es', expires_at: 1.minute.ago)
    visit edit_registration_verification_path(token: verification.proof_token, locale: 'es')
    assert_text I18n.t('registration_verification.invalid_link', locale: :es)
    assert_selector 'input[name="user[email]"]'
    assert_no_selector 'input[type=password]'
    take_screenshot('registration-expired-es', html: true)
  end

  test 'Spanish waiting page can resend and correct its address on a narrow screen' do
    freeze_time
    page.current_window.resize_to(390, 844)
    visit sign_up_path(locale: :es)
    fill_in 'user_email', with: 'typo-browser@example.test'
    click_button I18n.t('registration_verification.send_link', locale: :es)
    assert_selector 'h1', text: I18n.t('registration_verification.check_email_title', locale: :es)
    assert_text 'typo-browser@example.test'
    assert_button I18n.t('registration_verification.resend', locale: :es), disabled: true
    assert_selector '#registration-resend-wait', text: '1:00'
    take_screenshot('registration-waiting-es-narrow', html: true, full: true)

    travel 59.seconds
    page.refresh
    assert_selector '#registration-resend-wait', text: '0:01'
    assert_button I18n.t('registration_verification.resend', locale: :es), disabled: false
    assert_selector '[role=status]', text: I18n.t('registration_verification.resend_ready', locale: :es)
    take_screenshot('registration-resend-ready-es-narrow', html: true, full: true)

    travel 1.second
    click_button I18n.t('registration_verification.resend', locale: :es)
    assert_text I18n.t('registration_verification.check_email', locale: :es)
    assert_button I18n.t('registration_verification.resend', locale: :es), disabled: true
    click_link I18n.t('registration_verification.change_email', locale: :es)
    assert_field 'user_email', with: 'typo-browser@example.test'
    fill_in 'user_email', with: 'corrected-browser@example.test'
    click_button I18n.t('registration_verification.send_link', locale: :es)
    assert_text 'corrected-browser@example.test'
    assert_no_text 'typo-browser@example.test'
    take_screenshot('registration-corrected-es-narrow', html: true, full: true)
  end
end
