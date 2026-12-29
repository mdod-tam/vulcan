# frozen_string_literal: true

class RecordTrainingProvider < ActiveRecord::Migration[8.1]
  def change
    add_reference :training_sessions, :provider, foreign_key: { to_table: :users }
  end
end
