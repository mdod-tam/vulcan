# frozen_string_literal: true

module Admin
  module DocumentReviewHelper
    def document_card_badge(application, proof_type, state)
      return badge('Awaiting review', :info) if state.in?(%i[pending resubmitted])
      return badge('Not provided', :neutral) if document_status(application, proof_type).in?(%w[not_requested requested not_reviewed])
      return disability_certification_card_badge(application) if proof_type == :disability_certification

      status_badge(:proof, document_status(application, proof_type), label: proof_status_label(application, proof_type))
    end

    def certification_request_summary(application, actions, forms, total:)
      labels = document_request_labels(forms, secure_number: total > 1 ? total : nil)
      signing = application.document_signing_status_sent? || application.document_signing_status_opened?
      labels << "DocuSeal request #{application.document_signing_status}" if signing && replacement_request?(application, application.document_signing_requested_at)
      deliveries = forms
      request = actions.latest_certification_request
      if request && application.disability_certification_status_requested? && application.disability_certification_requested_at &&
         application.disability_certification_requested_at.iso8601(6) == request.metadata&.dig('certification_request_state', 'issued_at')
        labels << "Provider email requested on #{l(request.created_at.to_date, format: :long)}"
        deliveries = forms + [request]
      end
      [labels, certification_next_action(application, labels, deliveries)]
    end

    # Older invitations can still accept an additional file but cannot replace a refused one.
    def replacement_request?(application, requested_at)
      return true unless application.disability_certification_status_rejected?

      DisabilityCertificationAttachmentService.submission_retention_reason(application, requested_at).nil?
    end

    def certification_next_action(application, requests, deliveries)
      return 'No action needed.' if application.disability_certification_status_approved? || application.status_archived?
      return 'Check the missing certification file.' if application.disability_certification_status_received?
      return 'Check delivery before sending another request.' if document_delivery_failed?(deliveries)
      return 'Await the provider’s response.' if requests.any?
      return 'Check the signed document.' if application.document_signing_status_signed?
      return 'Add a provider email or print the form.' if application.certifying_professional_email.blank? && !application.disability_certification_status_rejected?

      if application.disability_certification_status_rejected? && !proof_not_provided?(application, :disability_certification)
        'Request a corrected certification from the provider.'
      else
        'Request certification from the provider.'
      end
    end

    def previous_certification_channels(changes, forms)
      methods = changes.select { |change| change.to_status == 'requested' }.filter_map { |change| change.metadata&.dig('submission_method') }
      labels = { 'email' => 'Email', 'secure_form' => 'Secure form', 'document_signing' => 'DocuSeal', 'mail' => 'Paper mail' }
      methods << 'secure_form' if forms.any?
      methods.filter_map { |method| labels[method] }.uniq
    end

    def document_delivery_failed?(deliveries)
      deliveries.any? do |record|
        attempt = record.email_delivery_attempts.max_by(&:id)
        DeliveryStatusPresenter.new(record, attempt: attempt).status.in?(%w[failed suppressed bounced complained])
      end
    end

    def document_request_labels(forms, secure_number: nil)
      forms.map do |form|
        if form.recipient_channel_letter?
          document_letter_status(form.print_queue_items.max_by(&:id))
        else
          name = secure_number ? "Secure form #{secure_number}" : 'Secure form'
          "#{name} expires in #{distance_of_time_in_words(Time.current, form.expires_at)} (#{l(form.expires_at, format: :short)})"
        end
      end
    end

    def document_letter_status(letter)
      return "Mailed on #{l(letter.mail_handoff_at.to_date, format: :long)}" if letter.mail_handoff_at?
      return "Downloaded for printing on #{l(letter.released_at.to_date, format: :long)}" if letter.released_at?

      'Letter queued for printing'
    end

    def unresolved_paper_copy?(forms)
      forms.any? { |form| form.recipient_channel_letter? && form.print_queue_items.any?(&:downloaded_copy_to_resolve?) }
    end

    def proof_next_action(forms)
      return 'Check request delivery.' if document_delivery_failed?(forms)

      letters = forms.select(&:recipient_channel_letter?).map { |form| form.print_queue_items.max_by(&:id) }
      return 'Review the letter in the print queue.' if letters.any? { |letter| !letter.mail_handoff_at? }
      return 'Follow up on the mailed request.' if letters.any? { |letter| !letter.follow_up_closed_at? && letter.mail_handoff_at <= 30.days.ago }

      'Await the response.'
    end

    def recent_certification_activity(application, changes)
      change = changes.first
      return unless change

      if change.to_status == 'rejected'
        count = changes.count { |item| item.to_status == 'rejected' }
        label = proof_not_provided?(application, :disability_certification) ? 'Marked not provided' : "Rejection #{count}"
        return review_outcome(label, change.created_at, change.metadata&.dig('rejection_reason'))
      end

      method = change.metadata&.dig('submission_method')
      label = change.to_status.humanize
      label += " via #{method == 'document_signing' ? 'DocuSeal' : method.humanize.downcase}" if method.present? && method != 'admin_review'
      review_outcome(label, change.created_at)
    end

    def recent_proof_activity(application, activities)
      activity = activities.last
      return unless activity

      label = { submission: 'Submitted', resubmission: 'Resubmitted', approval: 'Approved' }[activity.activity_type]
      if activity.activity_type == :rejection
        count = activities.count { |item| item.activity_type == :rejection && !item.source.none_provided? }
        label = activity.source.none_provided? ? 'Marked not provided' : "Rejection #{count}"
        reason = format_proof_history_detail(activity.details, application)
      end
      review_outcome(label, activity.created_at, reason)
    end

    private

    def review_outcome(label, date, reason = nil)
      safe_join([tag.strong("#{label} (#{l(date.to_date, format: :long)})."), strip_tags(reason).presence].compact, ' ')
    end
  end
end
