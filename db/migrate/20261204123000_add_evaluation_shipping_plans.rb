# frozen_string_literal: true

class AddEvaluationShippingPlans < ActiveRecord::Migration[8.1]
  def change
    add_column :evaluations, :shipping_destination, :string
    add_check_constraint :evaluations, "shipping_destination IN ('constituent', 'mat_office')", name: 'evaluations_shipping_plan'
  end
end
