# frozen_string_literal: true

require 'test_helper'

module Admin
  class EquipmentHandoffsControllerTest < ActionDispatch::IntegrationTest
    setup do
      @admin = create(:admin)
      @trainer = create(:trainer)
      @application = create(:application, :approved, :with_all_proofs, assigned_trainer: @trainer, application_date: Date.current,
                                                                       fulfillment_type: :equipment, program_disability_groups: ['deaf'])
      sign_in_for_integration_test(@admin, bypass_mfa_enrollment: true)
    end

    test 'the last open appointment requires confirmation that the visit is ahead' do
      Policy.find_or_initialize_by(key: 'max_training_sessions').update!(value: 1, updated_by: @admin)
      visit = create(:training_session, :scheduled, application: @application, trainer: @trainer)
      item = device_at_mat

      [nil, visit.id + 1].each do |confirmation|
        complete_handoff(item, upcoming_visit_id: confirmation)
        assert_response :see_other
        assert_match(/Confirm that the last allowed training visit/, flash[:alert])
        assert_nil item.reload.trainer_handed_off_at
      end

      complete_handoff(item, upcoming_visit_id: visit.id, funding_source: nil)
      assert_response :see_other
      assert_predicate item.reload, :in_trainer_custody?
      assert_equal visit, @application.training_sessions.sole
    end

    test 'creating a training appointment during handoff requires an explicit funding source' do
      item = device_at_mat

      complete_handoff(item, funding_source: nil)
      assert_response :see_other
      assert_match(/Choose MAT or iCanConnect funding/, flash[:alert])
      assert_nil item.reload.trainer_handed_off_at
      assert_empty @application.training_sessions

      complete_handoff(item, funding_source: 'mat')
      assert_response :see_other
      assert_predicate item.reload, :in_trainer_custody?
      assert_equal 'mat', @application.training_sessions.sole.funding_source
    end

    test 'an overdue appointment blocks handoff even if staff affirm the visit is ahead' do
      visit = travel_to(2.hours.ago) do
        create(:training_session, :scheduled, application: @application, trainer: @trainer, scheduled_for: 1.hour.from_now)
      end
      item = device_at_mat

      complete_handoff(item, upcoming_visit_id: visit.id)
      assert_response :see_other
      assert_match(/Record the outcome of the past training appointment/, flash[:alert])
      assert_nil item.reload.trainer_handed_off_at
      assert_predicate visit.reload, :status_scheduled?
      assert_equal visit, @application.training_sessions.sole
    end

    test 'canceling a plan invalidates the pickup notice and lets staff swap or release reserved stock' do
      item = stock_at_mat
      replacement = Equipment::StockReceipt.new(actor: @admin).existing!(
        product: item.product, quantity: 1, received_on: Date.current, provenance: 'Replacement unit'
      ).sole
      Equipment::OfficeHandoff.new(item:, actor: @admin).plan!(method: 'pickup', expected_version: item.lock_version, confirm_setup: true)
      notice = Notification.find_by!(notifiable: @application, recipient: @trainer, action: 'equipment_pickup_ready')
      assert_includes Equipment::OfficeHandoff.pickups_for(@trainer), item
      assert_includes decoded_text_part(EquipmentShipmentMailer.pickup_ready(@application, notice).message), ProgramContact.office_address

      patch cancel_plan_admin_equipment_item_handoff_path(item), params: { expected_version: item.lock_version }

      assert_response :see_other
      assert_match(/Handoff plan canceled/, flash[:notice])
      assert_equal @trainer, item.reload.handoff_trainer
      assert_nil item.trainer_handoff_planned_at
      assert_nil item.trainer_handoff_method
      assert_nil item.trainer_handed_off_at
      assert_equal @admin, item.events.find_by!(action: 'equipment_handoff_plan_canceled').user
      assert_not_includes Equipment::OfficeHandoff.pickups_for(@trainer), item
      assert_equal 'Equipment pickup is no longer pending.', notice.message(@trainer)
      assert_raises(ApplicationMailer::DeliverySkipped) { EquipmentShipmentMailer.pickup_ready(@application, notice).message }

      allocator = Equipment::StockAllocation.new(actor: @admin)
      allocator.swap!(item:, replacement_id: replacement.id, expected_version: item.lock_version,
                      replacement_version: replacement.lock_version, reason: 'Replace a damaged unit')
      assert_equal @application, replacement.reload.application
      assert_nil item.reload.application
      allocator.release!(item: replacement, expected_version: replacement.lock_version, reason: 'Release the replacement reservation')
      assert_nil replacement.reload.application
    end

    test 'correcting the setup retires the old plan until staff confirm the new setup' do
      item = stock_at_mat
      handoff = Equipment::OfficeHandoff.new(item:, actor: @admin)
      handoff.plan!(method: 'pickup', expected_version: item.lock_version, confirm_setup: true)
      notice = Notification.find_by!(notifiable: @application, recipient: @trainer, action: 'equipment_pickup_ready')
      conflict = assert_raises(ActiveRecord::StatementInvalid) do
        item.transaction(requires_new: true) { item.update!(setup_confirmed_at: nil) }
      end
      assert_includes conflict.message, 'equipment_mat_trainer_handoff'
      item.reload

      correct_setup(item, 'speech')

      assert_response :see_other
      assert_equal 'speech', item.reload.disability_setup_group
      assert_nil item.setup_confirmed_at
      assert_nil item.trainer_handoff_method
      assert_nil item.trainer_handoff_planned_at
      assert_equal @trainer, item.handoff_trainer
      correction = item.events.find_by!(action: 'equipment_item_corrected')
      assert_equal @admin, correction.user
      assert_equal ['[withheld]', '[withheld]'], correction.field_change_pairs.fetch('disability_setup_group')
      assert_equal ['pickup', nil], correction.field_change_pairs.fetch('trainer_handoff_method')
      %w[setup_confirmed_at trainer_handoff_planned_at].each do |field|
        before, after = correction.field_change_pairs.fetch(field)
        assert before.present?
        assert_nil after
      end
      assert_equal 'Equipment pickup is no longer pending.', notice.message(@trainer)

      complete_handoff(item)
      assert_match(/Confirm the device is set up/, flash[:alert])
      assert_nil item.reload.trainer_handed_off_at
      assert_empty @application.training_sessions
      error = assert_raises(Equipment::Conflict) { handoff.plan!(method: 'staff_delivery', expected_version: item.lock_version) }
      assert_match(/Confirm the device is set up/, error.message)

      handoff.plan!(method: 'staff_delivery', expected_version: item.lock_version, confirm_setup: true)
      complete_handoff(item)
      assert_predicate item.reload, :in_trainer_custody?

      custody = item.attributes.slice('trainer_handed_off_at', 'setup_confirmed_at', 'trainer_handoff_planned_at', 'trainer_handoff_method')
      correct_setup(item, 'deaf')
      assert_response :see_other
      assert_equal custody, item.reload.attributes.slice(*custody.keys)

      patch record_return_admin_equipment_item_handoff_path(item), params: { expected_version: item.lock_version }
      assert_response :see_other
      assert_nil item.reload.setup_confirmed_at
      assert_nil item.trainer_handed_off_at
      returned = item.events.find_by!(action: 'equipment_trainer_returned_to_mat')
      %w[setup_confirmed_at trainer_handed_off_at].each do |field|
        before, after = returned.field_change_pairs.fetch(field)
        assert before.present?
        assert_nil after
      end
    end

    test 'canceling a plan after the trainer takes custody leaves custody intact' do
      item = device_at_mat
      complete_handoff(item)
      assert_predicate item.reload, :in_trainer_custody?

      patch cancel_plan_admin_equipment_item_handoff_path(item), params: { expected_version: item.lock_version }

      assert_response :see_other
      assert_match(/no longer awaiting a MAT handoff/, flash[:alert])
      assert_predicate item.reload, :in_trainer_custody?
      assert_not item.events.exists?(action: 'equipment_handoff_plan_canceled')
    end

    private

    def complete_handoff(item, **parameters)
      patch complete_admin_equipment_item_handoff_path(item), params: { expected_version: item.lock_version, funding_source: 'mat', **parameters }
    end

    def device_at_mat
      create(:equipment_item, **ProgramContact.office_shipping_snapshot.symbolize_keys, application: @application, shipping_destination: :mat_office,
                                                                                        handoff_trainer: @trainer, shipped_at: Date.yesterday, tracking_number: 'MAT-DEVICE', mat_received_at: 1.hour.ago,
                                                                                        trainer_handoff_method: :staff_delivery, trainer_handoff_planned_at: 30.minutes.ago)
    end

    def stock_at_mat
      address = ProgramContact.office_shipping_snapshot.symbolize_keys
      create(:equipment_item, **address, application: @application, shipping_destination: :mat_office,
                                         fulfillment_source: :existing_stock, purchase_order: nil, stock_received_on: Date.current,
                                         stock_allocated_at: Time.current, intake_provenance: 'Verified shelf inventory', handoff_trainer: @trainer)
    end

    def correct_setup(item, group)
      patch admin_equipment_item_path(item), params: {
        expected_version: item.lock_version, reason: 'Correct the required device setup', equipment_item: { disability_setup_group: group }
      }
    end
  end
end
