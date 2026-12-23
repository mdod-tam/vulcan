# frozen_string_literal: true

require 'application_system_test_case'

class CertificationLifecycleTest < ApplicationSystemTestCase
  test 'staff request a certification, reject an incomplete response, and approve the replacement' do
    FeatureFlag.disable!(:dcf_auto_request_certification)
    admin = create(:admin)
    applicant = create(:constituent)
    application = create(:application, user: applicant,
                                       certifying_professional_name: 'Dr. Jane Smith',
                                       certifying_professional_email: 'drsmith@example.com',
                                       certifying_professional_phone: '555-555-5555')
    reason = RejectionReason.find_or_create_by!(code: 'missing_signature', proof_type: 'disability_certification', locale: 'en') do |row|
      row.body = 'The disability certification is missing the required signature.'
    end

    system_test_sign_in(admin, bypass_mfa_enrollment: true)
    visit admin_application_path(application)
    assert_text 'Dr. Jane Smith'
    assert_text '555-555-5555'
    assert_difference('application.certification_upload_forms.count', 1) do
      accept_confirm { click_button 'Email a secure upload link' }
      assert_text I18n.t('admin.applications.certification_upload_requests.create.success')
    end
    assert_equal 'requested', application.reload.disability_certification_status

    system_test_switch_user(applicant)
    visit constituent_portal_application_path(application)
    assert_text 'Dr. Jane Smith'
    assert_selector '[role="status"]', text: 'Requested'

    system_test_switch_user(admin, bypass_mfa_enrollment: true)
    visit admin_application_path(application)
    assert_text 'Secure form expires in'
    take_screenshot('certification-outstanding', full: true, html: true)
    click_button 'Upload mailed certification'
    fill_in 'Staff notes (optional)', with: 'Unsaved note'
    within('#disability-certification-upload-form') { click_button 'Reject', exact: true }
    within('#disability-certification-upload-form') { click_button 'Cancel' }
    assert_selector 'button[data-modal-id="disability-certification-upload-form"]:focus'
    click_button 'Upload mailed certification'
    assert_selector 'dialog[open]', text: 'Before approving'
    assert_field 'Staff notes (optional)', with: ''
    assert_button 'Upload and approve'
    assert_no_text 'View Disability Certification Document'
    assert_no_button 'Review Disability Certification'

    assert_selector '#disability_certification_status', count: 1, visible: :all
    assert_selector 'input[type="file"][aria-describedby~="disability_certification_status"]'
    assert_selector '#disability_certification_status[role="status"][aria-live="polite"]', visible: :all
    within '[data-testid="disability-certification-upload-form"]' do
      attach_cleared_document 'disability_certification', file_fixture('disability_certification_valid.pdf')
      assert_text "Does the signer confirm the applicant's reported disabilities"
      take_screenshot('certification-mailed-decision', full: true, html: true)
      click_button 'Reject'
      assert_no_selector 'input[name="disability_certification"][type="hidden"]', visible: :all
      reason_field = find('select[name="rejection_reason_code"]')
      click_button 'Reject certification'
      assert_equal false, reason_field.evaluate_script('this.validity.valid')
      assert_current_path admin_application_path(application)
      assert_equal 'requested', application.reload.disability_certification_status
      select 'Other (custom reason)', from: 'rejection_reason_code_select'
      assert_selector '#cert-custom-reason-area', visible: :visible
      assert_field 'disability_certification_rejection_reason', disabled: false
      assert_selector 'label[for="disability_certification_rejection_reason"]', text: 'Custom Rejection Reason'
      select 'Missing Signature', from: 'rejection_reason_code_select'
      fill_in 'Staff notes (optional)', with: 'Called the office.'
      take_screenshot('certification-mailed-rejection', full: true, html: true)
      click_button 'Reject certification'
    end
    assert_text 'Disability certification rejected.'
    assert_equal 'rejected', application.reload.disability_certification_status
    assert_equal reason.body, application.disability_certification_rejection_reason
    assert_audit_event('disability_certification_status_changed', actor: admin, auditable: application)

    assert_not application.disability_certification.attached?
    assert_equal 'Called the office.', application.latest_disability_certification_rejection_review.notes
    notification = Notification.where(notifiable: application, action: 'disability_certification_rejected').sole
    assert_not_includes notification.metadata.to_s, 'Called the office.'
    within('#disability-certification-section') do
      assert_no_text 'Request a corrected certification from the provider.'
      assert_text 'No active request'
      assert_button 'Upload mailed certification'
      assert_button 'Email a secure upload link'
    end
    take_screenshot('certification-no-active-replacement', full: true, html: true)
    click_button 'Activity history for Disability Certification'
    assert_selector '#viewCertificationHistoryModal[open]', text: 'Called the office.'
    take_screenshot('certification-activity', full: true, html: true)
    find_by_id('viewCertificationHistoryModal').send_keys(:escape)
    assert_selector 'button[data-modal-id="viewCertificationHistoryModal"]:focus'
    click_button 'Upload mailed certification'
    within '[data-testid="disability-certification-upload-form"]' do
      select 'Fax', from: 'Submission Method'
      fill_in 'Staff notes (optional)', with: 'Signed copy received.'
      click_button 'Upload and approve'
      assert_selector '#disability_certification_status[role="status"]', text: 'Please select a file to upload'
      assert_select 'Submission Method', selected: 'Fax'
      assert_field 'Staff notes (optional)', with: 'Signed copy received.'
      assert_button 'Upload and approve', disabled: false
      assert_equal 'rejected', application.reload.disability_certification_status
      take_screenshot('certification-missing-scan', full: true, html: true)

      click_button 'Reject', exact: true
      assert_no_text 'Please select a file to upload'
      assert_selector 'select[name="rejection_reason_code"][required]:enabled:focus'
      click_button 'Back to approval'
      assert_selector '#disability_certification:focus'
      assert_field 'Staff notes (optional)', with: 'Signed copy received.'
      attach_cleared_document 'disability_certification', file_fixture('disability_certification_valid.pdf')
      assert_selector '#disability_certification_status', text: 'Ready:'
      click_button 'Upload and approve'
    end
    assert_success_message('Disability certification successfully uploaded and approved.')
    assert_equal 'approved', application.reload.disability_certification_status
    assert application.disability_certification.attached?
    approval = application.status_changes.disability_certification.find_by!(to_status: 'approved')
    assert_equal 'Signed copy received.', approval.notes
    assert_equal 'fax', approval.metadata['submission_method']
    assert_no_selector '[data-testid="disability-certification-upload-form"]'
    assert_link 'View Disability Certification Document'
    assert_audit_event('disability_certification_status_changed', actor: admin, auditable: application)
    assert_empty page.evaluate_script('window.__systemTestErrors')
    take_screenshot('certification-lifecycle-approved', full: true, html: true)
  end
end
