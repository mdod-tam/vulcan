# frozen_string_literal: true

class BindShippingRequestsToVendors < ActiveRecord::Migration[8.1]
  def change
    # Historical links without a binding are unusable. Staff can reissue them.
    add_reference :purchase_order_shipping_requests, :vendor, foreign_key: { to_table: :users }
  end
end
