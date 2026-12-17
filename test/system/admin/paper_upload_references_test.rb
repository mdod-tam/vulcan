# frozen_string_literal: true

require 'application_system_test_case'

module Admin
  class PaperUploadReferencesTest < ApplicationSystemTestCase
    include PaperApplicationsTestHelper

    setup do
      @admin = create(:admin)
      setup_fpl_policies
      system_test_sign_in(@admin, bypass_mfa_enrollment: true)
    end

    teardown do
      @active_content_pdf&.close!
    end

    test 'a removed upload stays out of the next submission after another upload is canceled' do
      fill_complete_paper_application('Separate', 'Selections')
      remove_paper_upload('income_proof')
      cancel_staging('income_proof')
      remove_paper_upload('disability_certification')
      attach_cleared_document 'income_proof', file_fixture('income_proof.pdf')

      assert_missing_upload 'disability_certification', 'Upload Disability Certification'
      assert_no_selector 'input[type="hidden"][name="disability_certification_signed_id"]', visible: :all
      assert_selector 'input[type="hidden"][name="income_proof"], input[type="hidden"][name="income_proof_signed_id"]', visible: :all

      click_button 'no_disability_certification_provided'
      application = submit_paper_application
      assert_predicate application, :disability_certification_status_rejected?
      assert_not application.disability_certification.attached?
    end

    test 'benefits proof removes numeric income requirements and survives an attachment failure' do
      fill_complete_paper_application('Benefits', 'Retry')
      choose 'upload_only_disability_certification', allow_label_click: true
      fill_in 'application[household_size]', with: '9'
      fill_in 'application[annual_income]', with: '999999'
      assert_selector '#application_household_size[required][aria-required=true]'
      assert_selector '#application_annual_income[required][aria-required=true]'
      assert_selector '#admin-income-threshold-warning'
      assert_button 'Submit Paper Application', disabled: true
      check 'no_income_information', allow_label_click: true
      assert_no_selector '[data-income-validation-target=incomeFieldsContainer]'
      assert_selector '#admin-income-threshold-warning[hidden]', visible: :all
      %w[household_size annual_income].each do |field|
        assert_no_selector "#application_#{field}[required], #application_#{field}[aria-required=true]", visible: :all
      end

      submit_with_storage_failure
      assert_checked_field 'no_income_information'
      assert_selector 'input[name=applicant_type][value=self]:checked', visible: :all
      assert_field 'constituent[first_name]', with: 'Benefits', disabled: false
      assert_field 'constituent[last_name]', with: 'Retry', disabled: false
      assert_checked_field 'accept_income_proof'
      assert_checked_field 'upload_only_disability_certification'
      assert_no_selector '[data-income-validation-target=incomeFieldsContainer]'
      assert_field 'application[annual_income]', with: '999999', visible: :all
      assert_selector '#admin-income-threshold-warning[hidden]', visible: :all
      %w[household_size annual_income].each do |field|
        assert_no_selector "#application_#{field}[required], #application_#{field}[aria-required=true]", visible: :all
      end
      capture_upload_state('paper-benefits-income-422-restored')

      remove_paper_upload('income_proof')
      assert_missing_upload 'income_proof', 'Upload Income Proof Document'
      capture_upload_state('paper-benefits-income-proof-still-needed')

      uncheck 'no_income_information', allow_label_click: true
      assert_selector '[data-income-validation-target=incomeFieldsContainer]'
      assert_field 'application[household_size]', with: '9'
      assert_selector '#admin-income-threshold-warning'
      assert_button 'Submit Paper Application', disabled: true
      capture_upload_state('paper-benefits-income-warning-restored')
      %w[household_size annual_income].each do |field|
        assert_selector "#application_#{field}[required][aria-required=true]"
        fill_in "application[#{field}]", with: ''
      end
      check 'no_income_information', allow_label_click: true
      assert_no_selector '[data-income-validation-target=incomeFieldsContainer]'
      %w[household_size annual_income].each do |field|
        assert_field "application[#{field}]", with: '', visible: :all
      end
      attach_cleared_document 'income_proof', file_fixture('income_proof.pdf')
      assert_button 'Submit Paper Application', disabled: false
      capture_upload_state('paper-benefits-income-proof-ready-after-change')
      application = submit_paper_application
      assert_equal %w[Benefits Retry], [application.user.first_name, application.user.last_name]
      assert_nil application.household_size
      assert_nil application.annual_income
      assert application.income_proof.attached?
      assert application.income_proof_status_approved?
      assert application.disability_certification_status_received?
      capture_upload_state('paper-benefits-income-recorded-without-guessed-numbers')
    end

    test 'an invalid file after removal leaves the picker available and the certification required' do
      fill_complete_paper_application('Cleared', 'Selection')
      remove_paper_upload('disability_certification')

      attach_file 'disability_certification', file_fixture('invalid.exe')
      within paper_upload_control('disability_certification') do
        assert_text I18n.t('documents.refused.invalid_type', locale: :en)
        assert_selector 'input[type="file"][required]'
        assert_no_button I18n.t('documents.upload.remove')
      end
      assert_missing_upload 'disability_certification', 'Upload Disability Certification'
    end

    test 'a refused upload after removal preserves only the other cleared documents' do
      fill_complete_paper_application('Server', 'Refusal')
      original = certification_blob
      siblings = %w[income_proof residency_proof id_proof].index_with { |key| selected_blob(key) }
      remove_paper_upload('disability_certification')

      attach_file 'disability_certification', active_content_pdf.path
      within paper_upload_control('disability_certification') do
        assert_text I18n.t('documents.refused.suspicious_content'), wait: 20
        assert_selector 'input[type="file"][required]'
        assert_no_selector '[data-document-upload-target="retained"]', visible: :all
      end
      assert_button 'Submit Paper Application', disabled: true
      siblings.each { |key, blob| assert_equal blob, selected_blob(key) }
      assert_empty original.attachments
      capture_upload_state('certification-staging-refused')

      attach_cleared_document 'disability_certification', file_fixture('disability_certification_valid.pdf')
      application = submit_paper_application
      assert_not_equal original, application.disability_certification.blob
      siblings.each { |key, blob| assert_equal blob, application.public_send(key).blob }
    end

    test 'a server-retained certification survives an unchanged retry' do
      original = retained_certification_after_storage_failure('Retry')

      application = submit_paper_application
      assert_equal original, application.disability_certification.blob
      capture_upload_state('retained-certification-unchanged-retry-saved')
    end

    test 'changing a restored certification to none provided clears it before switching back to approval' do
      retained_certification_after_storage_failure('Decision')
      click_button 'no_disability_certification_provided'
      assert_button 'Submit Paper Application', disabled: false
      assert_no_selector '#disability_certification_upload [data-document-upload-target="retained"]', visible: :all

      choose 'accept_disability_certification'
      assert_selector '#disability_certification[required]'
      assert_missing_upload 'disability_certification', 'Upload Disability Certification'
    end

    test 'a restored certification can be removed and a new one uploaded after a form error' do
      original = retained_certification_after_storage_failure('Remove')
      remove_paper_upload('disability_certification')
      assert_missing_upload 'disability_certification', 'Upload Disability Certification'
      capture_upload_state('retained-certification-removed')

      attach_cleared_document 'disability_certification', file_fixture('income_proof.pdf')
      assert_no_selector '#disability_certification'
      assert_button 'Submit Paper Application', disabled: false
      certification = submit_paper_application.disability_certification
      assert_not_equal original.id, certification.blob.id
      assert_equal 'income_proof.pdf', certification.filename.to_s
      capture_upload_state('retained-certification-after-remove-saved')
    end

    private

    def assert_missing_upload(field, label)
      assert_button 'Submit Paper Application', disabled: true
      assert_selector %(#paper-submit-gate-status a[href="##{field}"]), text: label
      assert_no_text 'Paper application is ready to submit.'
    end

    def submit_paper_application
      assert_difference 'Application.count', 1 do
        click_button 'Submit Paper Application'
        assert_selector 'h1', text: 'Application #', wait: 20
      end
      Application.order(:id).last
    end

    def submit_with_storage_failure
      ProofAttachmentService.stubs(:attach_proof).returns(
        { success: false, error: StandardError.new('Income proof was rejected by storage') }
      )
      assert_no_difference ['User.count', 'Application.count'] do
        click_button 'Submit Paper Application'
        assert_text 'Income proof was rejected by storage', wait: 20
        assert_text 'Your entries were restored'
      end
      assert_checked_field 'application_maryland_resident'
      assert_button 'Submit Paper Application', disabled: false
    ensure
      ProofAttachmentService.unstub(:attach_proof)
    end

    def retained_certification_after_storage_failure(next_action)
      fill_complete_paper_application('Retained', next_action)
      original = certification_blob
      submit_with_storage_failure
      assert_equal original, certification_blob
      assert_empty original.attachments
      assert_equal 0, page.evaluate_script("document.getElementById('disability_certification').files.length")
      within paper_upload_control('disability_certification') do
        assert_no_selector 'input[type="file"]'
        assert_no_selector 'label[for="disability_certification"]'
        assert_no_selector '#disability_certification_help'
        assert_text I18n.t('documents.upload.uploaded', filename: original.filename.to_s)
        assert_button I18n.t('documents.upload.remove')
      end
      capture_upload_state("retained-certification-restored-#{next_action.downcase}")
      original
    end

    def capture_upload_state(label)
      take_screenshot(label, full: true, html: true)
    end

    # The browser accepts the extension and size; server byte inspection refuses the script.
    def active_content_pdf
      @active_content_pdf ||= Tempfile.new(['scripted_certification', '.pdf']).tap do |file|
        file.binmode
        file.write("%PDF-1.4\n/OpenAction << /S /JavaScript >>\n#{'x' * 2048}")
        file.flush
      end
    end

    def fill_complete_paper_application(first_name, last_name)
      visit new_admin_paper_application_path
      click_button 'Create New Applicant'
      fill_in_applicant_information(first_name: first_name, last_name: last_name,
                                    phone: "202555#{format('%04d', SecureRandom.random_number(10_000))}")
      attach_and_accept_proofs
      fill_in_application_details(household_size: 2, annual_income: 20_000)
      fill_in_disability_information
      fill_in_certifying_professional_information
      complete_paper_application_attestations
    end

    def cancel_staging(field)
      previous_scan_id = DocumentScan.maximum(:id) || 0
      held = Queue.new
      tab = page.driver.browser.page
      # Ferrum automatically continues unhandled :request callbacks. Hold the raw pause until staff cancel.
      listener = tab.on('Fetch.requestPaused') { |event| held << event.fetch('requestId') }
      tab.network.intercept(pattern: '*/document_scans')
      attach_file field, file_fixture('income_proof.pdf')
      request_id = held.pop(timeout: 10)
      assert request_id, "the #{field} staging request should be held"
      within(paper_upload_control(field)) do
        click_button I18n.t('documents.upload.cancel')
        assert_text I18n.t('documents.upload.canceled')
      end
      tab.command('Fetch.continueRequest', requestId: request_id)
      wait_until do
        DocumentScan.where(user: @admin, slot: field).where('id > ?', previous_scan_id).where.not(dismissed_at: nil).exists?
      end
    ensure
      if listener
        tab.command('Fetch.disable')
        tab.off('Fetch.requestPaused', listener)
      end
    end

    def certification_blob
      selected_blob('disability_certification')
    end

    def selected_blob(field)
      within(paper_upload_control(field)) do
        reference = find("input[type=hidden][name='#{field}'], input[type=hidden][name='#{field}_signed_id']", visible: :all).value
        ActiveStorage::Blob.find_signed!(reference)
      end
    end
  end
end
