# frozen_string_literal: true

class RecordTrainingEquipmentPurposes < ActiveRecord::Migration[8.1]
  def up
    add_column :training_session_equipment_items, :purpose, :string, default: 'used_for_training', null: false
    remove_index :training_session_equipment_items, name: 'unique_training_equipment_link'
    add_index :training_session_equipment_items, %i[training_session_id equipment_item_id purpose], name: 'unique_training_equipment_purpose', unique: true
    add_check_constraint :training_session_equipment_items, "purpose IN ('used_for_training', 'delivered_during_visit')",
                         name: 'training_equipment_purpose_valid'
  end

  def down
    # The previous schema represents training use only. Equipment receipt dates are stored on the equipment items.
    execute <<~SQL.squish
      DELETE FROM training_session_equipment_items
      WHERE purpose = 'delivered_during_visit'
    SQL
    remove_check_constraint :training_session_equipment_items, name: 'training_equipment_purpose_valid'
    remove_index :training_session_equipment_items, name: 'unique_training_equipment_purpose'
    add_index :training_session_equipment_items, %i[training_session_id equipment_item_id], name: 'unique_training_equipment_link', unique: true
    remove_column :training_session_equipment_items, :purpose
  end
end
