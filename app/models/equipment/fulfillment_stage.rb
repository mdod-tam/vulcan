# frozen_string_literal: true

module Equipment
  # Reads the earliest unfinished obligation without changing application approval.
  class FulfillmentStage
    Definition = Data.define(:key, :label, :action)
    Outstanding = Data.define(:stage, :quantity, :entered_at)
    Result = Data.define(:stage, :entered_at, :progress, :action, :secondary, :action_context)

    DEFINITIONS = [
      Definition.new(:needs_evaluator, 'Assign evaluator', 'Assign evaluator'),
      Definition.new(:awaiting_report, 'Evaluation in progress', 'View evaluation'),
      Definition.new(:needs_fulfillment, 'Equipment to fulfill', 'Enter bid number'),
      Definition.new(:awaiting_bid_award, 'Enter PO details', 'Enter PO details'),
      Definition.new(:ready_to_send_po, 'Record PO sent date', 'Record PO sent date'),
      Definition.new(:awaiting_shipment, 'Enter shipping info', 'Enter shipping info'),
      Definition.new(:awaiting_trainer_handoff, 'Awaiting MAT handoff', 'View MAT handoff'),
      Definition.new(:awaiting_delivery, 'Awaiting delivery', 'Record delivery'),
      Definition.new(:shipment_recorded, 'View shipment history', 'View shipment history')
    ].freeze
    HANDOFF_ACTIONS = { assign: 'Assign trainer', receipt: 'Confirm arrival at MAT', plan: 'Plan trainer handoff', complete: 'Complete trainer handoff' }.freeze

    def initialize(application, now: Time.current)
      @application = application
      @now = now
    end

    def result
      obligations = outstanding
      primary = obligations.first
      stage = primary&.stage || completed_stage
      next_action, status = stage == :awaiting_report ? evaluation_step : [action(stage), progress(stage)]
      Result.new(stage:, entered_at: primary&.entered_at || completed_at(stage),
                 progress: status, action: next_action, secondary: obligations.drop(1), action_context: action_context(stage))
    end

    def needs_evaluation?
      application.equipment_needs_initialized_at.nil? && needs.empty? && items.empty?
    end

    def requests_to_fulfill
      unreserved_needs + detached_items
    end

    def equipment_selection_needed?
      application.equipment_catalog_product_pending? || requests_to_fulfill.empty?
    end

    def catalog_review_requests
      return [] if application.equipment_catalog_product_pending?

      unreserved_needs.select { |need| need.setup_ready? && application.shipping_ready? } +
        detached_items.select { |item| item.setup_ready? && item.shipping_ready? }
    end

    private

    attr_reader :application

    def items
      @items ||= application.equipment_items.reject(&:withdrawn_at?)
    end

    def needs
      @needs ||= application.equipment_needs.select { |need| need.remaining_quantity.positive? }
    end

    def reservations
      @reservations ||= (needs.flat_map(&:bid_group_lines) + items.flat_map(&:bid_group_lines)).uniq(&:id).select do |line|
        !line.released_at? && !line.bid_group.cancelled_at? && !line.bid_group.purchase_order_id?
      end
    end

    def open_evaluation
      application.open_equipment_evaluations.last
    end

    def outstanding
      [evaluation_work, fulfillment_work, bid_work, unsent_work, shipment_work, office_handoff_work, delivery_work].compact
    end

    def evaluation_work
      return unless needs_evaluation?

      stage = open_evaluation ? :awaiting_report : :needs_evaluator
      entered_at = stage == :awaiting_report ? application.report_wait_started_at : application.needs_evaluator_since
      Outstanding.new(stage:, quantity: nil, entered_at:)
    end

    def unreserved_needs
      needs.select { |need| need.available_quantity.positive? }
    end

    def detached_items
      items.select { |item| item.queue_status == 'needs_ordering' && reservations.none? { |line| line.equipment_item_id == item.id } }
    end

    def fulfillment_work
      unreserved = unreserved_needs
      detached = detached_items
      quantity = unreserved.sum(&:available_quantity) + detached.size
      unresolved = application.equipment_catalog_product_pending?
      return unless quantity.positive? || unresolved

      dates = unreserved.map(&:unfulfilled_since) + detached.map(&:unfulfilled_since)
      dates << application.equipment_source_report&.report_submitted_at if unresolved
      Outstanding.new(stage: :needs_fulfillment, quantity: quantity.positive? ? quantity : nil, entered_at: oldest(dates))
    end

    def bid_work
      return if reservations.empty?

      Outstanding.new(stage: :awaiting_bid_award, quantity: reservations.sum(&:quantity), entered_at: oldest(reservations.map(&:created_at)))
    end

    def unsent_work
      unsent = unsent_items
      Outstanding.new(stage: :ready_to_send_po, quantity: unsent.size, entered_at: oldest(unsent.map(&:po_assigned_at))) if unsent.any?
    end

    def unsent_items
      items.select { |item| item.direct_vendor? && item.purchase_order && item.purchase_order.sent_at.nil? && item.shipped_at.nil? }
    end

    def shipment_work
      awaiting = shipment_items
      return if awaiting.empty?

      dates = awaiting.map(&:shipment_wait_started_at)
      Outstanding.new(stage: :awaiting_shipment, quantity: awaiting.size, entered_at: oldest(dates))
    end

    def shipment_items
      items.select(&:awaiting_shipment?)
    end

    def delivery_work
      awaiting = items.select(&:constituent_delivery_recordable?)
      return if awaiting.empty?

      dates = awaiting.map { |item| item.trainer_handed_off_at || item.shipped_at }
      Outstanding.new(stage: :awaiting_delivery, quantity: awaiting.size, entered_at: oldest(dates))
    end

    def office_handoff_work
      return if office_handoffs.empty?

      Outstanding.new(stage: :awaiting_trainer_handoff, quantity: office_handoffs.size, entered_at: oldest(office_handoffs.map(&:last)))
    end

    def next_office_handoff
      @next_office_handoff ||= office_handoffs.min_by { |item, step, entered_at| [HANDOFF_ACTIONS.keys.index(step), entered_at&.to_f || Float::INFINITY, item.id] }
    end

    def office_handoffs
      @office_handoffs ||= items.filter_map do |item|
        step = OfficeHandoff.next_step(item)
        entered_at = case step
                     when :assign, :receipt then item.office_transfer_started_at
                     when :plan then item.mat_received_at || item.stock_allocated_at
                     when :complete then item.trainer_handoff_planned_at
                     end
        [item, step, entered_at&.to_time] if step
      end
    end

    def oldest(dates)
      dates.map(&:to_time).min if dates.any? && dates.none?(&:nil?)
    end

    def completed_stage
      return :shipment_recorded if items.any? { |item| item.shipped_at? || item.trainer_handed_off_at? }
      return :no_equipment if application.equipment_needs_decided?

      :needs_fulfillment
    end

    def completed_at(stage)
      case stage
      when :shipment_recorded then items.filter_map(&:delivered_on).max&.to_time
      when :no_equipment then application.equipment_needs_decided_at
      when :needs_fulfillment then application.equipment_source_report&.report_submitted_at
      end
    end

    def action(stage)
      return 'Choose equipment for bid' if stage == :needs_fulfillment && equipment_selection_needed?
      return 'Prepare bid' if stage == :needs_fulfillment && requests_need_review?
      return 'View application' if stage == :no_equipment
      return HANDOFF_ACTIONS.fetch(next_office_handoff[1]) if stage == :awaiting_trainer_handoff
      return 'View trainer delivery' if stage == :awaiting_delivery && items.none?(&:direct_delivery_recordable?)

      DEFINITIONS.find { |definition| definition.key == stage }.action
    end

    def evaluation_step
      evaluation = open_evaluation
      return ['Schedule evaluation', 'Evaluator assigned'] if evaluation.status_requested?
      return ['Follow up after no-show', 'No-show'] if evaluation.status_no_show?
      return ['Reschedule evaluation', 'Needs rescheduling'] if evaluation.status_rescheduled?
      return ['View upcoming appointment', 'Scheduled'] if evaluation.evaluation_date && evaluation.evaluation_date > @now

      ['Enter evaluation report', 'Report due']
    end

    def requests_need_review?
      return true if application.equipment_catalog_product_pending?
      return true if needs.empty? && detached_items.empty?

      needs.any? { |need| need.available_quantity.positive? && (!need.setup_ready? || !application.shipping_ready? || !catalog_ready?(need.product)) } ||
        detached_items.any? { |item| !item.setup_ready? || !item.shipping_ready? || !catalog_ready?(item.product) }
    end

    def catalog_ready?(product)
      product.available? && product.eligible_for?(application.program_disability_groups)
    end

    def action_context(stage)
      case stage
      when :awaiting_bid_award then { bid_group_ids: reservations.map(&:bid_group_id).uniq }
      when :ready_to_send_po then { purchase_order_ids: unsent_items.map(&:purchase_order_id).uniq }
      when :awaiting_trainer_handoff then { equipment_item_id: next_office_handoff.first.id }
      when :awaiting_shipment
        sources = shipment_items.map(&:stock?).uniq
        return {} unless sources.size == 1

        { source: sources.first ? 'stock' : 'vendor' }
      else {}
      end
    end

    def progress(stage)
      return 'Ready for evaluator assignment' if stage == :needs_evaluator
      return 'Review equipment' if stage == :needs_fulfillment && application.equipment_catalog_product_pending?
      return 'No equipment needed' if stage == :no_equipment

      total = items.size + needs.sum(&:remaining_quantity)
      return 'Review equipment' if stage == :needs_fulfillment && total.zero?

      if stage == :awaiting_trainer_handoff
        quantity = office_handoffs.size
        return "#{quantity} #{'device'.pluralize(quantity)} awaiting MAT handoff"
      end
      return "#{items.count(&:delivered_on?)} of #{total} #{'unit'.pluralize(total)} delivered" if %i[awaiting_delivery shipment_recorded].include?(stage)

      "#{items.count(&:shipped_at?)} of #{total} #{'unit'.pluralize(total)} shipped"
    end
  end
end
