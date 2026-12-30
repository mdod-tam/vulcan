# frozen_string_literal: true

class BindShippingRequestsToVendors < ActiveRecord::Migration[8.1]
  def change
    add_reference :purchase_order_shipping_requests, :vendor, foreign_key: { to_table: :users }
    change_column_null :purchase_order_shipping_requests, :vendor_id, false
  end
end
