# frozen_string_literal: true

class RequireTrainingFundingSource < ActiveRecord::Migration[8.1]
  def change
    change_column_null :training_sessions, :funding_source, false
  end
end
