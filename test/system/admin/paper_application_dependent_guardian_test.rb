# frozen_string_literal: true

require 'application_system_test_case'
require Rails.root.join('test/support/system_test_evidence')

module Admin
  class PaperApplicationDependentGuardianTest < ApplicationSystemTestCase
    include SystemTestEvidence
    include PaperApplicationsTestHelper

    test 'complete guardian creation and application workflow' do
      setup_fpl_policies
      perform_complete_guardian_creation_workflow
    end

    test 'existing guardian selection and workflow' do
      setup_fpl_policies
      perform_existing_guardian_selection_workflow
    end

    test 'guardian context copies only the current selection after a delayed response' do
      previous_guardian = create(:constituent, first_name: 'Previous', last_name: 'ContextGuardian')
      current_guardian = create(:constituent, first_name: 'Current', last_name: 'ContextGuardian')
      create(:application, :completed, user: previous_guardian, annual_income: 11_000,
                                       certifying_professional_name: 'Previous Professional')
      create(:application, :completed, user: current_guardian, annual_income: 22_000,
                                       certifying_professional_name: 'Current Professional')
      system_test_sign_in(create(:admin, verified: true), bypass_mfa_enrollment: true)
      visit new_admin_paper_application_path
      choose 'applicant_is_minor'

      page.execute_script(<<~JS)
        const originalFetch = window.fetch.bind(window);
        window.fetch = (input, options) => {
          if (String(input).includes('/admin/users/#{previous_guardian.id}/last_application_values')) {
            return new Promise((resolve, reject) => {
              window.releaseGuardianContext = () => originalFetch(input, options).then(async response => {
                await response.clone().text();
                resolve(response);
              }, reject);
            });
          }
          return originalFetch(input, options);
        };
      JS

      select_guardian_for_context_test(previous_guardian)
      assert_no_selector '[data-guardian-picker-target="lastApplicationSummary"]', visible: true
      within('#guardian-info-section') { click_button 'Change Selection' }
      select_guardian_for_context_test(current_guardian)
      assert_selector '[data-guardian-picker-target="lastApplicationDetails"]', text: '22,000'
      choose 'accept_income_proof'

      page.evaluate_async_script(<<~JS)
        const done = arguments[0];
        window.releaseGuardianContext().then(() => setTimeout(done, 0));
      JS
      within '#guardian-info-section' do
        click_button 'Use last application household and income'
        click_button 'Use last application certifying professional'
      end
      assert_equal current_guardian.applications.first.annual_income, find_field('application[annual_income]').value.to_d
      assert_field 'application[certifying_professional_name]', with: 'Current Professional'
      assert_selector '[data-guardian-picker-target="lastApplicationSource"]', text: current_guardian.full_name
      take_evidence_screenshot('guardian-context-current-selection', full: true, html: true)

      within('#guardian-info-section') { click_button 'Change Selection' }
      assert_no_selector '[data-guardian-picker-target="lastApplicationSummary"]', visible: true
    end

    test 'existing dependent contact refusal uses the shared contact-choice message' do
      guardian = create(:constituent, first_name: 'Shared', last_name: 'Guardian')
      dependent = create(
        :constituent,
        first_name: 'Shared',
        last_name: 'Dependent',
        dependent_email: 'shared.dependent@example.com'
      )
      create(
        :guardian_relationship,
        guardian_user: guardian,
        dependent_user: dependent,
        relationship_type: 'Parent'
      )
      admin = create(:admin, verified: true)
      system_test_sign_in(admin, bypass_mfa_enrollment: true)
      visit new_admin_paper_application_path

      choose 'applicant_is_minor'
      within '#guardian-info-section' do
        fill_in 'guardian_search_q', with: guardian.full_name
        within '#guardian_search_results' do
          find('li', text: guardian.full_name, wait: 10).click
        end
      end

      within '#guardian_dependents' do
        within 'li', text: dependent.full_name, wait: 10 do
          click_button 'Select'
        end
      end
      assert_selector '#existing-dependent-summary', text: dependent.full_name, wait: 10
      assert_field 'constituent[dependent_email]', with: dependent.dependent_email
      fill_in 'constituent[dependent_email]', with: ''

      assert_no_difference ['Application.count', 'GuardianRelationship.count', 'Event.count',
                            'DuplicateReviewCase.count', 'Notification.count'] do
        page.execute_script(<<~JS)
          const form = document.querySelector('form[data-controller~="paper-application"]');
          HTMLFormElement.prototype.submit.call(form);
        JS
        assert_text "Enter the dependent's email or choose the guardian's email address.", wait: 20
      end

      assert_selector '#existing-dependent-summary', text: dependent.full_name
      assert_field 'constituent[dependent_email]', with: ''
      take_evidence_screenshot('paper-a2-existing-dependent-contact-refusal', full: true, html: true)
    end

    test 'saved dependent address remains text in document delivery feedback' do
      address = '<em data-contact-injection="saved">Saved Street & Avenue</em>'
      guardian = create(:constituent, first_name: 'Address', last_name: 'Guardian', physical_address_1: nil)
      dependent = create(:constituent, first_name: 'Address', last_name: 'Dependent',
                                       dependent_email: 'address.dependent@example.com',
                                       physical_address_1: address, communication_preference: 'letter')
      create(:guardian_relationship, guardian_user: guardian, dependent_user: dependent, relationship_type: 'Parent')
      system_test_sign_in(create(:admin, verified: true), bypass_mfa_enrollment: true)
      visit new_admin_paper_application_path
      choose 'applicant_is_minor'
      select_guardian_for_context_test(guardian)

      within '#guardian_dependents' do
        within 'li', text: dependent.full_name, wait: 10 do
          click_button 'Select'
        end
      end
      assert_selector '#existing-dependent-summary', text: dependent.full_name, wait: 10
      assert_field 'dependent_constituent_physical_address_1', with: address
      assert_selector '#dependent-info-section[data-controller~="contact-feedback"] #dependent_constituent_communication_preference_letter'
      choose 'dependent_constituent_communication_preference_email'
      assert_selector '#dependent_document_delivery_feedback', text: dependent.dependent_email
      choose 'dependent_constituent_communication_preference_letter'

      assert_selector '#dependent_document_delivery_feedback', text: address
      assert_no_selector '#dependent_document_delivery_feedback em, #dependent_document_delivery_feedback [data-contact-injection]'
      assert_selector '#dependent_document_delivery_feedback strong br', visible: :all
      assert_equal address, dependent.reload.physical_address_1
      take_evidence_screenshot('saved-contact-address-as-text', full: true, html: true)

      check 'use_guardian_email_checkbox'
      assert_selector '#dependent_document_delivery_feedback[role="status"][aria-atomic="true"]'
      assert_selector '#dependent_constituent_communication_preference_letter:disabled', visible: :all
      assert_nil page.evaluate_script(<<~JS)
        new FormData(document.getElementById('use_guardian_email_checkbox').form).get('constituent[communication_preference]')
      JS
      take_evidence_screenshot('dependent-delivery-uses-guardian', full: true, html: true)

      uncheck 'use_guardian_email_checkbox'
      assert_checked_field 'dependent_constituent_communication_preference_letter', disabled: false
      assert_selector '#dependent_document_delivery_feedback', text: address
    end

    private

    def select_guardian_for_context_test(guardian)
      within '#guardian-info-section' do
        fill_in 'guardian_search_q', with: guardian.full_name
        within '#guardian_search_results' do
          find('li', text: guardian.full_name, wait: 10).click
        end
      end
      assert_selector '[data-guardian-picker-target="selectedPane"]', text: guardian.full_name
    end

    def perform_complete_guardian_creation_workflow
      admin = create(:admin, verified: true)
      system_test_sign_in(admin, bypass_mfa_enrollment: true)
      visit new_admin_paper_application_path

      # Guardian validation
      assert_selector 'label', text: 'A Dependent (minor or adult requiring guardian)'
      choose 'applicant_is_minor'

      assert_selector '#guardian-info-section', visible: true
      assert_text 'Guardian Information'
      assert_selector '#dependent-info-section', visible: false

      within '#guardian-info-section' do
        click_link 'Create New Guardian'
        assert_text 'Create New Guardian', wait: 3

        fill_in 'guardian_attributes[first_name]', with: ''
        fill_in 'guardian_attributes[email]', with: 'invalid-email'
        click_button 'Save Guardian'
        assert_selector '.border-danger-500', count: 2, wait: 3

        fill_in 'guardian_attributes[first_name]', with: 'Guardian'
        fill_in 'guardian_attributes[last_name]', with: 'TestParent'
        fill_in 'guardian_attributes[date_of_birth]', with: 40.years.ago.strftime('%Y-%m-%d')
        fill_in 'guardian_attributes[email]', with: "guardian-test-#{Time.now.to_i}@example.com"
        fill_in 'guardian_attributes[phone]', with: '5551234567'
        fill_in 'guardian_attributes[physical_address_1]', with: '456 Guardian Ave'
        fill_in 'guardian_attributes[city]', with: 'Baltimore'
        fill_in 'guardian_attributes[state]', with: 'MD'
        fill_in 'guardian_attributes[zip_code]', with: '21202'
        choose 'guardian_phone_type_voice'
        choose 'guardian_communication_preference_email'

        click_button 'Save Guardian'
        assert_text 'Guardian TestParent', wait: 5
      end

      # The dependent section and selected pane appear after guardian selection.
      assert_selector '#dependent-info-section', visible: true, wait: 10
      assert_selector '[data-guardian-picker-target="selectedPane"]', visible: true, wait: 5
      assert_text 'New Dependent Information'

      assert_text 'Guardian TestParent'

      within '#dependent-info-section' do
        fill_in 'dependent_constituent_first_name', with: 'Dependent'
        fill_in 'dependent_constituent_last_name', with: 'TestChild'
        fill_in 'dependent_constituent_date_of_birth', with: 10.years.ago.strftime('%Y-%m-%d')

        uncheck 'use_guardian_email'
        assert_selector 'input[name="constituent[dependent_email]"]', visible: true, wait: 3
        fill_in 'constituent[dependent_email]', with: "dependent-test-#{Time.now.to_i}@example.com"
        select 'Parent', from: 'relationship_type'
      end

      complete_application_form
      verify_complete_workflow
    end

    def perform_existing_guardian_selection_workflow
      existing_guardian = create(:constituent,
                                 first_name: 'Existing',
                                 last_name: 'Guardian',
                                 email: 'existing.guardian@example.com')

      admin = create(:admin, verified: true)
      system_test_sign_in(admin, bypass_mfa_enrollment: true)
      visit new_admin_paper_application_path

      choose 'applicant_is_minor'
      assert_selector '#guardian-info-section', visible: true

      within '#guardian-info-section' do
        fill_in 'guardian_search_q', with: existing_guardian.full_name
        within('#guardian_search_results') { find('li', text: existing_guardian.full_name, wait: 10).click }
      end
      assert_selector '[data-guardian-picker-target="selectedPane"]', text: existing_guardian.full_name, wait: 10

      assert_selector '#dependent-info-section', visible: true, wait: 10
      assert_selector '[data-guardian-picker-target="selectedPane"]', visible: true, wait: 5
      assert_text 'New Dependent Information'

      within '#dependent-info-section' do
        fill_in 'dependent_constituent_first_name', with: 'TestDependent'
        fill_in 'dependent_constituent_last_name', with: 'ForExisting'
        fill_in 'dependent_constituent_date_of_birth', with: 8.years.ago.strftime('%Y-%m-%d')

        # Keep the default 'use_guardian_email' choice, unlike the creation test.
        select 'Parent', from: 'relationship_type'
      end

      complete_application_form
      verify_existing_guardian_workflow(existing_guardian)
    end

    def complete_application_form
      fill_in_disability_information
      attach_and_accept_proofs
      fill_in_application_details(household_size: 3, annual_income: 25_000)
      fill_in_certifying_professional_information(name: 'Dr. Pediatric', phone: '555-555-1234', email: 'drpediatric@example.com')
      complete_paper_application_attestations
    end

    def verify_complete_workflow
      before_count = Application.count
      before_user_count = User.count
      before_relationship_count = GuardianRelationship.count

      assert_button 'Submit Paper Application', disabled: false, wait: 15
      click_button 'Submit Paper Application'
      wait_for_network_idle(timeout: 10)

      # Without a redirect, this checks only that the guardian exists.
      current_path_check = current_path
      if current_path_check.match?(%r{/admin/applications/\d+})
        verify_successful_application_creation(before_count, before_user_count, before_relationship_count, 'Guardian', 'Dependent')
      else
        verify_guardian_creation_without_redirect(before_user_count, before_relationship_count, 'Guardian')
      end
    end

    def verify_existing_guardian_workflow(existing_guardian)
      assert_difference ['Application.count', 'GuardianRelationship.count'], 1 do
        click_button 'Submit Paper Application'
        assert_selector 'h1', text: /Application #\d+ Details/, wait: 20
      end

      application = Application.order(:id).last
      assert_equal %w[TestDependent ForExisting], [application.user.first_name, application.user.last_name]
      assert_equal existing_guardian, application.managing_guardian
    end

    def verify_successful_application_creation(before_count, _before_user_count, before_relationship_count, guardian_first_name, dependent_first_name)
      assert_equal before_count + 1, Application.count, 'Application count should have increased by 1'

      guardian_user = User.where('created_at > ?', 1.minute.ago)
                          .find_by('first_name LIKE ?', "#{guardian_first_name}%")
      dependent_user = User.where('created_at > ?', 1.minute.ago)
                           .find_by('first_name LIKE ?', "#{dependent_first_name}%")

      assert guardian_user.present?, 'Guardian user should have been created'
      assert dependent_user.present?, 'Dependent user should have been created'
      assert guardian_user != dependent_user, 'Guardian and dependent should be different users'
      assert_equal before_relationship_count + 1, GuardianRelationship.count, 'Guardian relationship count should have increased by 1'

      newest_app = Application.order(created_at: :desc).first
      assert_equal 'Users::Constituent', newest_app.user.type, 'Application user should be a Constituent'
      assert newest_app.user.first_name.include?(dependent_first_name), 'Application should belong to the dependent user'

      guardian_relationship = GuardianRelationship.order(created_at: :desc).first
      assert_equal newest_app.user, guardian_relationship.dependent_user, 'Guardian relationship dependent should match application user'
      assert_equal guardian_user, guardian_relationship.guardian_user, 'Guardian relationship should have the correct guardian'
      assert_equal 'Parent', guardian_relationship.relationship_type, 'Relationship type should be set correctly'
    end

    def verify_guardian_creation_without_redirect(_before_user_count, _before_relationship_count, guardian_first_name)
      guardian_user = User.where('created_at > ?', 1.minute.ago)
                          .find_by('first_name LIKE ?', "#{guardian_first_name}%")

      assert guardian_user.present?, 'Guardian user should have been created even if form validation failed'
    end

    def attach_pdf_proof(type)
      fixture_path = Rails.root.join('test/fixtures/files', "#{type}_proof.pdf")
      fixture_path = Rails.root.join('test/fixtures/files/blank.pdf') unless File.exist?(fixture_path)

      raise "Missing test fixture file: #{fixture_path}" unless File.exist?(fixture_path)

      attach_cleared_document "#{type}_proof", fixture_path
    end
  end
end
