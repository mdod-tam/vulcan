# frozen_string_literal: true

module Applications
  # What a recorded income, residency, or ID decision sets in motion once it has committed: the rejection-limit
  # notices, then either the rejection audit with a secure resubmission request or the approval record.
  #
  # The writers that record a decision schedule this after their transaction commits, for every decision they record:
  # a new one, including a later rejection or an approval after a replacement. Request replays do not follow up.
  # A disability certification rejection has its own follow-up in DisabilityCertificationReviewer, so a certification
  # review must never be scheduled here.
  class ProofDecisionFollowUp
    def self.resubmission_failure_for(review)
      Event.where(action: 'proof_resubmission_request_failed', auditable: review.application)
           .where("metadata->>'proof_review_id' = ?", review.id.to_s)
           .order(created_at: :desc, id: :desc)
           .pick(:metadata) || {}
    end

    # @raise [ArgumentError] when the review is not an income, residency, or ID review
    def initialize(review)
      unless ProofReview.reviewable_proof_type?(review.proof_type)
        raise ArgumentError, "#{review.proof_type.inspect} reviews have their own follow-up, not ProofDecisionFollowUp"
      end

      @review = review
    end

    def call
      notify_rejection_limit
      # Skip when the applicant or the admin record is missing.
      return unless application&.user.present? && admin.present?

      review.status_rejected? ? request_resubmission : record_approval
    rescue StandardError => e
      Rails.logger.error "Failed to process proof review #{review.id} actions for application #{review.application_id}: #{e.class.name}"
      raise
    end

    private

    attr_reader :review

    delegate :application, :admin, to: :review

    def notify_rejection_limit
      total = review.rejection_total
      return unless total

      send_max_rejections_warning if total >= ProofReview::MAX_REJECTIONS
      send_archive_notice if total > ProofReview::MAX_REJECTIONS
    end

    def send_max_rejections_warning
      # Each rejection at the limit records a staff warning. Its operation id keeps distinct
      # decisions while the canonical audit window suppresses a retry of the same decision.
      AuditEventService.log(
        action: 'max_rejections_warning',
        actor: admin,
        auditable: application,
        metadata: { recipient_id: admin.id, operation_id: operation_id('max_rejections_warning') }
      )

      NotificationService.create_and_deliver!(
        type: 'max_rejections_warning',
        recipient: admin,
        actor: admin,
        notifiable: application,
        channel: :email,
        deliver: false
      )
    rescue StandardError => e
      Rails.logger.error "Failed to record rejection limit warning for ProofReview #{review.id}: #{e.class.name}"
    end

    def send_archive_notice
      application.with_lock do
        operation = operation_id('archive_notice')
        notices = Notification.where(action: 'max_rejections_reached', notifiable: application)
        next if notices.exists?(["metadata->>'operation_id' = ?", operation])

        notification = NotificationService.create_and_deliver!(
          type: 'max_rejections_reached', recipient: application.user, actor: admin, notifiable: application,
          metadata: { proof_review_id: review.id, operation_id: operation }, channel: :email, deliver: false
        )
        # The row records intent. Rendering, artifact creation and enqueue run after this transaction commits.
        ActiveRecord.after_all_transactions_commit do
          EmailDelivery::NotificationDispatch.new(notification, channel: :email).call
        end
      end
    end

    def request_resubmission
      log_rejection_audit_event
      issue_resubmission_form
    end

    def issue_resubmission_form
      # An application archived by this rejection is sent the archive notice, not an upload link it could not use.
      return if application.status_archived?

      result = RequestProofResubmission.new(
        application: application,
        actor: admin,
        proof_type: review.proof_type.to_sym,
        proof_review: review
      ).call
      return unless result.failure?

      Rails.logger.warn("Proof resubmission request failed for ProofReview #{review.id}: #{result.message}")
      log_resubmission_request_failure(result.message, result.data || {})
    rescue StandardError => e
      Rails.logger.error "Failed to request proof resubmission for ProofReview #{review.id}: #{e.class.name}"
      log_resubmission_request_failure(e.class.name)
    end

    # The rejection stands when its secure link cannot be sent. This audit event lets staff follow up.
    # This method does not try a different recipient.
    # delivery_suppressed means that the email controls stopped the email on purpose. It is not a delivery failure.
    def log_resubmission_request_failure(reason, data = {})
      AuditEventService.log(
        action: 'proof_resubmission_request_failed',
        actor: admin,
        auditable: application,
        metadata: { proof_type: review.proof_type, proof_review_id: review.id, reason: reason.to_s,
                    delivery_suppressed: data[:delivery_suppressed].presence, delivery_failure_code: data[:delivery_failure_code] }.compact
      )
    rescue StandardError => e
      Rails.logger.error "Failed to record proof resubmission request failure for ProofReview #{review.id}: #{e.class.name}"
    end

    # Each decision has its own operation id. Without one, the audit dedup window keeps only the first event of an
    # action for an application, so two proofs decided within it would lose the second event.
    def operation_id(outcome)
      "proof-review-#{review.id}-#{outcome}"
    end

    def log_rejection_audit_event
      AuditEventService.log(
        action: 'proof_rejected',
        actor: admin,
        auditable: application,
        metadata: {
          proof_type: review.proof_type,
          proof_review_id: review.id,
          rejection_reason: review.rejection_reason,
          submission_method: review.submission_method,
          rejection_reason_code: review.rejection_reason_code,
          operation_id: operation_id('rejected')
        }.compact
      )
    end

    # Records a notification for Recent Notifications, but sends no email or letter.
    # Constituents see the proof status in the portal. Staff see the audit event.
    def record_approval
      AuditEventService.log(
        action: 'proof_approved',
        actor: admin,
        auditable: application,
        metadata: { proof_type: review.proof_type, proof_review_id: review.id, operation_id: operation_id('approved') }
      )

      # Queries filter on notifiable_type: 'Application', so the notifiable must be the application.
      NotificationService.create_and_deliver!(
        type: 'proof_approved',
        recipient: approval_recipient,
        actor: admin,
        notifiable: application,
        metadata: { proof_type: review.proof_type, proof_review_id: review.id },
        channel: :email,
        deliver: false
      )
    rescue StandardError => e
      Rails.logger.error "Failed to send proof_approved notification for ProofReview #{review.id} via NotificationService: #{e.class.name}"
      # A notification error must not fail the review.
    end

    def approval_recipient
      resolver = SecureRequestRecipientResolver.new(application: application)
      default_recipient_id = resolver.default_recipient_ids.first

      resolver.known_recipients.find { |recipient| recipient.id == default_recipient_id } || application.user
    end
  end
end
