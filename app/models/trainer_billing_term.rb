# frozen_string_literal: true

class TrainerBillingTerm < ApplicationRecord
  belongs_to :trainer, class_name: 'User'

  enum :billing_method, {
    inclusive_hourly: 'inclusive_hourly', fixed_visit: 'fixed_visit',
    hourly_with_mileage: 'hourly_with_mileage', staff: 'staff'
  }, validate: true

  validates :effective_on, presence: true, uniqueness: { scope: :trainer_id }
  validates :labor_rate, numericality: { greater_than: 0, less_than: 10_000_000_000 }
  validates :travel_hourly_rate, numericality: { greater_than: 0, less_than: 10_000_000_000 }, allow_nil: true
  validates :travel_hourly_rate, absence: true, unless: -> { hourly_with_mileage? || staff? }
  validates :staff_mileage, inclusion: { in: [false] }, unless: :staff?
  validate :rates_use_cents

  def self.effective_for(trainer_id, date)
    where(trainer_id:).where(effective_on: ..date).order(effective_on: :desc).first
  end

  def pays_mileage?
    hourly_with_mileage? || (staff? && staff_mileage?)
  end

  def pays_travel_time?
    travel_hourly_rate.present?
  end

  private

  def rates_use_cents
    %i[labor_rate travel_hourly_rate].each do |field|
      value = public_send("#{field}_before_type_cast")
      next if value.blank? || value.to_d == value.to_d.round(2)

      errors.add(field, 'must have no more than two decimal places')
    end
  end
end
