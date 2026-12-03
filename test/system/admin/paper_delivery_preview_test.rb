# frozen_string_literal: true

require 'application_system_test_case'
require Rails.root.join('test/support/system_test_evidence')

module Admin
  class PaperDeliveryPreviewTest < ApplicationSystemTestCase
    include SystemTestEvidence

    setup do
      setup_fpl_policies
      system_test_sign_in(create(:admin), bypass_mfa_enrollment: true)
      visit new_admin_paper_application_path
    end

    test 'self intake previews the current email or postal address' do
      choose 'An Adult (applying for themselves)'
      click_button 'Create New Applicant'
      fill_in 'constituent_email', with: 'applicant@example.test'
      assert_selector '[data-contact-feedback-target="deliveryFeedback"]', text: 'Email to the applicant applicant@example.test'
      take_evidence_screenshot('paper-delivery-email', full: true, html: true)

      check 'no_email_address_checkbox'
      fill_in 'constituent_physical_address_1', with: '12 Example Road'
      fill_in 'constituent_city', with: 'Baltimore'
      fill_in 'constituent_zip_code', with: '21201'
      assert_selector '[data-contact-feedback-target="deliveryFeedback"]', text: /Postal mail to the applicant:\s+12 Example Road/
      take_evidence_screenshot('paper-delivery-postal', full: true, html: true)
    end

    test 'dependent intake previews the selected guardian and follows a switch to own email' do
      guardian = create(:constituent, first_name: 'Example', last_name: 'Guardian', email: 'guardian@example.test')
      choose 'applicant_is_minor'
      fill_in 'guardian_search_q', with: guardian.full_name
      within('#guardian_search_results') { find('li', text: guardian.full_name).click }

      assert_selector '#dependent_document_delivery_feedback', text: /Email to Example Guardian.*guardian@example.test/
      take_evidence_screenshot('paper-delivery-guardian', full: true, html: true)

      uncheck 'use_guardian_email_checkbox'
      fill_in "Dependent's Email Address", with: 'dependent@example.test'
      choose 'dependent_constituent_communication_preference_email'
      assert_selector '#dependent_document_delivery_feedback', text: /Email to the dependent.*dependent@example.test/
    end
  end
end
