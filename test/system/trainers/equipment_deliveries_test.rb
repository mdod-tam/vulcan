# frozen_string_literal: true

require 'application_system_test_case'

module Trainers
  class EquipmentDeliveriesTest < ApplicationSystemTestCase
    include TrainingAppointmentInputs

    test 'trainer schedules a delivery and records it in the existing training report' do
      trainer = create(:trainer, first_name: 'Riley', last_name: 'Wilson')
      constituent = create(:constituent, first_name: 'Jordan', last_name: 'Reed', email: 'jordan.reed@example.test')
      application = create(:application, :approved, :with_all_proofs, application_date: Date.current, user: constituent)
      product = create(:product, name: 'HumanWare Brailliant BI 40X')
      demonstration_model = create(:product, name: 'Braille display demonstration model')
      item = create(:equipment_item, **ProgramContact.office_shipping_snapshot.symbolize_keys,
                                    application:, product:, shipping_destination: :mat_office, fulfillment_source: :existing_stock, purchase_order: nil,
                                    intake_provenance: 'Verified MAT stock', stock_received_on: Date.yesterday, stock_allocated_at: 1.day.ago,
                                    setup_confirmed_at: 1.day.ago,
                                    trainer_handoff_method: :pickup, handoff_trainer: trainer, trainer_handoff_planned_at: 1.day.ago)
      travel_to(1.hour.ago) do
        Equipment::OfficeHandoff.new(item:, actor: create(:admin)).complete!(expected_version: item.lock_version, funding_source: 'mat')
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
      assert_selector '#equipment-to-deliver:focus'
      assert_text 'Handed to you by MAT'
      assert_text constituent.full_name
      assert_text 'Your next steps'
      assert_text 'Review the device list before scheduling or confirming the visit.'
      assert_text 'For a combined visit, wait until you have all the devices.'
      assert_no_text 'Tracking'
      assert_no_button 'Mark delivered'
      assert_no_horizontal_overflow
      take_screenshot('trainer-equipment-delivery-worklist-narrow', html: true, full: true)
      page.current_window.resize_to(1200, 900)
      take_screenshot('trainer-equipment-delivery-worklist', html: true, full: true)

      click_link 'Schedule training'
      assert_current_path trainers_training_session_path(visit_session)
      assert_selector 'section[aria-labelledby="training-delivery-plan-heading"] + #session-actions'
      assert_text 'For a combined visit, wait until you have all the devices.'
      within 'section[aria-labelledby="training-delivery-plan-heading"]' do
        assert_text "HumanWare Brailliant BI 40X ##{item.id} · Equipment with you"
        assert_text "Jitterbug Smart4 ##{incoming.id} · In transit to MAT"
        assert_no_text received.product.name
      end
      fill_training_time 'schedule_scheduled_for', 1.day.from_now.strftime('%Y-%m-%dT%H:%M')
      fill_in 'schedule_location', with: 'Constituent home'
      take_screenshot('trainer-delivery-schedule-training', html: true, full: true)
      click_button 'Schedule training'

      assert_text 'Training scheduled for'
      assert_predicate visit_session.reload, :status_scheduled?
      visit trainers_equipment_deliveries_path
      assert_text 'Review the device list before scheduling or confirming the visit.'
      take_screenshot('trainer-equipment-delivery-visit-scheduled', html: true, full: true)
      click_link 'Open training appointment'
      choose 'complete_provider_choice_self'
      assert_selector 'label[for=complete_product_trained_on_id]', text: 'Device used for training'
      assert_selector 'select#complete_product_trained_on_id:not([multiple])'
      assert_no_text 'For a combined visit, wait until you have all the devices.'
      assert_selector 'legend', text: 'Devices delivered at this visit'
      assert_no_text 'Select which device(s) your training covered.'
      assert_no_text 'Confirm only devices you had by the end of this visit.'
      assert_selector 'legend', text: 'Devices used in training'
      assert_text 'If you delivered and used a device, select it in both lists.'
      assert_field 'complete_product_trained_on_id', with: product.id.to_s
      assert_selector "input[name='equipment_item_ids[]'][value='#{received.id}'][disabled]"
      assert_text 'Already with the constituent'
      assert_text 'Enter the visit date and time to see which devices you can select.'
      assert_no_selector "input[name='equipment_item_ids[]'][value='#{incoming.id}']", visible: :all
      assert_no_selector "input[name='delivered_equipment_item_ids[]'][value='#{incoming.id}']", visible: :all
      delivery_id = "complete_delivered_equipment_item_ids_#{item.id}"
      use_id = "complete_equipment_item_ids_#{received.id}"
      fill_training_time 'complete_completed_at', 2.days.ago.strftime('%Y-%m-%dT%H:%M')
      assert_selector "##{use_id}-status", text: /Arrived after this visit/
      assert_selector "##{delivery_id}[disabled]"

      fill_training_time 'complete_completed_at', 5.minutes.ago.strftime('%Y-%m-%dT%H:%M')
      assert_selector "##{delivery_id}:not(:disabled)"
      assert_selector "##{use_id}:not(:disabled)"
      assert_no_text 'Arrived after this visit'
      find_by_id('complete_product_trained_on_id').send_keys(:tab)
      assert_selector "##{delivery_id}:focus-visible"

      select demonstration_model.name, from: 'complete_product_trained_on_id'
      fill_in 'complete_duration_hours', with: '1'
      fill_in 'complete_constituent_summary', with: 'We practised with the demonstration model.'
      select 'English', from: 'complete_summary_locale'
      click_button 'Submit training report'

      assert_selector '#complete-errors[role=alert]:focus', text: 'Confirm delivery for every device you had for this visit.'
      assert_selector '#complete-delivered-devices[aria-invalid=true][aria-describedby="complete-delivered-equipment-item-ids-error"]'
      assert_field 'complete_constituent_summary', with: 'We practised with the demonstration model.'
      assert_field 'complete_product_trained_on_id', with: demonstration_model.id.to_s
      assert_predicate visit_session.reload, :status_scheduled?
      assert_nil item.reload.delivered_on
      take_screenshot('trainer-delivery-required-before-completion', html: true, full: true)
      keyboard = page.driver.browser.keyboard
      keyboard.type(:tab)
      assert_selector '#complete-errors a[href="#complete-delivered-devices"]:focus-visible'
      keyboard.type(:enter)
      assert_selector '#complete-delivered-devices:focus'
      keyboard.type(:tab)
      assert_selector "##{delivery_id}:focus-visible"
      keyboard.type(:space)
      assert_field delivery_id, checked: true
      take_screenshot('trainer-delivery-training-report', html: true, full: true)
      page.current_window.resize_to(390, 844)
      assert_no_horizontal_overflow
      take_screenshot('trainer-delivery-training-report-narrow', html: true, full: true)
      page.current_window.resize_to(1200, 900)
      click_button 'Submit training report'

      assert_text 'Training report submitted for'
      assert_equal Date.current, item.reload.delivered_on
      assert_nil item.shipped_at
      assert_nil item.tracking_number
      assert_not EquipmentItem.reserved_stock.exists?(item.id)
      assert_equal [1, units_before + 1], Reports::MfrReport.new(fiscal_year).counts(fiscal_year).last(2)
      assert_equal demonstration_model, visit_session.reload.product_trained_on
      assert_empty visit_session.equipment_items
      assert_equal item.id, visit_session.training_session_equipment_items.delivered_during_visit.sole.equipment_item_id
      assert_nil incoming.reload.delivered_on
      visit trainers_equipment_deliveries_path
      assert_text 'You have no equipment awaiting delivery to a constituent.'
      take_screenshot('trainer-equipment-delivery-finished', html: true, full: true)
    ensure
      page.current_window.resize_to(1200, 900)
    end
  end
end
