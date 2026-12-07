# frozen_string_literal: true

require 'application_system_test_case'

module Trainers
  class EquipmentDeliveriesTest < ApplicationSystemTestCase
    test 'trainer schedules a delivery and records it in the existing training report' do
      trainer = create(:trainer, first_name: 'Riley', last_name: 'Wilson')
      constituent = create(:constituent, first_name: 'Jordan', last_name: 'Reed', email: 'jordan.reed@example.test')
      application = create(:application, :approved, :with_all_proofs, application_date: Date.current, user: constituent)
      product = create(:product, name: 'HumanWare Brailliant BI 40X')
      item = create(:equipment_item, **ProgramContact.office_shipping_snapshot.symbolize_keys,
                                    application:, product:, shipping_destination: :mat_office, fulfillment_source: :existing_stock, purchase_order: nil,
                                    intake_provenance: 'Verified MAT stock', stock_received_on: Date.yesterday, stock_allocated_at: 1.day.ago,
                                    setup_confirmed_at: 1.day.ago,
                                    trainer_handoff_method: :pickup, handoff_trainer: trainer, trainer_handoff_planned_at: 1.day.ago)
      travel_to(1.hour.ago) do
        Equipment::OfficeHandoff.new(item:, actor: create(:admin)).complete!(expected_version: item.lock_version)
      end
      incoming = create(:equipment_item, **ProgramContact.office_shipping_snapshot.symbolize_keys,
                                        application:, product: create(:product, name: 'Jitterbug Smart4'), shipping_destination: :mat_office,
                                        shipped_at: Date.yesterday, tracking_number: 'IN-TRANSIT', handoff_trainer: trainer)
      received = create(:equipment_item, application:, product: create(:product, name: 'Clarity XLC8'),
                                         shipped_at: 2.days.ago.to_date, tracking_number: 'RECEIVED', delivered_on: Date.yesterday)
      fiscal_year = FiscalYear.current_start_year
      units_before = Reports::MfrReport.new(fiscal_year).counts(fiscal_year).last
      visit_session = application.training_sessions.sole
      system_test_sign_in(trainer, bypass_mfa_enrollment: true)
      visit trainers_dashboard_path
      assert_link 'Equipment to deliver (1)'
      take_screenshot('trainer-dashboard-equipment-count', html: true, full: true)
      page.current_window.resize_to(375, 812)

      click_link 'Equipment to deliver (1)'
      assert_current_path trainers_equipment_deliveries_path
      assert_text 'Handed to you by MAT'
      assert_text constituent.full_name
      assert_text 'Your next steps'
      assert_text 'Review the device list before scheduling or confirming the visit.'
      assert_text 'For a combined delivery, wait until you have all the devices before the training visit.'
      assert_no_text 'Tracking'
      assert_no_button 'Mark delivered'
      assert_no_horizontal_overflow
      take_screenshot('trainer-equipment-delivery-worklist-narrow', html: true, full: true)
      page.current_window.resize_to(1200, 900)
      take_screenshot('trainer-equipment-delivery-worklist', html: true, full: true)

      click_link 'Schedule training'
      assert_current_path trainers_training_session_path(visit_session)
      within 'section[aria-labelledby="training-delivery-plan-heading"]' do
        assert_text "HumanWare Brailliant BI 40X ##{item.id} · Equipment with you"
        assert_text "Jitterbug Smart4 ##{incoming.id} · In transit to MAT"
        assert_no_text received.product.name
      end
      fill_in 'schedule_scheduled_for', with: 1.day.from_now.strftime('%Y-%m-%dT%H:%M')
      fill_in 'schedule_location', with: 'Constituent home'
      take_screenshot('trainer-delivery-schedule-training', html: true, full: true)
      click_button 'Schedule appointment'

      assert_text 'Training session scheduled successfully.'
      assert_predicate visit_session.reload, :status_scheduled?
      visit trainers_equipment_deliveries_path
      assert_text 'Review the device list before scheduling or confirming the visit.'
      take_screenshot('trainer-equipment-delivery-visit-scheduled', html: true, full: true)
      click_link 'Open training appointment'
      select 'Complete training', from: 'training-outcome'
      assert_selector 'label[for=complete_product_trained_on_id]', text: 'Device trained on'
      assert_selector 'select#complete_product_trained_on_id:not([multiple])'
      assert_selector 'legend', text: 'Equipment delivered at this visit'
      assert_no_text 'Select which device(s) your training covered.'
      assert_no_text 'Confirm only devices you had by the end of this visit.'
      assert_selector 'legend', text: 'Devices used in training'
      assert_text 'Choose the devices used in this session.'
      assert_field 'complete_product_trained_on_id', with: product.id.to_s
      assert_selector "input[name='equipment_item_ids[]'][value='#{received.id}']"
      assert_no_selector "input[name='equipment_item_ids[]'][value='#{incoming.id}']", visible: :all
      assert_no_selector "input[name='delivered_equipment_item_ids[]'][value='#{incoming.id}']", visible: :all
      fill_in 'complete_completed_at', with: 5.minutes.ago.strftime('%Y-%m-%dT%H:%M')
      fill_in 'complete_duration_hours', with: '1'
      fill_in 'complete_constituent_summary', with: 'We practised the braille display controls together.'
      select 'English', from: 'complete_summary_locale'
      click_button 'Save completed report'

      assert_selector '[data-testid="flash-alert"]', text: 'Invalid action! Deliver the device before completing the training session!'
      assert_field 'complete_constituent_summary', with: 'We practised the braille display controls together.'
      assert_predicate visit_session.reload, :status_scheduled?
      assert_nil item.reload.delivered_on
      take_screenshot('trainer-delivery-required-before-completion', html: true, full: true)
      check "Delivered #{product.name} (##{item.id})"
      take_screenshot('trainer-delivery-training-report', html: true, full: true)
      click_button 'Save completed report'

      assert_text 'Training session completed successfully.'
      assert_equal Date.current, item.reload.delivered_on
      assert_nil item.shipped_at
      assert_nil item.tracking_number
      assert_not EquipmentItem.reserved_stock.exists?(item.id)
      assert_equal [1, units_before + 1], Reports::MfrReport.new(fiscal_year).counts(fiscal_year).last(2)
      assert_equal [item], visit_session.reload.equipment_items.to_a
      assert_nil incoming.reload.delivered_on
      visit trainers_equipment_deliveries_path
      assert_text 'You have no equipment awaiting delivery to a constituent.'
      take_screenshot('trainer-equipment-delivery-finished', html: true, full: true)
    ensure
      page.current_window.resize_to(1200, 900)
    end
  end
end
