# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'training_session_notifications_training_no_show', format: :text, locale: 'en') do |template|
  template.subject = 'Training Session No Show'
  template.description = 'Sent to the user when they have not shown up for their scheduled training session.'
  template.body = <<~TEXT
    {{ header_text }}

    Hello {{ constituent_full_name }},

    We noticed you did not attend your training session scheduled for {{ scheduled_date_time_formatted }}. If you need to reschedule, please contact your trainer at {{ trainer_email }} or our support team at {{ support_email }}.

    Thank you,
    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text constituent_full_name scheduled_date_time_formatted trainer_email
                     support_email footer_text],
    'optional' => []
  }
  template.version = 1
end
Rails.logger.debug 'Seeded training_session_notifications_training_no_show (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
