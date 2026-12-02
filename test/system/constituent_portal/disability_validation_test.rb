# frozen_string_literal: true

require 'application_system_test_case'

module ConstituentPortal
  class DisabilityValidationTest < ApplicationSystemTestCase
    PROVIDER_NAME_ID = 'application_certifying_professional_attributes_name'
    include OnlineApplicationTestHelpers

    setup do
      setup_fpl_policies
      @constituent = create(:constituent)

      system_test_sign_in(@constituent)
      visit new_constituent_portal_application_path
      wait_for_turbo
    end

    test 'missing provider fields are linked before submission and on server refusal' do
      fill_in_online_application_fields(
        household_size: 3, annual_income: 60_000, disabilities: %w[Hearing Vision],
        provider: { name: '', phone: '2025551234', email: 'drsmith@example.com' }
      )
      attach_online_application_documents(:residency_proof, :income_proof)
      accept_submit_confirmations
      wait_for_fpl_data_to_load(timeout: 15)
      assert_no_selector '#error-summary'
      gate_link = "[data-final-submit-gate-target='requirements'] a[href='##{PROVIDER_NAME_ID}']"
      assert_selector gate_link
      assert_selector 'input[name="submit_application"]:disabled'
      activate_link_with_keyboard(gate_link)
      assert_current_path new_constituent_portal_application_path
      assert_equal PROVIDER_NAME_ID, page.evaluate_script('document.activeElement.id')

      fill_in PROVIDER_NAME_ID, with: 'Dr. Temporary Provider'
      assert_selector 'input[name="submit_application"]:enabled'
      page.driver.clear_network_traffic
      # Simulate a missing name in the submitted snapshot while leaving browser constraints active.
      page.execute_script(<<~JS)
        document.addEventListener('turbo:before-fetch-request', event => {
          event.detail.fetchOptions.body.set('application[certifying_professional_attributes][name]', '')
        }, { once: true })
      JS
      assert_no_difference -> { Application.where(user: @constituent).where.not(status: :draft).count } do
        find('input[name="submit_application"]').click
        assert_selector "#error-summary[role='alert'] a[href='##{PROVIDER_NAME_ID}']",
                        text: "Enter the certifying professional's name."
        activate_link_with_keyboard("#error-summary a[href='##{PROVIDER_NAME_ID}']")
        assert_equal PROVIDER_NAME_ID, page.evaluate_script('document.activeElement.id')
      end
      submission = page.driver.network_traffic.find do |exchange|
        exchange.request&.method == 'POST' && URI(exchange.request.url).path == constituent_portal_applications_path
      end
      assert_not_nil submission, 'The enabled final-submit control must send the application POST'
      assert_equal 422, submission.response&.status

      assert_checked_field 'I certify that I am a resident of Maryland'
      assert_field 'Household Size', with: '3', disabled: false
      assert_equal 60_000, find_field('Annual Income', disabled: false).value.to_f
      assert_checked_field 'I certify that I have a disability that affects my ability to access telecommunications services'
      assert_checked_field 'Hearing'
      assert_checked_field 'Vision'
      assert_selector '#application_residency_proof_status', text: 'Ready: residency_proof.pdf'
      assert_selector '#application_income_proof_status', text: 'Ready: income_proof.pdf'
      assert_selector '#application_residency_proof[aria-required="false"]:not([required])'
      within '#certifying-professional-fields' do
        assert_field 'Name', with: '', disabled: false
        assert_field 'Phone', with: '2025551234', disabled: false
        assert_field 'Email', with: 'drsmith@example.com', disabled: false
      end
      take_screenshot('application-provider-refusal-preserved', full: true, html: true)

      fill_in 'Household Size', with: '4'
      fill_in 'Annual Income', with: '55000'
      within '#certifying-professional-fields' do
        fill_in 'Phone', with: '2025559876'
        fill_in 'Email', with: 'corrected@example.com'
        fill_in 'Name', with: 'Dr. Corrected Provider'
      end
      find('h1').click

      assert_no_selector "[data-final-submit-gate-target='requirements'] a[href='##{PROVIDER_NAME_ID}']"
      assert_selector 'input[name="submit_application"]:enabled'
      assert_field 'Household Size', with: '4'
      assert_equal 55_000, find_field('Annual Income').value.to_f
      within '#certifying-professional-fields' do
        assert_field 'Phone', with: '2025559876'
        assert_field 'Email', with: 'corrected@example.com'
        assert_field 'Name', with: 'Dr. Corrected Provider'
      end

      find('[name="submit_application"]').click
      assert_text 'Application submitted successfully!'
      application = @constituent.applications.sole
      assert application.status_in_progress?
      assert_not application.id_proof.attached?
    end

    test 'keyboard removal returns focus to the proof that can be replaced' do
      attach_online_application_documents(:residency_proof)
      remove = find_by_id('application_residency_proof').ancestor('[data-controller="document-upload"]').find_button('Remove document')
      remove.send_keys(:enter)
      assert_equal 'application_residency_proof', page.evaluate_script('document.activeElement.id')
      assert_selector '#application_residency_proof_status', text: 'Removed: residency_proof.pdf'
      assert_selector '[data-final-submit-gate-target="requirements"] a[href="#application_residency_proof"]'
      take_screenshot('portal-proof-removed-by-keyboard', full: true, html: true)
      attach_online_application_documents(:residency_proof)
      assert_no_selector '[data-final-submit-gate-target="requirements"] a[href="#application_residency_proof"]'
    end

    private

    def activate_link_with_keyboard(selector)
      page.execute_script('document.querySelector(arguments[0]).focus()', selector)
      page.driver.browser.keyboard.type(:enter)
    end
  end
end
