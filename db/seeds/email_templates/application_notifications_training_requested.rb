# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'application_notifications_training_requested', format: :text, locale: 'en') do |template|
  template.subject = 'Training Requested for Application #{{ application_id }}'
  template.description = 'Sent to the assigned trainer, or administrators for an uncovered training request.'
  template.body = <<~TEXT
    {{ header_text }}

    Hello {{ admin_full_name }},

    {{ constituent_full_name }} requested training for Application \#{{ application_id }} on {{ request_date_formatted }}.

    Application link:
    {{ admin_application_url }}

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text admin_full_name constituent_full_name application_id request_date_formatted admin_application_url footer_text],
    'optional' => []
  }
  template.version = 1
end
