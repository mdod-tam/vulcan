# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'vendor_notifications_w9_expired', format: :text, locale: 'en') do |template|
  template.subject = 'W9 Form Has Expired'
  template.description = 'Sent to a vendor when their W9 form on file has expired, requiring them to upload a new one to continue receiving payments.'
  template.body = <<~TEXT
    {{ header_text }}

    Dear {{ vendor_business_name }},

    {{ status_box_error_text }}
    {{ status_box_warning_text }}

    Your W9 form expired on {{ expiration_date_formatted }}.

    To resume payment processing for voucher transactions, please submit an updated W9 form as soon as possible.

    ## How to submit your updated W-9

    1. IRS W-9 PDF:
       https://www.irs.gov/pub/irs-pdf/fw9.pdf
    2. Complete and sign the form
    3. Vendor portal link:
       {{ vendor_portal_url }}
    4. Navigate to "Profile" and upload your new W9 form

    {{ status_box_info_text }}

    If you have already submitted an updated W9 form, please disregard this message.

    If you have any questions or need assistance, please contact our team at {{ support_email }} or call (410) 767-6960.

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text vendor_business_name status_box_error_text status_box_warning_text
                     expiration_date_formatted status_box_info_text vendor_portal_url footer_text support_email],
    'optional' => []
  }
  template.version = 1
end
Rails.logger.debug 'Seeded vendor_notifications_w9_expired (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
