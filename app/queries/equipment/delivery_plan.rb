# frozen_string_literal: true

module Equipment
  class DeliveryPlan
    def initialize(applications)
      @applications = applications
    end

    def items_for(application)
      items_by_application.fetch(application.id, [])
    end

    def requests_for(application)
      requests_by_application.fetch(application.id, [])
    end

    def awaiting_trainer?(application, trainer)
      requests_for(application).any? || items_for(application).any? do |item|
        !item.trainer_handed_off_at? || item.handoff_trainer_id != trainer.id
      end
    end

    def remaining_visits(application)
      return if application.unlimited_training_sessions?

      @completed_counts ||= TrainingSession.completed_sessions.where(application: @applications).group(:application_id).count
      @max_sessions ||= Policy.max_training_sessions
      [@max_sessions - @completed_counts.fetch(application.id, 0), 0].max
    end

    private

    def items_by_application
      @items_by_application ||= EquipmentItem.active.ship_to_mat_office.where(application: @applications, delivered_on: nil)
                                             .includes(:product).order(:id).group_by(&:application_id)
    end

    def requests_by_application
      @requests_by_application ||= EquipmentNeed.remaining.where(application: @applications.select(&:ship_to_mat_office?))
                                                .includes(:product).order(:id).group_by(&:application_id)
    end
  end
end
