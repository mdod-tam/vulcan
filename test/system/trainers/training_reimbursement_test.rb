# frozen_string_literal: true

require 'application_system_test_case'

module Trainers
  class TrainingReimbursementTest < ApplicationSystemTestCase
    include TrainingAppointmentInputs
    include IcanconnectTestSupport

    test 'dated trainer terms control trip inputs and confirmed visits calculate actual hours' do
      @admin = create(:admin, first_name: 'Casey', last_name: 'Davis')
      create(:admin, first_name: @admin.first_name, last_name: @admin.last_name)
      trainer = create(:trainer)
      start_icanconnect!
      planned_start = 2.days.from_now.change(hour: 12, min: 0)
      application = approved_deafblind_application(assigned_trainer: trainer)
      _order, unit = icc_order_with_unit(application:)
      visit_record = create(:training_session, :scheduled, trainer:, application:, funding_source: 'icanconnect',
                                                           scheduled_for: planned_start, planned_minutes: 90, created_at: Time.current)
      system_test_sign_in(@admin, bypass_mfa_enrollment: true)
      visit admin_user_path(trainer)
      click_link 'Billing terms'
      within 'section[aria-labelledby="add-billing-terms"]' do
        fill_in 'Effective from', with: planned_start.to_date.iso8601
        select 'Hourly plus mileage', from: 'Billing method'
        fill_in 'Hourly rate or fixed visit fee ($)', with: '100'
        click_button 'Add billing terms'
      end
      assert_text 'Billing terms saved.'
      take_screenshot('trainer-billing-terms-admin', html: true, full: true)
      TrainerBillingTerm.create!(trainer:, effective_on: planned_start.to_date + 1, billing_method: 'inclusive_hourly', labor_rate: 200)
      MileageRate.create!(effective_on: planned_start.to_date, dollars_per_mile: '0.725')

      existing_trip = TrainingTrip.create!(trainer:, service_date: planned_start.to_date, origin: 'Office', destination: 'Community center',
                                           mileage: 4, mileage_rate: '0.725')
      travel_to(planned_start + 2.days) do
        system_test_switch_user(trainer, bypass_mfa_enrollment: true)
        visit trainers_training_session_path(visit_record)
        choose 'complete_provider_choice_self'
        assert_field 'complete_actual_started_at', with: planned_start.to_date.iso8601
        assert_field 'complete_start_time', with: '12:00'
        assert_checked_field 'complete_start_period_pm'
        assert_training_time 'complete_completed_at', (planned_start + 90.minutes).strftime('%Y-%m-%dT%H:%M')
        assert_selector 'output', text: 'Training time: 1.5 hours'
        trip_label = "Link trip ##{existing_trip.id} · Office → Community center"
        assert_select 'complete_trip_choice', with_options: [trip_label]
        choose 'Someone else'
        assert_selector '#complete_provider_id[required]:enabled'
        select "#{@admin.full_name} (Administrator) (#{@admin.id})", from: 'complete_provider_id'
        assert_no_field 'complete_trip_choice'
        choose 'I did'
        assert_no_field 'complete_provider_id'
        select trip_label, from: 'complete_trip_choice'
        fill_in 'complete_completed_at', with: ''
        assert_no_field 'complete_trip_choice'
        assert_selector 'output', text: /Enter the start and end/
        fill_training_time 'complete_completed_at', (planned_start + 90.minutes).strftime('%Y-%m-%dT%H:%M')
        assert_selector "#complete_trip_choice option[value='#{existing_trip.id}']:checked"
        assert_selector '#complete_trip_origin[disabled], fieldset[disabled] #complete_trip_origin', visible: :all
        select 'Log a new trip', from: 'complete_trip_choice'
        assert_field 'complete_trip_mileage', disabled: false
        assert_no_field 'complete_trip_hours'
        assert_selector '#complete_trip_hours[disabled]', visible: :all
        assert_no_selector 'fieldset[data-training-visit-target="mileage"], fieldset[data-training-visit-target="travelTime"]', visible: :all
        fill_training_time 'complete_completed_at', (planned_start + 1.day + 1.hour).strftime('%Y-%m-%dT%H:%M')
        assert_no_field 'complete_trip_choice'
        assert_selector '#complete_trip_mileage[disabled]', visible: :all
        fill_training_time 'complete_completed_at', (planned_start + 1.hour).strftime('%Y-%m-%dT%H:%M')
        select 'Log a new trip', from: 'complete_trip_choice'
        assert_field 'complete_trip_mileage', disabled: false
        assert_selector 'output', text: 'Training time: 1 hour'
        fill_in 'complete_trip_origin', with: 'Office'
        fill_in 'complete_trip_destination', with: 'Library'
        select unit.product.name, from: 'complete_product_trained_on_id'
        check "complete_equipment_item_ids_#{unit.id}"
        fill_in 'complete_constituent_summary', with: 'We practiced using the device.'
        select 'English', from: 'complete_summary_locale'
        assert_selector '#complete_trip_origin[required][aria-required="true"]'
        page.current_window.resize_to(375, 812)
        click_button 'Submit training report'
        assert_selector '#complete-errors:focus'
        find('#complete-errors a[href="#complete_trip_mileage"]').send_keys(:enter)
        assert_selector '#complete_trip_mileage[aria-invalid="true"][aria-describedby]:focus'
        assert_text 'Business miles are required for a new trip'
        assert_field 'complete_trip_origin', with: 'Office'
        assert_field 'complete_constituent_summary', with: 'We practiced using the device.'
        assert page.evaluate_script('document.documentElement.scrollWidth <= window.innerWidth')
        take_screenshot('trainer-confirm-icc-visit-retry', html: true, full: true)
        choose 'Someone else'
        select "#{@admin.full_name} (Administrator) (#{@admin.id})", from: 'complete_provider_id'
        assert_no_field 'complete_trip_choice'
        assert_no_selector '#complete-errors, #complete-trip-mileage-error', visible: :all
        assert_no_selector '#complete_trip_mileage[aria-invalid], #complete_trip_mileage[aria-describedby]', visible: :all
        assert_field 'complete_constituent_summary', with: 'We practiced using the device.'
        assert_selector '#complete_submit:enabled'
        take_screenshot('trainer-provider-change-clears-travel-errors', html: true, full: true)
        choose 'I did'
        select 'Log a new trip', from: 'complete_trip_choice'
        assert_field 'complete_trip_origin', with: 'Office'
        assert_field 'complete_trip_destination', with: 'Library'
        assert_no_text 'Business miles are required for a new trip'
        page.current_window.resize_to(1200, 900)
        fill_in 'complete_trip_mileage', with: '14'
        assert_selector 'output', text: 'Training time: 1 hour'
        click_button 'Submit training report'

        assert_text 'Training report submitted for'
        assert_equal 100, visit_record.reload.actual_service_cost
        assert_equal [unit.id], visit_record.equipment_item_ids
        assert_equal BigDecimal('10.15'), visit_record.training_trip.mileage_cost
        take_screenshot('trainer-confirmed-icc-visit', html: true, full: true)

        system_test_switch_user(@admin, bypass_mfa_enrollment: true)
        visit admin_icanconnect_filing_prep_path(from: planned_start.to_date.iso8601, through: Date.current.iso8601, category: 'travel')
        assert_text "Training trip ##{visit_record.training_trip_id}"
        assert_text 'Invoice or timesheet missing'
        click_link 'Review cost and documents', href: edit_admin_icanconnect_financial_record_path("TrainingTrip:#{visit_record.training_trip_id}")
        assert_link "Training visit ##{visit_record.id}"
        assert_field 'finance_mileage_rate', with: '0.725'
        take_screenshot('admin-icc-trip-evidence', html: true, full: true)

        own_visit = create(:training_session, :completed, trainer: @admin, application:, product_trained_on: unit.product,
                                                          completed_at: Time.current, funding_source: 'icanconnect', funding_service_on: Date.current,
                                                          fixed_visit_fee: 125, vendor_invoice_number: 'VISIT-1')
        own_visit.used_equipment_links.create!(equipment_item: unit)
        own_visit.financial_document.attach(icc_blob)
        filing_path = admin_icanconnect_filing_prep_path(category: 'training', from: Date.current.iso8601, through: Date.current.iso8601)
        visit filing_path
        within('tr', text: "Training session ##{own_visit.id}") do
          assert_selector 'input[type=checkbox][disabled][aria-describedby]'
          assert_text 'Another administrator must mark this cost as filed.'
        end
        take_screenshot('admin-own-icc-visit-filing-restricted', html: true, full: true)

        finance_admin = create(:admin)
        system_test_switch_user(finance_admin, bypass_mfa_enrollment: true)
        visit filing_path
        within('tr', text: "Training session ##{own_visit.id}") do
          check "Select Training session ##{own_visit.id}"
        end
        fill_in 'Filing period', with: Date.current.strftime('%Y-%m')
        fill_in 'External filing reference', with: 'FILED-1'
        accept_confirm { click_button 'Mark selected costs as filed' }
        assert_text 'Selected costs marked filed.'
        assert_equal finance_admin, own_visit.reload.icc_claimed_by
      end
    end
  end
end
