# frozen_string_literal: true

class AddTrainerHandoffsAndLargePrint < ActiveRecord::Migration[8.1]
  def change
    %i[applications equipment_items].each do |table|
      add_column table, :shipping_destination, :string, default: 'constituent', null: false
      add_check_constraint table, "shipping_destination IN ('constituent', 'mat_office')", name: "#{table}_shipping_destination"
    end

    add_column :equipment_items, :mat_received_at, :datetime
    add_column :equipment_items, :trainer_handoff_method, :string
    add_reference :equipment_items, :handoff_trainer, foreign_key: { to_table: :users }
    add_column :equipment_items, :trainer_handoff_planned_at, :datetime
    add_column :equipment_items, :trainer_handed_off_at, :datetime
    add_check_constraint :equipment_items, <<~SQL.squish, name: 'equipment_mat_trainer_handoff'
      (mat_received_at IS NULL OR
        (shipping_destination = 'mat_office' AND fulfillment_source = 'direct_vendor' AND shipped_at IS NOT NULL AND application_id IS NOT NULL)) AND
      (handoff_trainer_id IS NULL OR (shipping_destination = 'mat_office' AND application_id IS NOT NULL)) AND
      ((trainer_handoff_method IS NULL AND trainer_handoff_planned_at IS NULL) OR
        (trainer_handoff_method IN ('pickup', 'staff_delivery') AND trainer_handoff_method IS NOT NULL AND
          handoff_trainer_id IS NOT NULL AND trainer_handoff_planned_at IS NOT NULL AND
          (mat_received_at IS NOT NULL OR (fulfillment_source <> 'direct_vendor' AND stock_received_on IS NOT NULL AND setup_confirmed_at IS NOT NULL)))) AND
      (trainer_handed_off_at IS NULL OR trainer_handoff_planned_at IS NOT NULL) AND
      (shipping_destination <> 'mat_office' OR delivered_on IS NULL OR trainer_handed_off_at IS NOT NULL)
    SQL

    add_column :users, :large_print_letters, :boolean, default: false, null: false
    add_column :print_queue_items, :large_print, :boolean, default: false, null: false
  end
end
