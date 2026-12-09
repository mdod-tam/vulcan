# frozen_string_literal: true

require 'application_system_test_case'

module Admin
  class TrainingFundingTest < ApplicationSystemTestCase
    include IcanconnectTestSupport

    setup do
      start_icanconnect!
      ensure_system_audit_actor!
      @admin = create(:admin)
      FeatureFlag.disable!(:vouchers_enabled)
      system_test_sign_in(@admin, bypass_mfa_enrollment: true)
    end

    test 'admin chooses training funding with both balances and filters delivered equipment and completed training' do
      Policy.set('max_icc_training_sessions', 10)
      Policy.find_or_initialize_by(key: 'max_training_sessions').update!(value: 3, updated_by: @admin)
      application = approved_deafblind_application(application_date: Date.current)
      trainer = create(:trainer, first_name: 'Riley', last_name: 'Wilson', email: 'riley@example.test')
      create(:training_session, :completed, application:, trainer:)
      _, unit = icc_order_with_unit(application:)
      _, undelivered = icc_order_with_unit(application:)
      undelivered.update!(delivered_on: nil)
      completed = create(:training_session, :completed, application:, trainer:, funding_source: 'icanconnect',
                                                        completed_at: Time.current, created_at: 1.day.ago, funding_service_on: Date.current)
      request = Applications::TrainingRequestService.new(application:, current_user: application.user).call
      assert_predicate request, :success?
      visit trainers_dashboard_path(anchor: 'needs-trainer-section')
      within "#training-request-#{application.id}" do
        assert_text '2 of 3 sessions left'
        assert_text '9 of 10 sessions left'
        assert_field 'Funding source'
        take_screenshot('icc-training-dashboard-assignment', html: true, full: true)
      end

      visit admin_application_path(application, anchor: 'admin-training-heading')
      within '[data-testid="trainer-assignment-form"]' do
        assert_text '2 of 3 sessions left'
        assert_text '9 of 10 sessions left'
        select 'Riley Wilson (riley@example.test)', from: 'Trainer'
        select 'iCanConnect', from: 'Funding source'
        take_screenshot('icc-assign-trainer-balances', html: true, full: true)
        page.current_window.resize_to(390, 844)
        find_field('Funding source').scroll_to(:center)
        assert_no_horizontal_overflow
        take_screenshot('icc-assign-trainer-balances-mobile', html: true, full: true)
        page.current_window.resize_to(1200, 900)
        click_button 'Assign Trainer'
      end
      assert_text 'Uses the open appointment'
      appointment = application.active_training_session
      assert_equal 'icanconnect', appointment.funding_source
      assert_text '8 of 10 sessions left'
      visit admin_icanconnect_filing_prep_path
      select 'Equipment and training', from: 'Category'
      click_button 'Review period'
      assert_selector "input[aria-label='Select Training session ##{appointment.id}']"
      assert_selector "input[aria-label='Select Device ##{undelivered.id}']"
      check 'Only delivered equipment and completed training'
      click_button 'Review period'
      assert_selector "input[aria-label='Select Training session ##{completed.id}']"
      assert_selector "input[aria-label='Select Device ##{unit.id}']"
      assert_no_selector "input[aria-label='Select Training session ##{appointment.id}']"
      assert_no_selector "input[aria-label='Select Device ##{undelivered.id}']"
      assert_link 'Download filing worksheet (CSV)', href: /category=equipment_and_training.*delivered_or_completed=1/
      find_by_id('icc-review-period-heading').scroll_to(:top)
      take_screenshot('icc-filing-delivered-and-completed', html: true)
    ensure
      page.current_window.resize_to(1200, 900)
    end

    test 'handoff opens an appointment with the selected funding and subsequent devices reuse it' do
      Policy.set('max_icc_training_sessions', 1)
      application = approved_deafblind_application(application_date: Date.current)
      trainer = create(:trainer, first_name: 'Riley', last_name: 'Wilson')
      items = create_list(:equipment_item, 2, **ProgramContact.office_shipping_snapshot.symbolize_keys,
                                             application:, shipping_destination: :mat_office, shipped_at: Date.yesterday,
                                             tracking_number: 'AT-MAT', mat_received_at: 1.hour.ago,
                                             trainer_handoff_method: :staff_delivery, handoff_trainer: trainer,
                                             trainer_handoff_planned_at: 30.minutes.ago)
      visit admin_equipment_index_path(tab: 'shipped', delivery: 'trainer_handoff', application_id: application.id,
                                       anchor: "equipment-item-#{items.first.id}")
      within "#equipment-item-#{items.first.id}" do
        assert_text '1 of 1 session left'
        select 'iCanConnect', from: 'Training funding source'
        find_field('Training funding source').scroll_to(:center)
        take_screenshot('icc-equipment-handoff-funding', html: true, full: true)
        click_button 'Device was given to trainer'
      end
      assert_text 'Handoff to trainer recorded.'
      assert_equal 'icanconnect', application.training_sessions.sole.funding_source
      within "#equipment-item-#{items.last.id}" do
        assert_text 'Uses the open appointment'
        assert_text '0 of 1 session left'
        assert_no_field 'Training funding source'
        assert_selector 'input[name="funding_source"][value="icanconnect"]', visible: :all
        find_button('Device was given to trainer').scroll_to(:center)
        take_screenshot('icc-equipment-handoff-reuses-appointment', html: true, full: true)
        click_button 'Device was given to trainer'
      end
      assert_text 'Handoff to trainer recorded.'
      assert_equal 'icanconnect', application.training_sessions.sole.funding_source
      items.each { |item| assert_predicate item.reload, :in_trainer_custody? }
    end

    test 'an admin can set and change the ICC training limit beside MAT' do
      mat_limit = Policy.max_training_sessions
      visit admin_policies_path(anchor: 'training-limits')
      within '#training-limits' do
        assert_field 'MAT sessions per application', with: mat_limit.to_s
        assert_text 'No iCanConnect limit is set.'
        fill_in 'iCanConnect sessions per application', with: '10'
        click_button 'Save iCanConnect limit'
        assert_field 'iCanConnect sessions per application', with: '10'
        assert_no_text 'No iCanConnect limit is set.'
        find_by_id('training-limits-title').scroll_to(:center)
        take_screenshot('icc-training-limit-policy', html: true, full: true)
        fill_in 'iCanConnect sessions per application', with: '12'
        click_button 'Save iCanConnect limit'
        assert_field 'iCanConnect sessions per application', with: '12'
      end
      assert_equal 12, Policy.max_icc_training_sessions
      assert_equal mat_limit, Policy.max_training_sessions
    end
  end
end
