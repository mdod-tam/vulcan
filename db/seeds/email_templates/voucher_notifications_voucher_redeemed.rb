# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'voucher_notifications_voucher_redeemed', format: :text, locale: 'en') do |template|
  template.subject = 'Voucher Successfully Redeemed at Your Business'
  template.description = 'Sent to the vendor when a constituent redeems a voucher at their business.'
  template.body = <<~TEXT
    {{ header_text }}

    Dear {{ vendor_business_name }},

    We are confirming that a voucher has been successfully redeemed at your business by {{ user_first_name }}.

    ## Transaction details

    - Voucher Code: {{ voucher_code }}
    - Transaction Date: {{ transaction_date_formatted }}
    - Transaction Amount: {{ transaction_amount_formatted }}
    - Transaction Reference: {{ transaction_reference_number }}
    - Expiration Date: {{ expiration_date_formatted }}

    ## Voucher status

    - Value Redeemed: {{ redeemed_value_formatted }}
    - Remaining Balance: {{ remaining_balance_formatted }}
    {{ remaining_value_message_text }}
    {{ fully_redeemed_message_text }}

    Payment for this transaction will be processed according to your vendor agreement. You can view all your transaction history in your vendor portal.

    If you have any questions about this transaction, please contact our team at {{ support_email }} or call (410) 767-6960.

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text vendor_business_name user_first_name voucher_code transaction_date_formatted transaction_amount_formatted transaction_reference_number expiration_date_formatted redeemed_value_formatted remaining_balance_formatted remaining_value_message_text fully_redeemed_message_text footer_text support_email],
    'optional' => []
  }
  template.version = 1
end
Rails.logger.debug 'Seeded voucher_notifications_voucher_redeemed (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
