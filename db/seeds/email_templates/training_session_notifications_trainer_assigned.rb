# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'training_session_notifications_trainer_assigned', format: :text, locale: 'en') do |template|
  template.subject = 'New Training Assignment'
  template.description = 'Sent to a trainer when a training session has been assigned to them.'
  template.body = <<~TEXT
    {{ header_text }}

    Open training assignment:
    {{ training_assignment_url }}

    Hello {{ trainer_full_name }},

    You've been assigned as the trainer for {{ constituent_full_name }}. Please contact them to schedule your first session. More information is below.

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
                     application_id footer_text training_assignment_url],
    'optional' => %w[training_session_schedule_text]
  }
  template.version = 1
end
Rails.logger.debug 'Seeded training_session_notifications_trainer_assigned (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
