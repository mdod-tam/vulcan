# frozen_string_literal: true

require 'application_system_test_case'

class PaperIntakeLifecycleTest < ApplicationSystemTestCase
  include PaperApplicationsTestHelper

  setup do
    @admin = create(:admin)
    system_test_sign_in(@admin, bypass_mfa_enrollment: true)
    setup_fpl_policies
  end

  test 'staff open adult intake, enter documents and confirmations, and submit an approved application' do
    start_new_adult_paper_application
    applicant_email = "paper-lifecycle-#{SecureRandom.hex(5)}@example.com"
    ['Income Proof', 'Residency Proof', 'ID Proof', 'Disability Certification'].each do |proof|
      assert_selector 'fieldset', text: /#{Regexp.escape(proof)} Action.*Upload for later review/m
    end
    fill_in_applicant_information(email: applicant_email)
    fill_in_application_details(household_size: 1, annual_income: 15_000)
    fill_in_disability_information
    fill_in_certifying_professional_information
    assert_button 'Submit Paper Application', disabled: true

    attach_and_accept_proofs
    complete_paper_application_attestations
    assert_button 'Submit Paper Application', disabled: false

    assert_difference ['Application.count', 'Users::Constituent.count'], 1 do
      click_button 'Submit Paper Application'
      assert_selector 'h1', text: /Application #\d+ Details/
    end
    assert_text 'Paper application successfully submitted.'
    application = Application.order(:id).last
    assert_equal applicant_email, application.user.email
    assert_equal 'John', application.user.first_name
    assert_equal 'approved', application.status
    %i[income_proof residency_proof id_proof disability_certification].each do |proof|
      assert_equal 'approved', application.public_send("#{proof}_status"), proof.to_s
      assert application.public_send(proof).attached?, "#{proof} must be stored"
    end
    assert_empty page.evaluate_script('window.__systemTestErrors')
    take_screenshot('paper-intake-approved', full: true, html: true)
  end

  test 'a rejection starts with the stored letter preference and changing delivery requires confirmation again' do
    applicant = create(:constituent, first_name: 'Example', last_name: 'PreferenceCheck', communication_preference: :letter)
    visit new_admin_paper_application_path
    wait_for_turbo
    select_existing_adult_through_the_ui(applicant)
    verify_existing_adult_contact
    fill_in_application_details(household_size: 1, annual_income: 100_000)
    find_field('application[annual_income]').send_keys(:tab)
    click_button 'Reject (Income Over Threshold)'
    within 'dialog#rejection-modal[open]' do
      assert_selector '#rejection-preference-value', text: 'Printed Letter'
      assert_checked_field 'communication_preference_letter'
      assert_unchecked_field 'rejection_recipient_confirmed'
      take_screenshot('paper-rejection-letter-preference', full: true, html: true)
      check 'rejection_recipient_confirmed'
      choose 'communication_preference_email'
      assert_unchecked_field 'rejection_recipient_confirmed'
      assert_checked_field 'communication_preference_email'
    end
  end

  test 'staff can correct a refused rejection inside the dialog and send once' do
    start_new_adult_paper_application
    email = "paper-retry-#{SecureRandom.hex(5)}@example.com"
    fill_in_applicant_information(email: email)
    fill_in_application_details(household_size: 1, annual_income: 100_000)
    find_field('application[annual_income]').send_keys(:tab)
    click_button 'Reject (Income Over Threshold)'

    rejections = Event.where(action: 'income_threshold_rejection_no_application')
    within 'dialog#rejection-modal[open]' do
      assert_no_difference -> { rejections.count } do
        click_button 'Send Notification'
        assert_selector '#communication_preference_email:invalid:focus'
        choose 'communication_preference_letter'
        click_button 'Send Notification'
        assert_selector '#rejection_recipient_confirmed:invalid:focus'
        fill_in 'additional_notes', with: 'Income exceeds the threshold.'
        check 'rejection_recipient_confirmed'
        click_button 'Send Notification'
        assert_selector '#paper-rejection-errors [role="alert"]', text: 'Cannot queue a mailed letter without an existing constituent account.'
      end
      assert_field 'Recipient email', with: email
      assert_field 'additional_notes', with: 'Income exceeds the threshold.'
      assert_checked_field 'communication_preference_letter'
      assert_button 'Send Notification', disabled: false
      take_screenshot('paper-rejection-refused', full: true, html: true)
      choose 'communication_preference_email'
      assert_no_selector '[role="alert"]'
      assert_unchecked_field 'rejection_recipient_confirmed'
      check 'rejection_recipient_confirmed'
    end

    assert_difference -> { rejections.count }, 1 do
      click_button 'Send Notification'
      assert_current_path admin_applications_path
    end
    assert_success_message('Rejection notification has been sent')
    assert_empty page.evaluate_script('window.__systemTestErrors')
  end

  test 'staff correct an income warning, cancel rejection, and then send the rejection without creating an application' do
    start_new_adult_paper_application
    applicant_email = "paper-lifecycle-#{SecureRandom.hex(5)}@example.com"
    fill_in_applicant_information(email: applicant_email)
    fill_in_application_details(household_size: 1, annual_income: 100_000)
    fill_in_disability_information
    fill_in_certifying_professional_information
    find_field('application[annual_income]').send_keys(:tab)
    assert_selector '[data-income-validation-target="warningContainer"]', text: 'Income Exceeds Threshold'
    assert_button 'Submit Paper Application', disabled: true
    assert_button 'Reject (Income Over Threshold)', disabled: false

    fill_in 'application[annual_income]', with: 15_000
    find_field('application[annual_income]').send_keys(:tab)
    assert_selector '[data-income-validation-target="warningContainer"][hidden]', visible: :all
    assert_button 'Submit Paper Application', disabled: true

    fill_in 'application[annual_income]', with: 100_000
    find_field('application[annual_income]').send_keys(:tab)
    click_button 'Reject (Income Over Threshold)'
    assert_selector 'dialog#rejection-modal[open]'
    within 'dialog#rejection-modal' do
      assert_field 'Recipient email', with: applicant_email
      check 'rejection_recipient_confirmed'
      click_button 'Cancel'
    end
    assert_no_selector 'dialog#rejection-modal[open]'
    assert_field 'constituent[email]', with: applicant_email

    assert_no_difference 'Application.count' do
      click_button 'Reject (Income Over Threshold)'
      within 'dialog#rejection-modal' do
        assert_field 'Recipient email', with: applicant_email
        assert_unchecked_field 'rejection_recipient_confirmed'
        assert_unchecked_field 'communication_preference_email'
        assert_unchecked_field 'communication_preference_letter'
        choose 'communication_preference_email'
        fill_in 'additional_notes', with: 'Income exceeds the current program threshold.'
        check 'rejection_recipient_confirmed'
        take_screenshot('paper-rejection-confirmed', full: true, html: true)
        click_button 'Send Notification'
      end
      assert_current_path admin_applications_path
    end
    assert_success_message('Rejection notification has been sent')
    assert_empty page.evaluate_script('window.__systemTestErrors')
    take_screenshot('paper-intake-rejected', full: true, html: true)
  end
end
