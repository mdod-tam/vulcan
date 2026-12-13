# frozen_string_literal: true

class TrainingTrip < ApplicationRecord
  include Icanconnect::Claimable

  belongs_to :trainer, class_name: 'User'
  has_many :training_sessions, inverse_of: :training_trip, dependent: :restrict_with_error
  has_one_attached :financial_document
  has_many_attached :superseded_financial_documents

  normalizes :origin, :destination, with: ->(value) { value.strip }
  validates :service_date, :origin, :destination, presence: true
  validates :origin, :destination, length: { maximum: 200 }
  validates :mileage, :travel_hours, numericality: { greater_than: 0, less_than: 1_000_000 }, allow_nil: true
  validates :travel_hourly_rate, numericality: { greater_than: 0, less_than: 10_000_000_000 }, allow_nil: true
  validates :financial_document, :superseded_financial_documents, document: { purpose: :financial_evidence }
  validate :travel_cost_present
  validate :travel_hourly_rate_uses_cents
  validate :mileage_rate_is_precise

  def funding_source = 'icanconnect'
  def service_source_on = service_date

  def mileage_cost
    return unless mileage && mileage_rate

    (mileage * mileage_rate).round(2)
  end

  def travel_time_cost
    return unless travel_hours && travel_hourly_rate

    (travel_hours * travel_hourly_rate).round(2)
  end

  def actual_service_cost
    return if (mileage && !mileage_cost) || (travel_hours && !travel_time_cost)

    [mileage_cost, travel_time_cost].compact.sum
  end

  private

  def travel_cost_present
    return if mileage || travel_hours

    errors.add(:base, :travel_cost_required)
  end

  def travel_hourly_rate_uses_cents
    value = travel_hourly_rate_before_type_cast
    return if value.blank? || value.to_d == value.to_d.round(2)

    errors.add(:travel_hourly_rate, 'must have no more than two decimal places')
  end

  def mileage_rate_is_precise
    value = mileage_rate_before_type_cast
    return if value.blank? || MileageRate.parse(value)

    errors.add(:mileage_rate, 'must be a dollar amount with up to three decimal places')
  end
end
