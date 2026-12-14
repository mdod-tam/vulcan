# frozen_string_literal: true

require 'application_system_test_case'

module Admin
  class ApplicationAuditLogTest < ApplicationSystemTestCase
    include ActiveStorageHelper
    include ActionDispatch::TestProcess::FixtureFile

    setup do
      @admin = create(:admin)
      @evaluator = create(:user, :evaluator)
      @certifying_professional = create(:user, :certifying_professional)
      @application = create(:application, :draft)

      setup_active_storage_test
      sign_in(@admin, bypass_mfa_enrollment: true)
    end

    teardown do
      clear_active_storage
    end

    # Status changes only through workflow actions (Application#transition_status!); the edit form has no status.
    test 'admin can see application status changes in audit log' do
      attach_required_proofs(@application)
      @application.transition_status!(:in_progress, actor: @admin)

      visit admin_application_path(@application)

      within('#audit-logs') do
        assert_selector 'tr', text: 'Status Change', wait: 15
        assert_text 'Application submitted for review'
        assert_text @admin.full_name
      end
    end

    test 'admin can see proof review history in audit log' do
      upload = fixture_file_upload(Rails.root.join('test/fixtures/files/income_proof.pdf'), 'application/pdf')
      proof = scanned_upload(upload, user: @admin, purpose: :proof, slot: 'income_proof')
      upload.tempfile.close
      result = ProofAttachmentService.attach_proof(
        application: @application,
        proof_type: :income,
        blob_or_file: proof,
        status: :not_reviewed,
        admin: @admin,
        submission_method: :paper
      )
      assert result[:success], "Failed to attach proof: #{result[:error]&.message}"
      @application.reload

      visit_admin_application_with_retry(@application, user: @admin, bypass_mfa_enrollment: true)

      click_review_proof_and_wait('income', timeout: 15)

      within '#incomeProofReviewModal' do
        assert_selector('button', text: 'Reject', wait: 3)
        click_button 'Reject'
      end

      wait_for_modal_open('proofRejectionModal', timeout: 10)

      within '#proofRejectionModal' do
        assert_selector('textarea[name="rejection_reason"]', wait: 5)

        # This override leaves the modal's proof-type assignment untested.
        page.execute_script("document.getElementById('rejection-proof-type').value = 'income'")

        click_modal_button('Wrong Document Type')

        assert_selector("textarea[name='rejection_reason']:not([value=''])", wait: 5)

        click_modal_button('Submit')
      end

      assert_no_selector '#proofRejectionModal', visible: true, wait: 10

      @application.reload
      wait_for_turbo

      audit_section = all('#audit-logs').last
      within(audit_section) do
        find('tr', text: 'Admin Review', wait: 15)

        assert_text 'Income proof rejected - The document you submitted is not an acceptable type of income proof'
        assert_no_text 'Admin Income proof rejected'
        assert_text @admin.full_name
      end
    end

    test 'admin can see disability certification activity in audit log' do
      @application.update!(disability_certification_status: 'not_requested')

      @application.update!(
        certifying_professional_name: 'Dr. Test Provider',
        certifying_professional_email: 'provider@example.com'
      )

      visit admin_application_path(@application)
      wait_for_turbo

      accept_confirm do
        if page.has_button?(/Email a DocuSeal request/i, wait: 5)
          click_button(/Email a DocuSeal request/i)
        elsif page.has_button?(/Resend DocuSeal/i, wait: 5)
          click_button(/Resend DocuSeal/i)
        elsif page.has_button?('Email a secure upload link', wait: 5)
          click_button 'Email a secure upload link'
        else
          skip 'No disability certification request buttons available'
        end
      end
      wait_for_turbo

      @application.reload

      within('#audit-logs') do
        assert_selector('tr', text: /Disability certification requested/i, wait: 15)
      end
    end

    test 'admin can see evaluator assignments in audit log' do
      # Evaluation services are offered only within the service window after the application date.
      attach_required_proofs(@application)
      @application.update!(status: 'approved', application_date: Date.current)

      visit admin_application_path(@application)

      within('#equipment') do
        assert_text 'Evaluator needed'
        assert_link 'Choose evaluator'
      end
      take_screenshot('admin-equipment-evaluator-action', html: true, full: true)
      click_link 'Choose evaluator'
      assert_equal 'evaluation-status-title', URI.parse(page.current_url).fragment
      select "#{@evaluator.full_name} (#{@evaluator.email})", from: 'evaluator_id'
      take_screenshot('admin-evaluator-assignment-selected', html: true, full: true)
      click_button 'Assign Evaluator'
      assert_text I18n.t('admin.applications.assign_evaluator.eval_assign_pass')

      assert_equal @evaluator.id, @application.evaluations.sole.evaluator_id
      assert_no_link 'Choose evaluator'
      event = Event.where(auditable: @application, action: 'evaluator_assigned').sole
      assert_equal @evaluator.id, event.metadata.fetch('evaluator_id')
      assert_equal 'T*** E***', event.metadata.fetch('evaluator_name')
      assert_equal @admin.id, event.user_id

      within('#audit-logs') do
        assert_selector('tr', text: 'Evaluator Assigned', wait: 15)
        assert_text 'Evaluator T*** E*** assigned'
        assert_no_text @evaluator.full_name
        assert_text @admin.full_name
      end
      take_screenshot('admin-evaluator-assignment-audit-masked', html: true, full: true)
    end

    test 'admin can see voucher assignments in audit log' do
      # Vouchers are assigned only to voucher-fulfillment applications, with the voucher feature on.
      FeatureFlag.enable!(:vouchers_enabled)
      @application.update_columns(fulfillment_type: Application.fulfillment_types[:voucher])
      %i[income_proof residency_proof id_proof].each { |proof| attach_cleared_proof(@application, proof) }
      @application.update!(
        status: 'approved',
        income_proof_status: 'approved',
        residency_proof_status: 'approved',
        id_proof_status: 'approved',
        disability_certification_status: 'approved'
      )

      visit admin_application_path(@application)

      accept_confirm do
        click_button 'Assign Voucher'
      end
      wait_for_turbo

      within('#audit-logs') do
        assert_selector('tr', text: 'Voucher Assigned', wait: 15)

        assert_text 'Voucher Assigned'
        assert_text @admin.full_name
        assert_match(/Voucher \w+ assigned on \w+ \d{2}, \d{4} for \$[\d,]+\.\d{2}/, page.text)
      end
    end

    private

    # An application leaves draft only with its required proofs.
    def attach_required_proofs(application)
      application.income_proof.attach(io: file_fixture('income_proof.pdf').open, filename: 'income.pdf', content_type: 'application/pdf')
      application.residency_proof.attach(io: file_fixture('residency_proof.pdf').open, filename: 'residency.pdf', content_type: 'application/pdf')
    end
  end
end
