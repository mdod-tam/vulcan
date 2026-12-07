# frozen_string_literal: true

class RequireTrainingFundingSource < ActiveRecord::Migration[8.1]
  def change
    change_column_default :training_sessions, :funding_source, from: nil, to: 'mat'
    change_column_null :training_sessions, :funding_source, false, 'mat'
  end
end
