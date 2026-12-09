# frozen_string_literal: true

require 'application_system_test_case'

module Admin
  class EquipmentHandoffsTest < ApplicationSystemTestCase
    test 'last visit warning links staff to the constituent equipment before handoff' do
      admin = create(:admin)
      policy = Policy.find_or_initialize_by(key: 'max_training_sessions')
      policy.update!(value: 1, updated_by: admin)
      trainer = create(:trainer, first_name: 'Riley', last_name: 'Wilson')
      constituent = create(:constituent, first_name: 'Jordan', last_name: 'Reed')
      application = create(:application, :approved, :with_all_proofs, user: constituent, application_date: Date.current,
                                                                      fulfillment_type: :equipment, assigned_trainer: trainer)
      address = ProgramContact.office_shipping_snapshot.symbolize_keys
      ready = create(:equipment_item, **address, application:, product: create(:product, name: 'HumanWare Brailliant BI 40X'),
                                                 shipping_destination: :mat_office, shipped_at: Date.yesterday, tracking_number: 'AT-MAT',
                                                 mat_received_at: 1.hour.ago, trainer_handoff_method: :staff_delivery, handoff_trainer: trainer,
                                                 trainer_handoff_planned_at: 30.minutes.ago)
      incoming = create(:equipment_item, **address, application:, product: create(:product, name: 'Jitterbug Smart4'),
                                                    shipping_destination: :mat_office, shipped_at: Date.yesterday, tracking_number: 'INBOUND',
                                                    handoff_trainer: trainer)
      appointment = create(:training_session, :scheduled, application:, trainer:)
      system_test_sign_in(admin, bypass_mfa_enrollment: true)
      visit admin_equipment_index_path(tab: 'shipped', delivery: 'trainer_handoff', application_id: application.id, anchor: "equipment-item-#{ready.id}")

      within "#equipment-item-#{ready.id}" do
        assert_text 'Last allowed training visit'
        assert_text "Jitterbug Smart4 ##{incoming.id}"
        assert_link 'View all equipment for this constituent', href: admin_application_path(application, anchor: 'equipment')
        assert_text 'Device handoff to trainer'
        assert_text 'Assign this device to a trainer to bring to the constituent and to train them on how to use it. Bring all devices in one visit.'
        assert_unchecked_field 'I confirmed the last allowed training visit has not happened yet.'
        assert_button 'Device was given to trainer'
      end
      take_screenshot('admin-final-training-visit-warning', html: true, full: true)
      page.current_window.resize_to(375, 812)
      assert_no_horizontal_overflow
      take_screenshot('admin-final-training-visit-warning-narrow', html: true, full: true)
      within "#equipment-item-#{ready.id}" do
        check 'I confirmed the last allowed training visit has not happened yet.'
        click_button 'Device was given to trainer'
      end
      assert_text 'Handoff to trainer recorded.'
      assert_predicate ready.reload, :in_trainer_custody?
      assert_equal appointment, application.training_sessions.sole
    ensure
      page.current_window.resize_to(1200, 900)
    end

    test 'staff assign an inbound device from Needs trainer and later hand it off' do
      admin = create(:admin)
      trainer = create(:trainer, first_name: 'Riley', last_name: 'Wilson', email: 'riley@example.test')
      other_trainer = create(:trainer, first_name: 'Sam', last_name: 'Lopez', email: 'sam@example.test')
      inactive_trainer = create(:trainer, first_name: 'Morgan', last_name: 'Lee', status: :inactive)
      application = create(:application, :approved, :with_all_proofs, application_date: Date.current, fulfillment_type: :equipment, assigned_trainer: trainer,
                                                                      user: create(:constituent, first_name: 'Jordan', last_name: 'Reed'))
      product = create(:product, manufacturer: 'HumanWare', model_number: 'Brailliant BI 40X Demo')
      item = create(:equipment_item, **ProgramContact.office_shipping_snapshot.symbolize_keys,
                                    application: application, product: product, shipping_destination: :mat_office,
                                    shipped_at: Date.current, carrier: 'ups', tracking_number: '1Z0123456789012345')
      system_test_sign_in(admin, bypass_mfa_enrollment: true)
      visit admin_equipment_index_path
      within 'nav[aria-label="Equipment sections"]' do
        assert_link '1 Needs trainer'
        take_screenshot('equipment-to-fulfill-summary', html: true, full: true)
        click_link '1 Needs trainer'
      end

      assert_selector 'h1', text: 'Needs trainer'
      within "#equipment-item-#{item.id}" do
        within "section[aria-labelledby='device-arrival-#{item.id}']" do
          assert_text 'In transit to MAT'
          assert_button 'Confirm arrival at MAT'
          assert_link 'Track package'
          assert_no_button 'Assign trainer'
        end
        within "section[aria-labelledby='trainer-handoff-#{item.id}']" do
          assert_button 'Assign trainer', count: 1
          assert_no_button 'Confirm arrival at MAT'
        end
        assert_selector :select, 'Trainer for this device', selected: 'Riley Wilson (riley@example.test)'
        assert_no_selector "option[value='#{inactive_trainer.id}']", visible: :all
        take_screenshot('needs-trainer-in-transit-assign', html: true, full: true)
        page.current_window.resize_to(390, 844)
        assert_no_horizontal_overflow
        take_screenshot('needs-trainer-in-transit-assign-narrow', html: true, full: true)
        page.current_window.resize_to(1200, 800)
        select 'Sam Lopez (sam@example.test)', from: 'Trainer for this device'
        item.update!(serial_number: 'MAT-OFFICE-STALE')
        click_button 'Assign trainer'
        assert_selector :select, 'Trainer for this device', selected: 'Sam Lopez (sam@example.test)'
        assert_nil item.reload.handoff_trainer_id
        take_screenshot('needs-trainer-stale-assignment-retry', html: true, full: true)
        click_button 'Assign trainer'
      end

      within "#equipment-item-#{item.id}" do
        assert_text 'Awaiting arrival at MAT'
        assert_text 'Sam Lopez'
        assert_no_button 'Assign trainer', visible: :all
        assert_no_button 'Save handoff plan'
        find('summary', text: 'Change trainer').click
        assert_button 'Save trainer change', count: 1
        find('summary', text: 'Change trainer').click
        assert_nil item.reload.mat_received_at
        assert_equal other_trainer, item.handoff_trainer
        assert_empty application.training_sessions
        take_screenshot('trainer-assigned-awaiting-mat-receipt', html: true, full: true)
        click_button 'Confirm arrival at MAT'

        assert_text 'Arrived at MAT on'
        assert_text 'How will the trainer get the device?'
        take_screenshot('mat-received-handoff-methods', html: true, full: true)
        choose 'MAT staff will deliver'
        click_button 'Save handoff plan'
        assert_button 'Device was given to trainer'
        assert_no_text 'Record delivery'
        assert_not Notification.exists?(notifiable: application, action: 'equipment_pickup_ready')
        take_screenshot('mat-staff-delivery-planned', html: true, full: true)
        application.update!(assigned_trainer: other_trainer)
        appointment = create(:training_session, :scheduled, application:, trainer: other_trainer)
        click_button 'Device was given to trainer'
        assert_equal appointment, application.training_sessions.sole
      end

      assert_text 'Handoff to trainer recorded.'
      assert_no_selector "#equipment-item-#{item.id}"
      assert_predicate item.reload, :trainer_handed_off_at?
      assert_nil item.delivered_on
      visit admin_applications_path(view: 'pipeline', group: 'equipment')
      within "#application_#{application.id}" do
        assert_link 'View trainer delivery'
        take_screenshot('admin-pipeline-trainer-delivery', html: true, full: true)
        click_link 'View trainer delivery'
      end
      within "#equipment-item-#{item.id}" do
        assert_text 'Handed off to Sam Lopez'
        assert_text 'Training report pending'
        assert_link 'View training appointment', href: trainers_training_session_path(application.training_sessions.sole)
        assert_no_text 'Record delivery'
        take_screenshot('mat-handoff-complete', html: true, full: true)
        find('summary', text: 'Device returned to MAT?').click
        take_screenshot('mat-return-to-office', html: true, full: true)
        confirm_return = 'Confirm the device is back at MAT and clear trainer custody?'
        dismiss_confirm(confirm_return) { click_button 'Record return to MAT' }
        assert_predicate item.reload, :in_trainer_custody?
        accept_confirm(confirm_return) { click_button 'Record return to MAT' }
      end

      assert_selector 'h1', text: 'Needs trainer'
      assert_text 'Return to MAT recorded.'
      assert_nil item.reload.trainer_handed_off_at
      assert_predicate item, :mat_received_at?
      assert_equal other_trainer, application.training_sessions.sole.trainer
    ensure
      page.current_window.resize_to(1200, 800)
    end

    test 'staff reserve MAT stock and confirm setup before marking it ready for pickup' do
      admin = create(:admin)
      trainer = create(:trainer)
      application = create(:application, :approved, :with_all_proofs, application_date: Date.current, **ProgramContact.office_shipping_snapshot.symbolize_keys,
                                                                      fulfillment_type: :equipment, program_disability_groups: ['deaf'], shipping_destination: :mat_office)
      need = create(:equipment_need, application:, product: create(:product, manufacturer: 'Serene Innovations', model_number: 'CL-65'))
      Equipment::StockReceipt.new(actor: admin).existing!(product: need.product, quantity: 1, received_on: Date.current, provenance: 'Verified MAT stock')
      system_test_sign_in(admin, bypass_mfa_enrollment: true)
      visit admin_equipment_index_path(application_id: application.id)
      check "Select #{need.product.name} for #{application.user.full_name}"
      click_button 'Use stock'
      assert_selector 'h1', text: 'Reserve stock for constituents'
      assert_text 'MAT office'
      take_screenshot('mat-stock-reservation-review', html: true, full: true)
      click_button 'Reserve'
      assert_selector 'h1', text: 'Needs trainer'
      assert_text 'Stock reserved at MAT. Assign a trainer to deliver it.'
      item = application.equipment_items.sole
      within "#equipment-item-#{item.id}" do
        assert_text 'Reserved at MAT'
        assert_no_text 'Tracking'
        take_screenshot('needs-trainer-stock-reserved', html: true, full: true)
        select "#{trainer.full_name} (#{trainer.email})", from: 'Trainer for this device'
        click_button 'Assign trainer'

        assert_selector 'input[name="confirm_setup"][required]'
        assert_no_button 'Confirm arrival at MAT'
        assert_nil item.reload.setup_confirmed_at
        check 'Confirm the device is set up for the constituent'
        choose 'Ready for trainer pickup'
        take_screenshot('mat-stock-confirm-setup', html: true, full: true)
        item.update!(serial_number: 'STOCK-UPDATED')
        click_button 'Save handoff plan'
      end

      assert_text 'Equipment changed. Refresh and review your selection.'
      within "#equipment-item-#{item.id}" do
        assert_checked_field 'Ready for trainer pickup'
        assert_unchecked_field 'Confirm the device is set up for the constituent'
        assert_nil item.reload.setup_confirmed_at
        take_screenshot('mat-stock-setup-reconfirmation', html: true, full: true)
        check 'Confirm the device is set up for the constituent'
        click_button 'Save handoff plan'

        assert_button 'Device was given to trainer'
        assert_text 'Ready for trainer pickup'
        assert_predicate item.reload, :setup_confirmed_at?
        assert_nil item.mat_received_at
        take_screenshot('mat-stock-ready-for-pickup', html: true, full: true)
        find('summary', text: 'Edit handoff plan').click
        click_button 'Save handoff plan'
        assert_button 'Device was given to trainer'
        assert_equal 1, Notification.where(notifiable: application, action: 'equipment_pickup_ready').count

        accept_confirm('Cancel this handoff plan? The device will stay at MAT.') { click_button 'Cancel handoff plan' }
        assert_no_button 'Device was given to trainer'
        assert_nil item.reload.trainer_handoff_planned_at
        take_screenshot('mat-stock-handoff-canceled', html: true, full: true)
        choose 'Ready for trainer pickup'
        click_button 'Save handoff plan'
        click_button 'Device was given to trainer'
      end

      assert_text 'Handoff to trainer recorded. The training appointment is ready.'
      visit_session = application.training_sessions.sole
      assert_predicate visit_session, :status_requested?
      assert_equal trainer, visit_session.trainer
      assert_predicate item.reload, :in_trainer_custody?
      assert_nil item.shipped_at
      assert_nil item.tracking_number
      visit edit_admin_icanconnect_financial_record_path("EquipmentItem:#{item.id}")
      assert_text 'Recorded through the completed training report.'
      assert_no_field 'finance_delivered_on'
      take_screenshot('mat-delivery-financial-evidence', html: true, full: true)
    end
  end
end
