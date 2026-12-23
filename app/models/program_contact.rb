# frozen_string_literal: true

module ProgramContact
  OFFICE_ADDRESS_FIELDS = {
    address_1: '301 W. Preston Street',
    address_2: 'Suite 1008A',
    city: 'Baltimore',
    state: 'MD',
    zip_code: '21201'
  }.freeze
  OFFICE_ADDRESS = format('%<address_1>s, %<address_2>s, %<city>s %<state>s %<zip_code>s', OFFICE_ADDRESS_FIELDS).freeze
  SUPPORT_PHONE = '410-767-6960'
  SUPPORT_EMAIL = 'mat.program1@maryland.gov'
  SUPPORT_VIDEOPHONE = '443-453-5970'
  WEBSITE_URL = 'https://mdod.maryland.gov/mat-program'

  module_function

  def office_address
    OFFICE_ADDRESS
  end

  def office_shipping_snapshot
    OFFICE_ADDRESS_FIELDS.transform_keys { |field| "shipping_#{field}" }.merge('shipping_care_of' => nil)
  end

  def support_phone
    SUPPORT_PHONE
  end

  def support_email
    SUPPORT_EMAIL
  end

  def support_videophone
    SUPPORT_VIDEOPHONE
  end

  def support_videophone_label
    "#{SUPPORT_VIDEOPHONE} (VP)"
  end

  def support_phone_display
    "#{SUPPORT_PHONE} or #{support_videophone_label}"
  end

  def website_url
    WEBSITE_URL
  end
end
