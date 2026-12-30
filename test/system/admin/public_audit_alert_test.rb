# frozen_string_literal: true

require 'application_system_test_case'
require 'support/system_test_evidence'

module Admin
  class PublicAuditAlertTest < ApplicationSystemTestCase
    include SystemTestEvidence

    test 'a public audit failure surfaces once on the dashboard without disclosing request details' do
      Rails.stubs(:cache).returns(ActiveSupport::Cache::MemoryStore.new)
      system_test_sign_in(create(:admin), bypass_mfa_enrollment: true)
      visit admin_dashboard_path
      assert_no_selector '[role="alert"]', text: 'audit records'

      PublicAuditActor.stub(:system_audit_actor, nil) do
        2.times { PublicAuditActor.log_audit(action: 'auth_rate_limit_exceeded', metadata: { scope: 'private-marker' }) }
      end

      visit admin_dashboard_path
      assert_selector '[role="alert"]', text: 'Some audit records could not be saved', count: 1
      assert_no_text 'private-marker'
      take_evidence_screenshot('admin-public-audit-alert', html: true)
      page.current_window.resize_to(320, 850)
      assert_selector '[role="alert"]', text: 'Ask operations staff to check the application logs.'
      take_evidence_screenshot('admin-public-audit-alert-narrow', html: true)
    end
  end
end
