# frozen_string_literal: true

module TrainingSessions
  class CompleteService < BaseService
    def initialize(training_session, current_user, params)
      super()
      @training_session = training_session
      @actor = current_user
      @params = params
      @delivery_ids = Array(params[:delivered_equipment_item_ids]).compact_blank.map(&:to_s).uniq
      @delivery_items = []
    end

    def call
      with_completion_lock do
        raise OperationError, I18n.t('training_sessions.complete.invalid_status') unless @training_session.can_complete?

        attributes = {
          status: :completed, provider: @provider, completed_at: @params[:completed_at], report_submitted_at: Time.current,
          constituent_summary: @params[:constituent_summary], summary_locale: @params[:summary_locale],
          product_trained_on_id: @params[:product_trained_on_id], duration_hours: @params[:duration_hours]
        }
        attributes[:internal_notes] = @params[:internal_notes] if @params.key?(:internal_notes)
        @training_session.assign_attributes(attributes)
        Billing.new(@training_session, @training_session.completed_at&.to_date).record!(@params)
        if @training_session.completed_at
          validate_deliveries_for_visit!
          link_equipment_used!
        end
        snapshot_funding!
        @training_session.save!
        record_equipment_deliveries!
        AuditEventService.log(
          actor: @actor, action: 'training_completed', auditable: @training_session,
          metadata: { provider_id: @provider.id, application_id: @training_session.application_id, training_session_id: @training_session.id,
                      completed_at: @training_session.completed_at.iso8601, report_submitted_at: @training_session.report_submitted_at.iso8601,
                      duration_hours: @training_session.duration_hours.to_s('F'), product_trained_on_id: @training_session.product_trained_on_id,
                      product_trained_on_name: @training_session.product_trained_on.name,
                      actual_started_at: @training_session.actual_started_at&.iso8601, training_trip_id: @training_session.training_trip_id,
                      summary_locale: @training_session.summary_locale, delivered_equipment_item_ids: @delivery_items.map(&:id) }
        )
        @notification_outcome = TrainingSessionNotifier.new(
          @training_session, actor: @actor, action: 'training_completed'
        ).deliver_after_commit
      end
      success(I18n.t('training_sessions.complete.success'), { training_session: @training_session, notification_outcome: @notification_outcome })
    rescue ActiveRecord::RecordInvalid => e
      failure(e.record.errors.full_messages.to_sentence, { training_session: @training_session })
    rescue OperationError, Equipment::Conflict => e
      failure(e.message, { training_session: @training_session })
    rescue ActiveRecord::StaleObjectError
      failure(I18n.t('equipment_deliveries.changed'), { training_session: @training_session })
    end

    private

    def validate_deliveries_for_visit!
      eligible_ids = Equipment::ConstituentDelivery.for_visit(
        @actor, application_id: @training_session.application_id, completed_at: @training_session.completed_at
      ).ids.map(&:to_s)
      raise OperationError, I18n.t('equipment_deliveries.handed_off_after_visit') if (@delivery_ids - eligible_ids).any?
      return if (eligible_ids - @delivery_ids).empty?

      @training_session.errors.add(:delivered_equipment_item_ids, I18n.t('equipment_deliveries.delivery_required'))
      raise ActiveRecord::RecordInvalid, @training_session
    end

    def with_completion_lock(&)
      ApplicationRecord.transaction do
        people = User.lock_for_merge_integrity!(@actor, @params[:provider_id])
        actor = people.fetch(@actor.id)
        @provider = people[@params.fetch(:provider_id, actor.id).to_i]
        if @provider != actor && !@provider&.assignable_trainer?
          @training_session.errors.add(:provider_id, I18n.t('trainer_workflow.forms.invalid_provider'))
          raise ActiveRecord::RecordInvalid, @training_session
        end

        next @training_session.with_current_trainer_lock(actor, &) if @delivery_ids.empty?

        @delivery_items = Equipment::ConstituentDelivery.for_trainer(actor)
                                                        .where(application_id: @training_session.application_id, id: @delivery_ids).order(:id).to_a
        found_ids = @delivery_items.map { |item| item.id.to_s }
        raise OperationError, I18n.t('equipment_deliveries.unavailable') unless found_ids.sort == @delivery_ids.sort

        # A purchase order can cover multiple applicants. Lock its entire financial context
        # before the session acquires its single application lock.
        Icanconnect::FinancialContext.lock!(@delivery_items)
        @training_session.with_current_trainer_lock(actor, &)
      end
    end

    def snapshot_funding!
      Icanconnect::ServiceFunding.snapshot!(@training_session, service_date: @training_session.completed_at)
    rescue Date::Error => e
      raise OperationError, e.message
    end

    def link_equipment_used!
      ids = Array(@params[:equipment_item_ids]).compact_blank.map(&:to_i).uniq
      return if ids.empty?

      equipment = @training_session.application.equipment_items.active
      received = equipment.received_by_constituent(by: @training_session.completed_at.to_date)
      items = received.or(equipment.where(id: @delivery_items.map(&:id))).where(id: ids).order(:id).lock.to_a
      raise OperationError, I18n.t('equipment_deliveries.devices_used_unavailable') unless items.size == ids.size

      @training_session.equipment_items = items
    end

    def record_equipment_deliveries!
      @delivery_items.each do |item|
        @training_session.training_session_equipment_items.delivered_during_visit.create!(equipment_item: item)
        Equipment::ConstituentDelivery.record_visit!(item:, actor: @actor, session: @training_session)
      end
    end
  end
end
