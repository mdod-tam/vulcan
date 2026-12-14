# frozen_string_literal: true

require 'application_system_test_case'
require Rails.root.join('test/support/system_test_evidence')

module Admin
  class ProofRequestEmailSwitchTest < ApplicationSystemTestCase
    include SystemTestEvidence

    test 'staff can review the email destination and outgoing mail before switching' do
      ensure_system_audit_actor!
      admin = create(:admin)
      recipient = create(:constituent, email: 'applicant@example.test', communication_preference: :letter)
      application = create(:application, user: recipient, status: :awaiting_proof, id_proof_status: :rejected)
      create(:proof_review, :rejected, application: application, admin: admin, proof_type: :id,
                                       rejection_reason: 'No identity proof was provided.', rejection_reason_code: 'none_provided')
      result = Applications::RequestProofResubmission.new(application: application, actor: admin, proof_type: :id).call
      paper = result.data.fetch(:secure_request_forms).sole
      letter = paper.print_queue_items.sole
      ids = [letter.id]
      Letters::Delivery.export!(ids, actor: admin)
      Letters::Delivery.mark_printed!(ids, actor: admin)
      Letters::Delivery.mark_in_outgoing_mail!(ids, actor: admin)

      system_test_sign_in(admin, bypass_mfa_enrollment: true)
      visit admin_application_path(application)
      click_button 'Activity history for ID Proof'
      assert_selector 'section[aria-labelledby="id-proof-history-heading"] .history-item', text: 'Marked not provided on', count: 1
      take_evidence_screenshot('proof-activity-history', selector: '#idProofHistoryModal', html: true)
      within('#idProofHistoryModal') { click_button 'Close' }
      within "tr#secure_request_form_#{paper.id}" do
        assert_link "Review letter ##{letter.id}"
        assert_button 'Switch to email'
        assert_button 'Close paper request'
      end
      take_evidence_screenshot('proof-request-switch-from-outgoing-mail', html: true, full: true)

      prompt = /applicant@example\.test.*put in outgoing mail.*second notice/
      dismiss_confirm(prompt) { click_button 'Switch to email' }
      assert_predicate paper.reload, :postal_request_open?

      accept_confirm(prompt) { click_button 'Switch to email' }
      assert_text 'Email accepted for delivery. Paper request closed.'
      assert_predicate letter.reload, :mail_handoff_at?
      assert_predicate paper.reload, :revoked?
    end

    test 'staff can decline or confirm a fresh email after the prior switch expires' do
      ensure_system_audit_actor!
      admin = create(:admin)
      recipient = create(:constituent, email: 'applicant@example.test', communication_preference: :letter)
      application = create(:application, user: recipient, status: :awaiting_proof)
      result = Applications::RequestProofResubmission.new(application: application, actor: admin, proof_type: :id).call
      paper = result.data.fetch(:secure_request_forms).sole
      stage = SecureRequestForm.create_with_public_token!(
        application: application, kind: paper.kind, recipient: recipient, recipient_role: paper.recipient_role,
        recipient_channel: :email, recipient_email: recipient.email, delivery_source: paper.delivery_source,
        delivery_owner: recipient, requested_by: admin, status: :preparing_email,
        request_batch_id: Applications::SecureRequestIssuance.email_switch_batch_id(paper),
        sent_at: 2.days.ago, expires_at: 1.second.ago
      ).secure_request_form

      system_test_sign_in(admin, bypass_mfa_enrollment: true)
      visit admin_application_path(application)
      assert_button 'Send a new email'
      take_evidence_screenshot('proof-request-expired-email-switch', full: true, html: true)

      prompt = /applicant@example\.test.*The earlier email may have arrived\. Its link expired\./
      dismiss_confirm(prompt) { click_button 'Send a new email' }
      assert_predicate paper.reload, :postal_request_open?
      assert_predicate stage.reload, :status_preparing_email?

      accept_confirm(prompt) { click_button 'Send a new email' }
      assert_text 'Email accepted for delivery. Paper request closed.'
      assert_predicate stage.reload, :revoked?
      assert_predicate paper.reload, :revoked?
    end
  end
end
