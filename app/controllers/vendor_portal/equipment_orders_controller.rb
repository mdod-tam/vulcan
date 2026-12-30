# frozen_string_literal: true

module VendorPortal
  class EquipmentOrdersController < BaseController
    layout 'secure_public'

    helper_method :support_email
    prepend_before_action :private_headers
    before_action :load_shipping_request

    def show
      load_destinations
    end

    def update
      @shipment = params.expect(shipment: [:destination, :carrier, :tracking_number, :shipped_at, { item_ids: [], versions: {} }])
      rows = Array(@shipment[:item_ids]).map { |id| { id: id, lock_version: @shipment.dig(:versions, id) } }
      Equipment::Shipment.new(actor: current_user, vendor_request: @shipping_request).call(rows:, attributes: @shipment)
      if @shipping_request.submitted?
        redirect_to vendor_portal_dashboard_path, notice: 'Tracking saved for all packages. The order link has closed.', status: :see_other
      else
        redirect_to secure_vendor_order_path(token: @token), notice: 'Tracking saved.', status: :see_other
      end
    rescue Equipment::Conflict, ActiveRecord::RecordInvalid => e
      return render_unavailable unless @shipping_request.reload.accessible_by?(current_user.reload)

      @shipment.delete(:item_ids) if e.is_a?(Equipment::Shipment::SelectionChanged)
      @error = e.is_a?(ActiveRecord::RecordInvalid) ? e.record.errors.full_messages.to_sentence : e.message
      load_destinations
      render :show, status: :unprocessable_content
    end

    private

    def support_email = ProgramContact.support_email

    def private_headers
      response.headers['X-Robots-Tag'] = 'noindex, nofollow'
      response.headers['Cache-Control'] = 'no-store'
      response.headers['Referrer-Policy'] = 'no-referrer'
    end

    def render_unavailable
      render :unavailable, status: :ok
    end

    def load_shipping_request
      @token = params[:token]
      @shipping_request = PurchaseOrderShippingRequest.from_public_token(@token)
      return render_unavailable unless @shipping_request&.accessible_by?(current_user)

      @order = @shipping_request.purchase_order
    end

    def load_destinations
      items = @order.equipment_items.active.direct_vendor.includes(:product, application: :user).order(:id)
      eligible = items.select do |item|
        item.application&.status_approved?
      end
      groups = eligible.group_by { |item| [item.application.user_id, item.destination_snapshot] }
      @destinations = groups.values.map do |units|
        first = units.first
        shipped, remaining = units.partition(&:shipped_at?)
        { first: first, shipped: shipped, remaining: remaining, draft: (@shipment if @shipment&.[](:destination) == first.id.to_s) }
      end
    end
  end
end
