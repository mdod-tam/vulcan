# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'voucher_notifications_voucher_assigned', format: :text, locale: 'en') do |template|
  template.subject = 'Your Voucher Has Been Assigned'
  template.description = 'Sent to the constituent when a voucher has been generated and assigned to their approved application.'
  template.body = <<~TEXT
    {{ header_text }}

    Dear {{ user_first_name }},

    Great news! Your Maryland Accessible Telecommunications voucher is ready to use.

    ## Your voucher details

    Voucher Code: {{ voucher_code }}
    Value: {{ initial_value_formatted }}
    Expiration Date: {{ expiration_date_formatted }}

    ## Important rules

    - Your voucher is valid for {{ validity_period_months }} months from today.
    - The minimum purchase amount is {{ minimum_redemption_amount_formatted }}.
    - Please keep your voucher code safe and do not share it.

    ## What can I buy?

    You can use your voucher to purchase accessible telecommunications equipment, including:
    - Smartphones (like iPhone, iPad, or Pixel) with accessibility features
    - Amplified phones for hearing loss
    - Specialized landline phones for vision or hearing loss
    - Braille and speech products
    - Communication aids for cognitive, memory, or speech differences
    - Visual, audible, and tactile alerting systems

    ## How to use your voucher

    You can use your voucher at any of our authorized vendors. Simply give them your voucher code and they will ask to verify your date of birth to process the purchase.

    If you have any questions, please reply to this email or contact our team at {{ support_email }} or call (410) 767-6960.

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text user_first_name voucher_code initial_value_formatted expiration_date_formatted validity_period_months minimum_redemption_amount_formatted footer_text support_email],
    'optional' => []
  }
  template.version = 1
end
Rails.logger.debug 'Seeded voucher_notifications_voucher_assigned (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
