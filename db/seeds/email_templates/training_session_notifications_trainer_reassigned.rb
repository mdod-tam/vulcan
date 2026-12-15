# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'training_session_notifications_trainer_reassigned', format: :text, locale: 'en') do |template|
  template.subject = 'Training Reassigned to You'
  template.description = 'Sent to a trainer when open training has been transferred to them.'
  template.body = <<~TEXT
    {{ header_text }}

    Hello {{ trainer_full_name }},

    Open training for {{ constituent_full_name }} has been transferred to you. Any appointment already scheduled has not changed: {{ training_session_schedule_text }}. Please confirm the arrangements with the constituent.

    Constituent details:
    - Name: {{ constituent_full_name }}
    - Email: {{ constituent_email }}
    - Phone: {{ constituent_phone_formatted }}
    - Address: {{ constituent_address_formatted }}
    - Disabilities: {{ constituent_disabilities_text_list }}

    Communication preferences:
    - Preferred language: {{ constituent_language }}
    - Preferred contact method: {{ constituent_contact_method }}
    - Communication modality: {{ constituent_communication_modality }}

    Application ID: {{ application_id }}

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text trainer_full_name constituent_full_name constituent_email
                     constituent_phone_formatted constituent_address_formatted constituent_disabilities_text_list
                     constituent_language constituent_contact_method constituent_communication_modality
                     application_id training_session_schedule_text footer_text],
    'optional' => []
  }
  template.version = 1
end
Rails.logger.debug 'Seeded training_session_notifications_trainer_reassigned (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
