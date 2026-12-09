# frozen_string_literal: true

module Equipment
  class OfficeHandoff
    PICKUP_NOTICE = 'equipment_pickup_ready'

    def self.next_step(item)
      return unless item.office_transfer_ready? && item.application&.status_approved?
      return :assign if item.needs_handoff_trainer?
      return :receipt unless item.available_at_mat?

      item.trainer_handoff_method? ? :complete : :plan
    end

    def self.pickups_for(trainer)
      return EquipmentItem.none unless trainer&.assignable_trainer?

      waiting = EquipmentItem.awaiting_trainer_handoff.handoff_pickup.where(handoff_trainer: trainer, delivered_on: nil)
                             .where.not(trainer_handoff_planned_at: nil)
      waiting.stock.or(waiting.where.not(mat_received_at: nil))
    end

    def self.pickup_for_notice(trainer, application_id:, metadata:)
      pickups_for(trainer).find_by(application_id:, id: metadata['equipment_item_id'], trainer_handoff_planned_at: metadata['handoff_planned_at'])
    end

    def initialize(item:, actor:)
      @item = item
      @actor = actor
      Mutation.authorize!(actor)
    end

    def assign!(trainer_id:, expected_version:)
      raise Conflict, 'Choose an active trainer for this device.' if trainer_id.blank?

      update_handoff!(expected_version, trainer_id:) do |_application, trainer|
        if @item.handoff_trainer_id != trainer.id
          @item.handoff_trainer = trainer
          @item.clear_mat_handoff_plan
          persist!('equipment_handoff_trainer_assigned')
        end
      end
    end

    def receive!(expected_version:)
      update_handoff!(expected_version) do
        raise Conflict, 'MAT receipt applies to inbound vendor shipments.' unless @item.direct_vendor?

        @item.mat_received_at ||= Time.current
        persist!('equipment_mat_received')
      end
    end

    def plan!(method:, expected_version:, confirm_setup: false)
      raise Conflict, 'Choose how the trainer will get the device.' unless EquipmentItem.trainer_handoff_methods.key?(method)

      update_handoff!(expected_version, trainer_id: @item.handoff_trainer_id) do |application, trainer|
        raise Conflict, 'Assign an active trainer and confirm the device is at MAT first.' unless trainer && @item.available_at_mat?

        if @item.trainer_handoff_method != method
          confirm_stock_setup!(confirm_setup)
          @item.assign_attributes(trainer_handoff_method: method, trainer_handoff_planned_at: Time.current)
          persist!('equipment_mat_handoff_planned')
          record_pickup_notice!(application, trainer) if @item.handoff_pickup?
        end
      end
    end

    def cancel_plan!(expected_version:)
      update_handoff!(expected_version) do
        unless @item.available_at_mat? && @item.trainer_handoff_planned_at?
          raise Conflict, 'Only a device with an active handoff plan that is still at MAT can have its plan canceled.'
        end

        @item.clear_mat_handoff_plan
        persist!('equipment_handoff_plan_canceled')
      end
    end

    def complete!(expected_version:, funding_source: nil, upcoming_visit_id: nil)
      application = @item.application
      raise Conflict, 'This device is no longer awaiting a MAT handoff.' unless application

      assignment = Applications::TrainerAssignment.new(application, actor: @actor)
      result = assignment.prepare_equipment_visit(@item.handoff_trainer, funding_source:, upcoming_visit_id:) do |trainer|
        @item.lock!
        Mutation.version!(@item, expected_version)
        unless @item.application_id == application.id && @item.office_transfer_ready? && @item.available_at_mat? && @item.handoff_trainer_id == trainer.id
          raise Conflict, 'This device is no longer awaiting handoff to this trainer.'
        end

        confirm_stock_setup!(false)
        raise Conflict, 'Save the handoff plan first.' unless @item.trainer_handoff_method?

        @item.trainer_handed_off_at = Time.current
        persist!('equipment_trainer_handed_off')
      end
      raise Conflict, result.message unless result.success?

      result.data.fetch(:notification_outcomes)
    end

    def return_to_mat!(expected_version:)
      @item.transaction do
        application = Mutation.lock_applications!([@item.application_id].compact).first
        @item.lock!
        Mutation.version!(@item, expected_version)
        unless application && @item.application_id == application.id && @item.in_trainer_custody?
          raise Conflict, 'Only a device still with a trainer can be returned to MAT.'
        end

        @item.assign_attributes(handoff_trainer: nil, trainer_handed_off_at: nil)
        @item.clear_mat_handoff_plan
        @item.setup_confirmed_at = nil if @item.stock?
        persist!('equipment_trainer_returned_to_mat')
      end
    end

    private

    def confirm_stock_setup!(confirmed)
      return unless @item.stock? && !@item.setup_confirmed_at?

      raise Conflict, 'Confirm the device is set up for the constituent.' unless confirmed && @item.destination_and_setup_ready?

      @item.setup_confirmed_at = Time.current
    end

    def lock_trainer!(trainer_id)
      id = Integer(trainer_id.to_s, 10, exception: false)
      trainer = User.assignable_for(:can_train).lock.find_by(id:) if id
      return trainer if trainer&.assignable_trainer?

      raise Conflict, 'Choose an active trainer for this device.'
    end

    def update_handoff!(expected_version, trainer_id: nil)
      @item.transaction do
        # Staff capability changes lock the user before the application.
        trainer = lock_trainer!(trainer_id) unless trainer_id.nil?
        application = Mutation.lock_applications!([@item.application_id].compact).first
        @item.lock!
        Mutation.version!(@item, expected_version)
        unless application&.status_approved? && @item.application_id == application.id && @item.office_transfer_ready?
          raise Conflict,
                'This device is no longer awaiting a MAT handoff.'
        end

        yield application, trainer
      end
    end

    def persist!(action)
      return unless @item.changed?

      @item.save!
      Mutation.audit!(@item, actor: @actor, action: action, changes: @item.saved_changes.except('updated_at', 'lock_version'),
                             application_ids: [@item.application_id], equipment_item_ids: [@item.id])
    end

    def record_pickup_notice!(application, trainer)
      contact_key = ShipmentNotice.trainer_contact_key(trainer)
      notice = NotificationService.create_and_deliver!(
        type: PICKUP_NOTICE, recipient: trainer, actor: @actor, notifiable: application, audit: true, deliver: contact_key.present?,
        metadata: { equipment_item_id: @item.id, handoff_planned_at: @item.trainer_handoff_planned_at.iso8601(6), contact_key: contact_key }
      )
      notice.mark_delivery_suppressed!(:missing_recipient) if contact_key.blank?
    end
  end
end
