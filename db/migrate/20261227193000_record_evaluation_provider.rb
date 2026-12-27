# frozen_string_literal: true

class RecordEvaluationProvider < ActiveRecord::Migration[8.1]
  def change
    remove_check_constraint :evaluations, "assessment_source IN ('direct_assessment', 'outside_specialist')",
                            name: 'evaluation_assessment_source'
    remove_column :evaluations, :assessment_source, :string, default: 'direct_assessment', null: false
    add_reference :evaluations, :provider, foreign_key: { to_table: :users }
  end
end
