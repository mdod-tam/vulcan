# frozen_string_literal: true

require 'application_system_test_case'

module Admin
  class ReportsTest < ApplicationSystemTestCase
    setup do
      @admin = create(:admin)
      system_test_sign_in(@admin, bypass_mfa_enrollment: true)
    end

    test 'admins navigate the separate reports and change periods with native charts' do
      FeatureFlag.disable!(:vouchers_enabled)
      create(:evaluation, :completed)
      create(:training_session, :completed)
      order = create(:purchase_order, vendor_name: 'Harbor Supply', sent_at: 12.days.ago.to_date)
      create(:equipment_item, purchase_order: order, shipped_at: 5.days.ago.to_date,
                              delivered_on: 3.days.ago.to_date, tracking_number: 'REPORTING-TEST')
      create(:equipment_item, purchase_order: order)
      older_year = FiscalYear.current_start_year - 3
      create(:voucher, issued_at: FiscalYear.start_date_for(older_year).beginning_of_day)

      visit admin_reports_path
      assert_chart 'review-backlog'
      assert_selector '#report-title', text: 'Applications'
      assert_selector 'nav[aria-labelledby="report-categories"] a[aria-current="page"]', text: 'Applications'
      page.driver.browser.keyboard.type(:Tab)
      assert_selector 'a.skip-link:focus', text: 'Skip to reports'
      page.driver.browser.keyboard.type(:Enter)
      assert_selector '#main-content:focus'
      within 'section:has(> #review-backlog)' do
        assert_no_selector 'section[aria-labelledby="review-backlog"]'
        assert_selector 'canvas[aria-hidden="true"]'
        find('summary', text: 'View data').execute_script('this.focus()')
        page.driver.browser.keyboard.type(:Enter)
        assert_selector 'details[open] table'
        assert_selector 'th[scope="col"]', text: 'Month'
        assert_selector 'tbody th[scope="row"]'
      end
      select 'Past 3 months', from: 'Period'
      click_button 'Apply report period'
      assert_current_path admin_reports_path(period: 3)
      assert_chart 'review-backlog'
      take_screenshot('admin-reports-applications', full: true)

      report_link 'Evaluations and training'
      assert_chart 'evaluation-appointments-completed-by-month'
      assert_chart 'training-hours-by-trainer'
      click_link 'Reports and scheduling'
      assert_chart 'evaluation-reports-submitted-by-month-and-evaluator'
      click_link 'Devices'
      assert_chart 'products-recommended-by-evaluator'
      take_screenshot('admin-reports-service-devices', full: true)

      report_link 'Equipment orders'
      assert_chart 'units-with-shipment-recorded-by-month'
      assert_chart 'equipment-by-type-heading'
      assert_selector '#equipment-by-type-heading', text: 'Equipment by type'
      assert_button 'Apply equipment period'
      assert_no_selector '#voucher-statistics-heading'

      report_link 'Vendor performance'
      assert_chart 'shipment-volume-versus-speed'
      assert_chart 'ordered-units-by-vendor'
      assert_no_selector '#vendor-activity-heading'
      take_screenshot('admin-reports-vendor-performance', full: true)
      page.current_window.resize_to(390, 844)
      within 'section[aria-labelledby="vendor-shipping-times-heading"]' do
        scroll_area = find('[tabindex="0"]')
        scroll_area.execute_script('this.focus()')
        page.driver.browser.keyboard.type(:Right)
        assert_selector '[tabindex="0"]:focus' do |element|
          element.evaluate_script('this.scrollLeft').positive?
        end
      end
      assert_operator page.evaluate_script('document.documentElement.scrollWidth'), :<=, 390
      take_screenshot('admin-reports-vendor-keyboard-scroll', full: true, html: true)
      page.current_window.resize_to(1200, 800)

      report_link 'MFR reports', heading: 'Managing for Results (MFR)'
      assert_chart 'mat-results-by-fiscal-year'
      assert_no_selector 'section:has(> #mat-results-by-fiscal-year) summary'
      within '#mfr-data' do
        assert_selector 'tbody tr', count: 3
      end
      year = first('#year option').value.to_i - 1
      find(%(#year option[value="#{year}"])).select_option
      click_button 'Apply fiscal year'
      assert_current_path mfr_admin_reports_path(year:)
      assert_chart 'mat-results-by-fiscal-year'
      within '#mfr-data' do
        assert_selector 'tbody tr', count: 4
        assert_text(/Vouchers issued\s+0\s+1/)
      end
      take_screenshot('admin-reports-mfr', full: true)
    ensure
      page.current_window.resize_to(1200, 800)
    end

    test 'voucher totals stay on the equipment and vendor pages when vouchers are enabled' do
      FeatureFlag.enable!(:vouchers_enabled)

      visit evaluation_metrics_admin_reports_path(view: 'devices')
      assert_text 'No results for these dates.', count: 1
      take_screenshot('admin-reports-empty-devices', html: true)

      visit equipment_distribution_admin_reports_path
      assert_selector '#voucher-statistics-heading summary', text: 'Fiscal year voucher totals'
      assert_no_selector '#vendor-activity-heading'

      report_link 'Vendor performance'
      assert_selector '#vendor-activity-heading summary', text: 'Voucher vendor activity'
    end

    test 'admins open draft progress and see outstanding services on the appointments report' do
      create(:application, status: :draft, last_visited_step: 'step_1')

      visit admin_reports_path
      report_link 'Draft progress'
      assert_current_path admin_application_analytics_pain_points_path, ignore_query: true
      assert_selector 'nav[aria-labelledby="report-categories"] a[aria-current="page"]', text: 'Draft progress'
      assert_selector 'th[scope="col"]', text: /Last field/i
      take_screenshot('admin-reports-draft-progress', html: true)

      visit evaluation_metrics_admin_reports_path(period: 12, view: 'appointments')
      assert_selector '#outstanding-services-heading', text: 'Outstanding services'
      assert_no_text 'Training session limits'
      take_screenshot('admin-reports-outstanding-services', html: true)
      page.current_window.resize_to(390, 844)
      assert_operator page.evaluate_script('document.documentElement.scrollWidth'), :<=, 390
      assert_selector 'nav[aria-labelledby="report-categories"] a', count: 6
      take_screenshot('admin-reports-outstanding-services-mobile', html: true)
    ensure
      page.current_window.resize_to(1200, 800)
    end

    test 'admins see training limits, filter by trainer, and open the training section' do
      Policy.find_or_initialize_by(key: 'max_training_sessions').update!(value: 3, updated_by: @admin)
      trainer = create(:trainer, first_name: 'Sam', last_name: 'Chen')
      other_trainer = create(:trainer, first_name: 'Lee', last_name: 'Park')
      constituent = create(:constituent, first_name: 'Morgan', last_name: 'Bell')
      other_constituent = create(:constituent, first_name: 'Jordan', last_name: 'Ellis')
      application = create(:application, :approved, :with_all_proofs,
                           application_date: Date.current, user: constituent, assigned_trainer: trainer)
      other_application = create(:application, :approved, :with_all_proofs,
                                 application_date: Date.current, user: other_constituent, assigned_trainer: other_trainer)
      create(:training_session, :completed, application:, trainer:)
      create_list(:training_session, 3, :completed, application: other_application, trainer: other_trainer)

      visit admin_dashboard_path
      click_link 'View trainings dashboard'

      find_by_id('training-limit-heading').scroll_to(:center)
      within '#training-limit' do
        assert_selector 'h2', text: 'Training session limits'
        assert_selector 'tr', text: /Morgan Bell.*2 sessions left/m
        assert_selector 'tr', text: /Jordan Ellis.*At limit/m
      end
      take_screenshot('admin-training-limits-dashboard', html: true)

      within '#training-limit' do
        select 'Sam Chen', from: 'Trainer'
        click_button 'Apply trainer filter'
      end

      within '#training-limit' do
        assert_no_link 'Jordan Ellis'
        assert_link 'Morgan Bell'
        assert_field 'Trainer', with: trainer.id.to_s
      end
      take_screenshot('admin-training-limit-filtered', html: true)

      page.current_window.resize_to(390, 844)
      assert_operator page.evaluate_script('document.documentElement.scrollWidth'), :<=, 390
      take_screenshot('admin-training-limits-mobile', html: true, full: true)

      training_path = admin_application_path(application, anchor: 'admin-training-heading')
      within('#training-limit') { click_link 'Morgan Bell', href: training_path }
      assert_current_path admin_application_path(application)
      assert_equal 'admin-training-heading', URI.parse(page.current_url).fragment
      assert_selector '#admin-training-heading', text: 'Training'
    ensure
      page.current_window.resize_to(1200, 800)
    end

    private

    def report_link(label, heading: label)
      within('nav[aria-labelledby="report-categories"]') { click_link label }
      assert_selector '#report-title', text: heading
    end

    def assert_chart(heading_id)
      assert_selector "section:has(h3##{heading_id}) canvas[width][height]"
    end
  end
end
