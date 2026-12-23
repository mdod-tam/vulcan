# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'application_notifications_max_rejections_reached', format: :text, locale: 'en') do |template|
  template.subject = 'Important Application Status Update'
  template.description = 'Sent when an application is archived because the maximum number of document revision attempts has been reached.'
  template.body = <<~TEXT
    {{ header_text }}

    Dear {{ user_first_name }},

    We regret to inform you that your application (ID: {{ application_id }}) has been archived due to reaching the maximum number of document revision attempts.

    Your current application cannot proceed further in the review process.

    ## Why applications are archived

    Applications may be archived when we are unable to verify eligibility after multiple attempts. This is typically due to:
    - Missing or incomplete documentation
    - Inability to verify residency

    ## Future applications

    If you submit a new application, please have the following ready:
    - Current proof of Maryland residency
    - Any disability documentation required for the program

    If you have any questions about this decision or need assistance with a future application, please contact our team at {{ support_email }} or call (410) 767-6960.

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text user_first_name application_id footer_text support_email],
    'optional' => []
  }
  template.version = 1
end
Rails.logger.debug 'Seeded application_notifications_max_rejections_reached (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
