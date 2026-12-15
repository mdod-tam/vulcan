# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'training_session_notifications_training_scheduled', format: :text, locale: 'en') do |template|
  template.subject = 'Training Session Scheduled'
  template.description = 'Sent to the user when their training session has been scheduled.'
  template.body = <<~TEXT
    {{ header_text }}

    Hello {{ constituent_full_name }},

    TRAINING SESSION SCHEDULED
    Your training session has been scheduled with {{ trainer_full_name }}.

    Training Details:
    - Date: {{ scheduled_date_formatted }}
    - Time: {{ scheduled_time_formatted }}
    - Trainer: {{ trainer_full_name }}

    If you need to reschedule or have any questions, please contact your trainer directly:
    - Email: {{ trainer_email }}
    - Phone: {{ trainer_phone_formatted }}

    We look forward to helping you with your training session!
    Location or meeting instructions: {{ scheduled_location }}

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text constituent_full_name scheduled_date_formatted scheduled_time_formatted
                     trainer_full_name trainer_email trainer_phone_formatted footer_text],
    'optional' => %w[scheduled_location]
  }
  template.version = 1
end
Rails.logger.debug 'Seeded training_session_notifications_training_scheduled (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
