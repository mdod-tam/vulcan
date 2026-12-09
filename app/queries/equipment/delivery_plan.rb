# frozen_string_literal: true

module Equipment
  class DeliveryPlan
    def self.overdue_appointment?(appointment)
      appointment.scheduled_for.present? && appointment.scheduled_for <= Time.current
    end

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

    def balances_for(application)
      @capacity ||= TrainingSessions::Capacity.new(@applications)
      @capacity.balances_for(application)
    end

    def remaining_visits(application, appointment:)
      eligible = balances_for(application).reject { |_source, balance| balance.eligibility_error }
      return if eligible.values.any? { |balance| balance.limit.nil? }

      eligible.values.sum(&:remaining) + (appointment ? 1 : 0)
    end

    def last_visit?(application, appointment:)
      remaining_visits(application, appointment:) == 1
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
