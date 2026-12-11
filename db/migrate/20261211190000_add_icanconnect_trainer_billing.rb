# frozen_string_literal: true

class AddIcanconnectTrainerBilling < ActiveRecord::Migration[8.1]
  def change
    create_table :trainer_billing_terms do |t|
      t.references :trainer, null: false, foreign_key: { to_table: :users }, index: false
      t.date :effective_on, null: false
      t.string :billing_method, null: false
      t.decimal :labor_rate, precision: 12, scale: 2, null: false
      t.decimal :travel_hourly_rate, precision: 12, scale: 2
      t.boolean :staff_mileage, default: false, null: false
      t.integer :lock_version, default: 0, null: false
      t.timestamps

      t.index %i[trainer_id effective_on], unique: true
      t.check_constraint 'labor_rate > 0 AND (travel_hourly_rate IS NULL OR travel_hourly_rate > 0)', name: 'trainer_billing_rates_positive'
    end

    create_table :training_trips do |t|
      t.references :trainer, null: false, foreign_key: { to_table: :users }, index: false
      t.date :service_date, null: false
      t.string :origin, null: false
      t.string :destination, null: false
      t.decimal :mileage, precision: 8, scale: 2
      t.decimal :mileage_rate, precision: 6, scale: 3
      t.decimal :travel_hours, precision: 8, scale: 2
      t.decimal :travel_hourly_rate, precision: 12, scale: 2
      t.string :vendor_invoice_number
      t.string :icc_claim_period
      t.string :icc_external_filing_reference
      t.datetime :icc_claimed_at
      t.references :icc_claimed_by, foreign_key: { to_table: :users }
      t.integer :lock_version, default: 0, null: false
      t.timestamps

      t.index %i[trainer_id service_date]
      t.index :service_date
    end

    add_reference :training_sessions, :training_trip, foreign_key: true
    add_column :training_sessions, :planned_minutes, :integer
    add_column :training_sessions, :actual_started_at, :datetime
    add_column :training_sessions, :fixed_visit_fee, :decimal, precision: 12, scale: 2
  end
end
