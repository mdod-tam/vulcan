# frozen_string_literal: true

module Admin
  class EquipmentController < BaseController
    def index
      @context = Equipment::RequestParameters.return_context(params).reverse_merge(tab: 'needs_ordering')
      queue = Equipment::Queue.new(**@context.symbolize_keys)
      @groups = queue.groups
      @delivery_retry = flash[:delivery_retry]&.with_indifferent_access
      flash.delete(:delivery_retry)
      prepare_office_handoffs if @context[:tab] == 'shipped'
      @dispatch_groups = queue.dispatch_groups if @context[:tab] == 'ordered'
      @products = Product.ordered_by_name
      @available_counts = equipment_navigation_summary.available_counts
    end

    private

    def prepare_office_handoffs
      @office_handoff_retry = flash[:office_handoff_retry]&.with_indifferent_access
      flash.delete(:office_handoff_retry)
      office_items = @groups.flat_map(&:last).select(&:ship_to_mat_office?)
      custody_application_ids = office_items.select(&:in_trainer_custody?).map(&:application_id).uniq
      @handoff_visits = TrainingSession.latest_per_application_records.where(application_id: custody_application_ids).index_by(&:application_id)
      @delivery_plan = Equipment::DeliveryPlan.new(office_items.map(&:application).uniq)
      return unless @groups.any? { |_product, items| items.any? { |item| Equipment::OfficeHandoff.next_step(item) } }

      @handoff_trainers = User.assignable_for(:can_train).order(:last_name, :first_name, :id).to_a
    end
  end
end
