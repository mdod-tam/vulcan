# frozen_string_literal: true

class RecordSessionMfaAssurance < ActiveRecord::Migration[8.1]
  def change
    add_column :sessions, :mfa_verified_security_version, :bigint
  end
end
