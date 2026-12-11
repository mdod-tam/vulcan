# frozen_string_literal: true

require 'application_system_test_case'

module Trainers
  class TrainingReimbursementTest < ApplicationSystemTestCase
    include IcanconnectTestSupport

    test 'dated trainer terms control trip inputs and confirmed visits calculate actual hours' do
      @admin = create(:admin)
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

      travel_to(planned_start + 2.days) do
        system_test_switch_user(trainer, bypass_mfa_enrollment: true)
        visit trainers_training_session_path(visit_record)
        select 'Complete training', from: 'training-outcome'
        assert_field 'complete_actual_started_at', with: planned_start.strftime('%Y-%m-%dT%H:%M')
        assert_field 'complete_completed_at', with: (planned_start + 90.minutes).strftime('%Y-%m-%dT%H:%M')
        assert_selector 'output', text: '1.5'
        select 'Log a new trip', from: 'complete_trip_choice'
        assert_field 'complete_trip_mileage'
        assert_no_field 'complete_trip_hours'
        fill_in 'complete_completed_at', with: (planned_start + 1.day + 1.hour).strftime('%Y-%m-%dT%H:%M')
        assert_no_field 'complete_trip_choice'
        fill_in 'complete_completed_at', with: (planned_start + 1.hour).strftime('%Y-%m-%dT%H:%M')
        select 'Log a new trip', from: 'complete_trip_choice'
        assert_selector 'output', text: /^1$/
        fill_in 'complete_trip_origin', with: 'Office'
        fill_in 'complete_trip_destination', with: 'Library'
        fill_in 'complete_trip_mileage', with: '12'
        select unit.product.name, from: 'complete_product_trained_on_id'
        check "complete_equipment_item_ids_#{unit.id}"
        fill_in 'complete_constituent_summary', with: 'We practiced using the device.'
        select 'English', from: 'complete_summary_locale'
        fill_in 'complete_actual_started_at', with: (planned_start + 70.minutes).strftime('%Y-%m-%dT%H:%M')
        click_button 'Confirm visit'
        assert_text 'must be earlier than the visit end'
        assert_field 'complete_trip_origin', with: 'Office'
        assert_field 'complete_trip_mileage', with: '12'
        take_screenshot('trainer-confirm-icc-visit-retry', html: true, full: true)
        fill_in 'complete_actual_started_at', with: planned_start.strftime('%Y-%m-%dT%H:%M')
        fill_in 'complete_trip_mileage', with: '14'
        assert_selector 'output', text: /^1$/
        take_screenshot('trainer-confirm-icc-visit', html: true, full: true)
        click_button 'Confirm visit'

        assert_text 'Training session completed successfully.'
        assert_equal 100, visit_record.reload.actual_service_cost
        assert_equal [unit.id], visit_record.equipment_item_ids
        assert_equal BigDecimal('10.15'), visit_record.training_trip.mileage_cost

        system_test_switch_user(@admin, bypass_mfa_enrollment: true)
        visit admin_icanconnect_filing_prep_path(from: planned_start.to_date.iso8601, through: Date.current.iso8601, category: 'travel')
        assert_text "Training trip ##{visit_record.training_trip_id}"
        assert_text 'Invoice or timesheet missing'
        click_link 'Review cost and documents'
        assert_link "Training visit ##{visit_record.id}"
        assert_field 'finance_mileage_rate', with: '0.725'
        take_screenshot('admin-icc-trip-evidence', html: true, full: true)
      end
    end
  end
end
