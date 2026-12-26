# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'application_notifications_income_threshold_exceeded', format: :text, locale: 'en') do |template|
  template.subject = 'Important Information About Your MAT Application'
  template.description = 'Sent when an application is rejected because income exceeds the eligibility threshold.'
  template.body = <<~TEXT
    {{ header_text }}

    Dear {{ constituent_first_name }},

    We have reviewed your application for the Maryland Accessible Telecommunications program.

    ## Application rejected

    Unfortunately, we are unable to approve your application at this time because your reported annual income exceeds our program's eligibility threshold.

    Your household size: {{ household_size }}
    Your reported annual income: {{ annual_income_formatted }}
    Maximum income threshold for your household size: {{ threshold_formatted }}

    {{ additional_notes }}

    If your financial situation changes, or if you believe this determination was made in error, you may submit a new application with updated information.

    If you have any questions or need assistance, please contact our team at {{ support_email }} or call (410) 767-6960.

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text constituent_first_name annual_income_formatted household_size threshold_formatted footer_text support_email],
    'optional' => %w[additional_notes]
  }
  template.version = 1
end
Rails.logger.debug 'Seeded application_notifications_income_threshold_exceeded (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
