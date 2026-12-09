# frozen_string_literal: true

require 'test_helper'
require_relative '../../db/migrate/20261208120000_record_training_equipment_purposes'

class RecordTrainingEquipmentPurposesTest < ActiveSupport::TestCase
  SCHEMA = 'test_training_equipment_purposes'

  setup do
    @connection = ActiveRecord::Base.connection
    @original_search_path = @connection.schema_search_path
    @connection.create_schema(SCHEMA)
    @connection.schema_search_path = SCHEMA
    @connection.create_table(:training_session_equipment_items) do |table|
      table.bigint :training_session_id, null: false
      table.bigint :equipment_item_id, null: false
    end
    @connection.add_index(:training_session_equipment_items, %i[training_session_id equipment_item_id],
                          name: 'unique_training_equipment_link', unique: true)
    @migration = RecordTrainingEquipmentPurposes.new
  end

  teardown do
    @connection.schema_search_path = @original_search_path
    @connection.drop_schema(SCHEMA, if_exists: true)
  end

  test 'rollback keeps usage links without treating deliveries as training use' do
    @connection.execute(<<~SQL.squish)
      INSERT INTO training_session_equipment_items (training_session_id, equipment_item_id)
      VALUES (10, 1), (10, 2)
    SQL

    @migration.up
    @connection.execute(<<~SQL.squish)
      INSERT INTO training_session_equipment_items (training_session_id, equipment_item_id, purpose)
      VALUES (10, 1, 'delivered_during_visit'), (10, 3, 'delivered_during_visit')
    SQL
    @migration.down

    assert_equal [[10, 1], [10, 2]], @connection.select_rows(<<~SQL.squish)
      SELECT training_session_id, equipment_item_id FROM training_session_equipment_items ORDER BY equipment_item_id
    SQL
    assert @connection.index_exists?(:training_session_equipment_items, %i[training_session_id equipment_item_id],
                                     name: 'unique_training_equipment_link', unique: true)
    assert_not_includes @connection.columns(:training_session_equipment_items).map(&:name), 'purpose'
  end
end
