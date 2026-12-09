# frozen_string_literal: true

module Equipment
  class ConstituentDelivery
    def self.for_trainer(trainer)
      return EquipmentItem.none unless trainer&.assignable_trainer?

      EquipmentItem.in_trainer_custody.joins(:application).merge(Application.status_approved.where(assigned_trainer_id: trainer.id))
                   .where(handoff_trainer_id: trainer.id)
    end

    def self.for_visit(trainer, application_id:, completed_at:)
      for_trainer(trainer).where(application_id:, trainer_handed_off_at: ..completed_at)
    end

    def self.record_shipment!(item:, actor:, delivered_on:, expected_version:)
      date = DateInputNormalizer.normalize(delivered_on)
      raise Conflict, I18n.t('equipment_deliveries.invalid_date') unless date

      Icanconnect::FilingWriter.new(actor:).update_evidence!(
        record: item, attributes: { delivered_on: date }, lock_version: expected_version, direct_delivery: true
      )
    end

    def self.record_visit!(item:, actor:, session:)
      Icanconnect::FilingWriter.new(actor:).update_evidence!(
        record: item, attributes: { delivered_on: session.completed_at.to_date }, lock_version: item.lock_version, delivery_session: session
      )
    end

    def self.validate_locked!(item, actor:, date:, session:)
      if session
        return if reported_delivery?(item, actor, date, session)
      else
        Mutation.authorize!(actor)
        return if item.application&.status_approved? && item.direct_delivery_recordable?
      end

      raise Conflict, I18n.t('equipment_deliveries.unavailable')
    end

    def self.reported_delivery?(item, actor, date, session)
      session.status_completed? && session.report_submitted_at? && session.assigned_to?(actor) &&
        session.application_id == item.application_id && session.completed_at.to_date == date &&
        for_visit(actor, application_id: session.application_id, completed_at: session.completed_at).exists?(item.id) &&
        session.training_session_equipment_items.delivered_during_visit.exists?(equipment_item_id: item.id)
    end
    private_class_method :reported_delivery?
  end
end
