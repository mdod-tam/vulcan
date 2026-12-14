# frozen_string_literal: true

require 'application_system_test_case'

module Admin
  class ApplicationsTest < ApplicationSystemTestCase
    include ProofResubmissionTestHelper

    setup do
      @admin = create(:admin)
      @application = create(:application, :in_progress_with_pending_proofs, skip_proofs: true)

      # The pending-proofs trait supplies income and residency files without a certification.
      attach_cleared_proof(@application, :income_proof, filename: 'income_proof.pdf') unless @application.income_proof.attached?

      attach_cleared_proof(@application, :residency_proof, filename: 'residency_proof.pdf') unless @application.residency_proof.attached?

      attach_cleared_proof(@application, :disability_certification, filename: 'disability_certification_valid.pdf') unless @application.disability_certification.attached?

      @application.update!(disability_certification_status: :received)

      system_test_sign_in(@admin, bypass_mfa_enrollment: true)
    end

    test 'admin can view application details successfully with factory-created records' do
      @application.update!(household_size: 3, annual_income: 24_000)
      visit_admin_application_with_retry(@application, user: @admin, bypass_mfa_enrollment: true)

      assert_selector 'h1#application-title', wait: 30
      assert_text(@application.user.full_name, wait: 20)

      assert has_selector?('[aria-labelledby="applicant-info-title"]', wait: 25)
      assert has_selector?('[aria-labelledby="application-details-title"]', wait: 25)
      assert has_selector?('[aria-labelledby="attachments-title"]', wait: 25)
      assert_no_selector '#financial-info-title'
      within '[aria-labelledby="application-details-title"]' do
        assert_text 'Household Size'
        assert_text '$24,000.00'
      end
      take_screenshot('admin-application-details-household-income', html: true, full: true)

      if has_selector?('[aria-labelledby="attachments-title"]', wait: 25)
        within '[aria-labelledby="attachments-title"]' do
          assert_text 'Income Proof', wait: 25
          assert_text 'Awaiting review', wait: 25

          assert_text 'Residency Proof', wait: 25
          assert_text 'Awaiting review', wait: 25
        end
      end
    end

    test 'certification history shows certification changes only, with the rejection reason' do
      @application.transition_disability_certification_status!(
        :rejected, actor: @admin, metadata: { submission_method: 'fax', rejection_reason: 'The signature is missing.' },
                   notes: 'Phoned the provider'
      )
      @application.status_changes.create!(from_status: 'in_progress', to_status: 'approved', user: @admin, change_type: :status,
                                          metadata: { submission_method: 'paper' }, notes: 'Application approved')
      visit_admin_application_with_retry(@application, user: @admin, bypass_mfa_enrollment: true)

      click_button 'Activity history for Disability Certification'
      within '[data-testid="disability-certification-history"]' do
        assert_selector '.history-item', count: 1, wait: 25
        assert_text 'Rejected on'
        assert_text 'Reason: "The signature is missing."'
        assert_text 'Note: "Phoned the provider"'
        assert_no_text 'Approved on'
      end
      take_screenshot('certification-history-certification-changes-only', html: true, full: true)
    end

    test 'admin can approve disability certification directly via service' do
      assert_equal 'received', @application.disability_certification_status

      result = DisabilityCertificationAttachmentService.update_certification_status(**proof_decision_params(@application, :disability_certification), application: @application,
                                                                                                                                                      status: :approved,
                                                                                                                                                      admin: @admin)

      assert result[:success], 'Disability certification approval failed'

      @application.reload
      assert_equal 'approved', @application.disability_certification_status

      with_browser_rescue do
        visit admin_application_path(@application)
        wait_for_turbo(timeout: 20)
        wait_for_network_idle(timeout: 15)

        if has_selector?('form[action="/sign_in"]', wait: 2)
          puts '=== DEBUG: Need to re-authenticate'
          system_test_sign_in(@admin, bypass_mfa_enrollment: true)
          visit admin_application_path(@application)
          wait_for_turbo
        end

        puts "=== DEBUG: Current URL: #{current_url}"
        puts "=== DEBUG: Page title: #{page.title}"
        puts "=== DEBUG: Application user full_name: #{@application.user.full_name}"
        puts "=== DEBUG: Page has user name?: #{has_content?(@application.user.full_name, wait: 2)}"

        assert_selector 'h1#application-title', wait: 15

        assert has_content?(@application.user.full_name, wait: 25)

        assert has_selector?('h1', text: /Application.*Details/, wait: 25)

        # Try the scoped status before the broader page text.
        disability_cert_found = false

        if has_selector?('[data-testid="disability-certification-section"]', wait: 15)
          within '[data-testid="disability-certification-section"]' do
            disability_cert_found = true if has_text?('Disability Certification', wait: 10) && has_text?('Approved', wait: 10)
          end
        end

        disability_cert_found = true if !disability_cert_found && has_text?('Disability Certification', wait: 15) && has_text?('Approved', wait: 15)

        disability_cert_found = true if !disability_cert_found && has_text?('Certification', wait: 10) && has_text?('Approved', wait: 10)

        assert disability_cert_found, 'Could not find approved disability certification status on page'
      end
    end

    # Status changes only through workflow actions (Application#transition_status!), so the edit form has no status.
    test 'the edit form saves application details and offers no status control' do
      original_status = @application.status
      visit edit_admin_application_path(@application)

      assert_no_field 'Status'
      assert_no_select 'application[status]'
      fill_in 'application[certifying_professional_name]', with: 'Dr. Edited'
      click_button 'Update Application'

      assert_text 'Application updated.'
      @application.reload
      assert_equal 'Dr. Edited', @application.certifying_professional_name
      assert_equal original_status, @application.status
    end

    # Automatic certification requests are opt-in (dcf_auto_request_certification); see DcfAutoRequestTest.
    test 'with auto-request enabled, approving the required proofs requests the certification' do
      FeatureFlag.enable!(:dcf_auto_request_certification)
      @application.update!(
        disability_certification_status: :not_requested,
        income_proof_status: :not_reviewed,
        residency_proof_status: :not_reviewed,
        id_proof_status: :not_reviewed
      )
      attach_cleared_proof(@application, :id_proof) unless @application.id_proof.attached?

      proof_reviewer = Applications::ProofReviewer.new(@application, @admin)

      income_result = proof_reviewer.review(**proof_decision_params(@application, 'income'), proof_type: 'income',
                                                                                             status: 'approved')

      residency_result = proof_reviewer.review(**proof_decision_params(@application, 'residency'), proof_type: 'residency',
                                                                                                   status: 'approved')

      id_result = proof_reviewer.review(**proof_decision_params(@application, 'id'), proof_type: 'id', status: 'approved')

      # ProofReviewer returns true after a successful review.
      assert income_result, 'Income proof approval failed'
      assert residency_result, 'Residency proof approval failed'
      assert id_result, 'ID proof approval failed'

      @application.reload

      assert_equal 'approved', @application.income_proof_status, 'Income proof status was not approved'
      assert_equal 'approved', @application.residency_proof_status, 'Residency proof status was not approved'

      assert_equal 'requested', @application.disability_certification_status,
                   "Disability certification wasn't automatically requested after approving the required proofs"
    end
  end
end
