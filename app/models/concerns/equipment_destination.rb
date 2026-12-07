# frozen_string_literal: true

module EquipmentDestination
  extend ActiveSupport::Concern

  DESTINATIONS = { constituent: 'constituent', mat_office: 'mat_office' }.freeze
  FIELDS = %w[shipping_destination].freeze
  ADDRESS_FIELDS = (FIELDS + EquipmentShipping::FIELDS).freeze

  included do
    enum :shipping_destination, EquipmentDestination::DESTINATIONS, prefix: :ship_to, validate: true
    validate :shipping_destination_matches_recipient
  end

  def destination_snapshot
    shipping_snapshot.merge(attributes.slice(*FIELDS))
  end

  def shipping_recipient_name(application)
    return 'MAT office' if ship_to_mat_office?

    application.user.full_name
  end

  private

  def shipping_destination_matches_recipient
    return unless ship_to_mat_office?
    return if ProgramContact::OFFICE_ADDRESS_FIELDS.all? { |field, value| public_send("shipping_#{field}") == value }

    errors.add(:shipping_destination, 'must use the MAT office address. Change Ship to, then choose MAT office again to refill it.')
  end
end
