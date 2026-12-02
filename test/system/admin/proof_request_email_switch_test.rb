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
      application = create(:application, user: recipient, status: :awaiting_proof)
      result = Applications::RequestProofResubmission.new(application: application, actor: admin, proof_type: :id).call
      paper = result.data.fetch(:secure_request_forms).sole
      letter = paper.print_queue_items.sole
      ids = [letter.id]
      Letters::Delivery.export!(ids, actor: admin)
      Letters::Delivery.mark_printed!(ids, actor: admin)
      Letters::Delivery.mark_in_outgoing_mail!(ids, actor: admin)

      system_test_sign_in(admin, bypass_mfa_enrollment: true)
      visit admin_application_path(application)
      assert_button 'Switch to email'
      take_evidence_screenshot('proof-request-switch-from-outgoing-mail', full: true, html: true)

      prompt = /applicant@example\.test.*put in outgoing mail.*second notice/
      dismiss_confirm(prompt) { click_button 'Switch to email' }
      assert_predicate paper.reload, :postal_request_open?

      accept_confirm(prompt) { click_button 'Switch to email' }
      assert_text 'Email accepted for delivery. Paper request closed.'
      assert_predicate letter.reload, :mail_handoff_at?
      assert_predicate paper.reload, :revoked?
    end
  end
end
