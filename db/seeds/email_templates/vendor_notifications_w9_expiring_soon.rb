# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'vendor_notifications_w9_expiring_soon', format: :text, locale: 'en') do |template|
  template.subject = 'Action Required: Your W9 Form is Expiring Soon'
  template.description = 'Sent to a vendor as a warning that their W9 form on file is nearing its expiration date.'
  template.body = <<~TEXT
    {{ header_text }}

    Dear {{ vendor_business_name }},

    {{ status_box_warning_text }}

    Your W9 form will expire in {{ days_until_expiry }} days on {{ expiration_date_formatted }}.

    To ensure uninterrupted service and payment processing, please submit an updated W9 form before the expiration date.

    ## How to submit your updated W-9

    1. IRS W-9 PDF:
       https://www.irs.gov/pub/irs-pdf/fw9.pdf
    2. Complete and sign the form
    3. Vendor portal link:
       {{ vendor_portal_url }}
    4. Navigate to "Profile" and upload your new W9 form

    If you have already submitted an updated W9 form, please disregard this message.

    {{ status_box_info_text }}

    If you have any questions or need assistance, please contact our team at {{ support_email }} or call (410) 767-6960.

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text vendor_business_name status_box_warning_text days_until_expiry
                     expiration_date_formatted vendor_portal_url status_box_info_text footer_text support_email],
    'optional' => []
  }
  template.version = 1
end
Rails.logger.debug 'Seeded vendor_notifications_w9_expiring_soon (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
