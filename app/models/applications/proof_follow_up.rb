# frozen_string_literal: true

module Applications
  # Select one outstanding request per application before sorting and pagination.
  # A link can expire while the proof is still owed. Issuing the link alone starts no wait.
  module ProofFollowUp
    def self.join_sql
      <<~SQL.squish
        LEFT JOIN LATERAL (
          SELECT requests.kind,
                 CASE WHEN failed THEN 'failed'
                      WHEN mailed THEN 'mailed'
                      WHEN postal THEN 'printing'
                      WHEN requested_at IS NOT NULL THEN 'requested'
                      WHEN queued THEN 'queued'
                      ELSE 'unknown' END AS delivery,
                 CASE WHEN NOT failed THEN requested_at END AS requested_at
          FROM (#{delivery_sql}) requests
          WHERE NOT closed AND (NOT revoked OR failed)
          ORDER BY failed DESC, requested_at ASC NULLS LAST, id DESC
          LIMIT 1
        ) proof_follow_up ON TRUE
      SQL
    end

    def self.delivery_sql
      <<~SQL.squish
        SELECT f.id, f.kind,
               f.status = #{SecureRequestForm.statuses.fetch('revoked')} OR f.revoked_at IS NOT NULL AS revoked,
               f.status = #{SecureRequestForm.statuses.fetch('submitted')} OR f.submitted_at IS NOT NULL
                 OR p.canceled_at IS NOT NULL OR p.mail_discarded_at IS NOT NULL OR p.follow_up_closed_at IS NOT NULL AS closed,
               COALESCE(n.delivery_status IN ('error', 'suppressed'), FALSE)
                 OR COALESCE(e.state = 'failed', FALSE) OR e.bounced_at IS NOT NULL OR e.complained_at IS NOT NULL AS failed,
               n.delivery_status = 'queued' OR f.status = #{SecureRequestForm.statuses.fetch('preparing_email')} AS queued,
               f.recipient_channel = #{SecureRequestForm.recipient_channels.fetch('letter')} AS postal,
               p.mail_handoff_at IS NOT NULL AS mailed,
               CASE WHEN f.recipient_channel = #{SecureRequestForm.recipient_channels.fetch('letter')} THEN p.mail_handoff_at
                    WHEN e.id IS NOT NULL THEN COALESCE(e.accepted_at, e.delivered_at)
                    WHEN n.delivery_status IN ('submitted', 'delivered', 'opened') THEN f.sent_at END AS requested_at
        FROM (#{latest_forms.to_sql}) f
        LEFT JOIN LATERAL (
          SELECT delivery_status FROM notifications
          WHERE notifiable_type = 'Application' AND notifiable_id = f.application_id
            AND action = 'proof_resubmission_requested' AND metadata->>'secure_request_form_id' = f.id::text
          ORDER BY id DESC LIMIT 1
        ) n ON TRUE
        LEFT JOIN LATERAL (
          SELECT id, state, accepted_at, delivered_at, bounced_at, complained_at FROM email_delivery_attempts
          WHERE origin_type = 'SecureRequestForm' AND origin_id = f.id AND application_id = f.application_id
            AND mail_action IN ('ApplicationNotificationsMailer#proof_requested', 'ApplicationNotificationsMailer#proof_rejected')
          ORDER BY attempted_at DESC, id DESC LIMIT 1
        ) e ON TRUE
        LEFT JOIN LATERAL (
          SELECT mail_handoff_at, canceled_at, mail_discarded_at, follow_up_closed_at FROM print_queue_items
          WHERE secure_request_form_id = f.id AND application_id = f.application_id
          ORDER BY id DESC LIMIT 1
        ) p ON TRUE
      SQL
    end

    def self.latest_forms
      forms = SecureRequestForm.arel_table
      applications = Application.arel_table
      outstanding = SecureRequestForm::PROOF_TYPES_BY_KIND.map do |kind, type|
        approved = Application.public_send("#{type}_proof_statuses").fetch('approved')
        needed = applications["#{type}_proof_status"].not_eq(approved)
        needed = needed.and(applications[:income_proof_required].eq(true)) if type == 'income'
        forms[:kind].eq(SecureRequestForm.kinds.fetch(kind)).and(needed)
      end
      SecureRequestForm.where(forms[:application_id].eq(applications[:id]))
                       .where(applications[:status].in(Application.statuses.values_at('awaiting_proof', 'reminder_sent')))
                       .where(outstanding.reduce(&:or))
                       .select('DISTINCT ON (kind, recipient_id) id, kind, application_id, recipient_channel, sent_at, status, revoked_at, submitted_at')
                       .order(:kind, :recipient_id, sent_at: :desc, id: :desc)
    end
    private_class_method :delivery_sql, :latest_forms
  end
end
