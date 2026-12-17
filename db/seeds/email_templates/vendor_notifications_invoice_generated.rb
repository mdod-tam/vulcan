# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'vendor_notifications_invoice_generated', format: :text, locale: 'en') do |template|
  template.subject = 'New Invoice Generated'
  template.description = 'Sent to a vendor when a new invoice has been generated based on their recent voucher transactions.'
  template.body = <<~TEXT
    New Invoice Generated

    Dear {{ vendor_business_name }},

    A new invoice has been generated for your recent voucher transactions.

    INVOICE DETAILS
    --------------
    Invoice Number: {{ invoice_number }}
    Period: {{ period_start_formatted }} - {{ period_end_formatted }}
    Total Amount: {{ total_amount_formatted }}

    TRANSACTION SUMMARY
    -----------------
    {{ transactions_text_list }}

    NEXT STEPS
    ---------
    Our accounting team will review this invoice and process payment within 30 days.

    A PDF copy of this invoice is attached for your records.

    If you have any questions about this invoice, please contact our team at {{ support_email }} or call (410) 767-6960.

    Thank you for participating in our program!
  TEXT
  template.variables = {
    'required' => %w[vendor_business_name invoice_number period_start_formatted period_end_formatted total_amount_formatted transactions_text_list support_email],
    'optional' => []
  }
  template.version = 1
end
Rails.logger.debug 'Seeded vendor_notifications_invoice_generated (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
