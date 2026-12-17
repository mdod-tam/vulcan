# frozen_string_literal: true

EmailTemplate.find_or_create_by!(name: 'training_session_notifications_training_completed', format: :text, locale: 'en') do |template|
  template.subject = 'Your training report is ready'
  template.description = 'Sent after a trainer submits a completed training report.'
  template.body = <<~TEXT
    {{ header_text }}

    Hello {{ recipient_full_name }},

    Your training with {{ trainer_full_name }} for {{ constituent_full_name }} was completed on {{ completed_date_formatted }} at {{ completed_time_formatted }}.

    {{ report_access_text }}
    {{ report_url }}

    The summary keeps the language in which your trainer wrote it.

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text recipient_full_name constituent_full_name trainer_full_name
                     completed_date_formatted completed_time_formatted report_access_text report_url footer_text],
    'optional' => []
  }
  template.version = 1
end
