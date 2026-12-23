# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'application_notifications_proof_needs_review_reminder', format: :text, locale: 'en') do |template|
  template.subject = 'Applications awaiting review'
  template.description = 'Sent to administrators summarizing applications that have been awaiting review for too long (e.g., > 3 days).'
  template.body = <<~TEXT
    {{ header_text }}

    Dear {{ admin_full_name }},

    These applications have been waiting more than 3 days for document review.

    Review pending applications:
    {{ admin_dashboard_url }}

    ## Pending applications ({{ stale_reviews_count }})

    {{ stale_reviews_text_list }}

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text admin_full_name stale_reviews_count stale_reviews_text_list
                     admin_dashboard_url footer_text],
    'optional' => []
  }
  template.version = 1
end
Rails.logger.debug 'Seeded application_notifications_proof_needs_review_reminder (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
