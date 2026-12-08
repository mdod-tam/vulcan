# frozen_string_literal: true

require 'application_system_test_case'
require 'support/system_test_evidence'

module Admin
  class DashboardStatusSnapshotTest < ApplicationSystemTestCase
    include SystemTestEvidence

    test 'dashboard counts current queues and shows every fiscal-year status as a labeled bar' do
      card_baseline = Reports::AdminDashboardMetrics.call
      fiscal_year = FiscalYear.time_range(FiscalYear.start_date_for(FiscalYear.current_start_year), Date.current)
      snapshot_baseline = Application.where(created_at: fiscal_year).group(:status).count
      create_status_examples
      system_test_sign_in(create(:admin), bypass_mfa_enrollment: true)
      visit admin_dashboard_path

      assert_card_counts(card_baseline)

      first('#dashboard-content li a').execute_script('this.focus()')
      page.driver.browser.keyboard.type(:Tab)
      assert_selector '#dashboard-content li a:focus-visible', text: 'with proofs to review'
      assert_operator find('a:focus').evaluate_script('parseFloat(getComputedStyle(this).outlineWidth)'), :>=, 2

      scroll_to find('turbo-frame#charts_section')
      within '#charts_section' do
        assert_selector 'h2', text: 'Application Status Snapshot'
        assert_no_selector 'table, canvas'
        counts = {
          draft: ['Draft', 1], in_progress: ['In Progress', 1], approved: ['Approved', 4], rejected: ['Rejected', 1],
          awaiting_proof: ['Awaiting Proof', 1], reminder_sent: ['Reminder Sent', 0],
          awaiting_dcf: ['Awaiting Certification', 2], archived: ['Archived', 1]
        }.to_h { |status, (label, added)| [label, snapshot_baseline.fetch(status.to_s, 0) + added] }
        maximum = counts.values.max
        assert_selector 'dl dt', count: counts.size
        counts.each do |label, count|
          within find('dt', exact_text: label).find(:xpath, '..') do
            assert_selector 'dd span', exact_text: count.to_s
            assert_selector "meter[min='0'][max='#{maximum}'][value='#{count}'][aria-hidden='true']"
          end
        end
      end
      page.execute_script('document.querySelector("#charts_section").scrollIntoView({ behavior: "instant" })')
      take_evidence_screenshot('admin-dashboard-status-chart', full: true, html: true)

      page.current_window.resize_to(320, 850)
      viewport, page_width, overflowing = page.evaluate_script(<<~JS)
        (() => {
          const viewport = window.innerWidth;
          const overflowing = Array.from(document.querySelectorAll("main *"))
            .filter(element => element.getBoundingClientRect().right > viewport + 1)
            .slice(0, 16).map(element => [element.tagName, element.id, element.getAttribute("class")]);
          return [viewport, document.documentElement.scrollWidth, overflowing];
        })()
      JS
      assert_operator page_width, :<=, viewport, overflowing.inspect
      page.execute_script('document.querySelector("#charts_section").scrollIntoView({ behavior: "instant" })')
      take_evidence_screenshot('admin-dashboard-status-chart-narrow', full: true, html: true)
    end

    private

    def assert_card_counts(baseline)
      checks = {
        'awaiting proofs from constituents' => baseline.fetch(:active_awaiting_proofs_count) + 2,
        'with proofs to review' => baseline.fetch(:active_proofs_needing_review_count) + 1,
        'needing cert request' => baseline.fetch(:active_cert_requests_needed_count) + 1,
        'awaiting certifications from providers' => baseline.fetch(:active_awaiting_certifications_count) + 1,
        'with disability certifications to review' => baseline.fetch(:active_disability_certs_to_review_count) + 1,
        'awaiting training' => baseline.fetch(:approved_training_waiting_count) + 1,
        'awaiting evaluation' => baseline.fetch(:approved_stage_group_counts).fetch(:awaiting_evaluation) + 1,
        'getting bids' => baseline.fetch(:approved_stage_group_counts).fetch(:getting_bids) + 1,
        'needing a PO sent date' => baseline.fetch(:approved_stage_counts).fetch(:ready_to_send_po, 0) + 1,
        'needing shipping info' => baseline.fetch(:approved_stage_counts).fetch(:awaiting_shipment, 0) + 1
      }

      within '#dashboard-content' do
        assert_selector '#active-applications-heading + p', exact_text: (baseline.fetch(:open_applications_count) + 5).to_s
        assert_selector '#approved-heading + p', exact_text: (baseline.fetch(:pending_services_count) + 5).to_s
        checks.each do |description, count|
          assert_link "#{count} #{count == 1 ? 'application' : 'applications'} #{description}", exact: true
        end
      end
    end

    def create_status_examples
      prior_year = FiscalYear.start_date_for(FiscalYear.current_start_year) - 1.day
      create(:application, status: :reminder_sent, skip_proofs: true, created_at: prior_year)
      create(:application, status: :awaiting_proof, skip_proofs: true)
      create(:application, :in_progress_with_pending_proofs, disability_certification_status: :received)
      create(:application, status: :awaiting_dcf, disability_certification_status: :not_requested, skip_proofs: true)
      create(:application, status: :awaiting_dcf, disability_certification_status: :requested, skip_proofs: true)
      %i[draft rejected archived].each { |status| create(:application, status:, skip_proofs: true) }

      create(:application, :approved, :voucher_fulfillment, skip_proofs: true, created_at: prior_year)
      create(:application, :approved, fulfillment_type: :equipment, training_requested_at: 1.day.ago, skip_proofs: true)
      create(:equipment_need)
      unsent_order = create(:purchase_order, sent_at: nil)
      unsent_app = create(:application, :approved, fulfillment_type: :equipment, skip_proofs: true)
      create_list(:equipment_item, 2, application: unsent_app, purchase_order: unsent_order)
      sent_order = create(:purchase_order)
      sent_app = create(:application, :approved, fulfillment_type: :equipment, skip_proofs: true)
      create_list(:equipment_item, 2, application: sent_app, purchase_order: sent_order)
    end
  end
end
