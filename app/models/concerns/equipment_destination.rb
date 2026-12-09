# frozen_string_literal: true

module EquipmentDestination
  extend ActiveSupport::Concern

  DESTINATIONS = { constituent: 'constituent', mat_office: 'mat_office' }.freeze
  FIELDS = %w[shipping_destination].freeze
  ADDRESS_FIELDS = (FIELDS + EquipmentShipping::FIELDS).freeze
  FORM_FIELDS = (ADDRESS_FIELDS + %w[mat_shipping_care_of]).freeze

  def self.shipping_form_attributes(attributes)
    values = attributes.to_h.stringify_keys
    mat_care_of = values.delete('mat_shipping_care_of')
    return values unless values['shipping_destination'] == 'mat_office'

    values.merge(ProgramContact.office_shipping_snapshot, 'shipping_care_of' => mat_care_of)
  end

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

    errors.add(:shipping_destination, 'must use the MAT office address')
  end
end
