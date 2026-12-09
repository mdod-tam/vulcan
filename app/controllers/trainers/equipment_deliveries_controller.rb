# frozen_string_literal: true

module Trainers
  class EquipmentDeliveriesController < BaseController
    before_action :no_store

    def index
      pickups = Equipment::OfficeHandoff.pickups_for(current_user).includes(:product).order(:id)
      @pickup_pagy, @pickup_items = paginate_or_first_page(pickups, page_param: :pickup_page)
      scope = Equipment::ConstituentDelivery.for_trainer(current_user)
                                            .includes(:product, application: %i[user managing_guardian]).order(:application_id, :id)
      @pagy, items = paginate_or_first_page(scope)
      @devices_by_application = items.group_by(&:application)
      @delivery_plan = Equipment::DeliveryPlan.new(@devices_by_application.keys)
      @visits = TrainingSession.latest_per_application_records
                               .where(application_id: @devices_by_application.keys.map(&:id), trainer: current_user).index_by(&:application_id)
    end
  end
end
