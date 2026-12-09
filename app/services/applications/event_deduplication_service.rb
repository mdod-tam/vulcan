# frozen_string_literal: true

module Applications
  # Merges duplicate events from mixed sources by fingerprint and time bucket.
  class EventDeduplicationService < BaseService
    # Groups use fixed buckets, not a sliding window.
    # Duplicates on two sides of a bucket boundary both stay.
    DEDUPLICATION_WINDOW = 1.minute

    def self.event_time(event)
      event.is_a?(ProofReview) ? event.reviewed_at : event.created_at
    end

    # @param events [Array<Notification, ApplicationStatusChange, Event, ProofReview>]
    # @return [Array] one event per duplicate group, newest first
    def deduplicate(events)
      return [] if events.blank?

      grouped_events = events.group_by do |event|
        [
          event_fingerprint(event),
          (self.class.event_time(event).to_i / DEDUPLICATION_WINDOW) * DEDUPLICATION_WINDOW
        ]
      end

      deduplicated = grouped_events.values.map { |group| select_best_event(group) }
      deduplicated.sort_by { |event| [self.class.event_time(event), event.id || 0] }.reverse
    end

    private

    # Events with equal fingerprints in one bucket are duplicates.
    def event_fingerprint(event)
      # The record id makes each application_created event unique.
      return "application_created_#{event.id}" if event.respond_to?(:action) && event.action == 'application_created'

      action = generic_action(event)
      details = fingerprint_details(event)
      [action, details].compact.join('_').presence || "default_fingerprint_#{event.class.name.underscore}_#{event.id || event.created_at.to_i}"
    end

    def fingerprint_details(event)
      case event
      when ApplicationStatusChange
        fingerprint_for_status_change(event)
      when Notification
        fingerprint_for_notification(event)
      when Event
        fingerprint_for_event(event)
      when ProofReview
        fingerprint_for_proof_review(event)
      end
    end

    def fingerprint_for_status_change(event)
      if event.metadata&.[](:change_type) == 'disability_certification' ||
         event.metadata&.[]('change_type') == 'disability_certification'
        nil
      else
        "#{event.from_status}-#{event.to_status}"
      end
    end

    def fingerprint_for_proof_review(event)
      event.id.to_s
    end

    def fingerprint_for_notification(event)
      metadata = event.metadata.is_a?(Hash) ? event.metadata.stringify_keys : {}

      case event.action
      when 'provider_info_requested', 'proof_resubmission_requested'
        [event.recipient_id, metadata['secure_request_form_id'], metadata['request_batch_id']].compact.join('-')
      when 'cert_upload_requested'
        metadata['secure_request_form_id'].to_s
      when 'equipment_shipment_notice', 'equipment_pickup_ready'
        event.id.to_s
      end
    end

    def fingerprint_for_event(event)
      metadata = event.metadata.is_a?(Hash) ? event.metadata.stringify_keys : {}
      return metadata['operation_id'].presence || event.id.to_s if event.action.start_with?('equipment_')
      return metadata['operation_id'].presence || event.id.to_s if event.action.in?(Icanconnect::FINANCIAL_HISTORY_ACTIONS)
      return metadata['operation_id'].presence || event.id.to_s if event.auditable_type == 'Voucher'

      case event.action
      when *AuditEventService::MUTATION_ACTIONS
        # Display every recorded mutation, including changes with identical visible masks.
        event.id.to_s
      when 'duplicate_review_case_opened', 'duplicate_review_case_resolved', 'duplicate_review_case_resumed'
        metadata['duplicate_review_case_id'].to_s
      when 'provider_info_request_revoked', 'proof_resubmission_request_revoked'
        [metadata['secure_request_form_id'], metadata['request_batch_id']].compact.join('-')
      when 'cert_upload_request_revoked'
        metadata['secure_request_form_id'].to_s
      when 'proof_resubmission_request_failed'
        metadata['proof_review_id'].to_s
      when 'shipment_added', 'shipment_corrected', 'fulfillment_mode_changed',
           'initial_voucher_issuance_attention', 'document_signing_request_unconfirmed', 'document_signing_follow_up_failed',
           'evaluator_reassigned', 'evaluation_working_notes_updated',
           'capability_granted', 'capability_removed', 'trainer_access_removed', 'evaluator_access_removed', 'trainer_reassigned'
        # Distinct operation IDs retain real changes made in the same minute.
        metadata['operation_id'].presence || event.id.to_s
      end
    end

    def generic_action(event)
      case event
      when Notification, Event
        certification_status_change_action(event) || event.action.to_s
      when ApplicationStatusChange
        if event.metadata&.[](:change_type) == 'disability_certification' ||
           event.metadata&.[]('change_type') == 'disability_certification'
          "disability_certification_#{event.to_status}"
        else
          "status_change_#{event.to_status}"
        end
      when ProofReview
        "proof_#{event.status}"
      else
        event.class.name.underscore
      end
    end

    # The certification status writer logs this event beside its history row. Both name the same
    # transition, so the event takes the history row's action and the more specific row is kept.
    def certification_status_change_action(event)
      return unless event.is_a?(Event) && event.action == 'disability_certification_status_changed'

      new_status = event.metadata.stringify_keys['new_status'] if event.metadata.is_a?(Hash)
      "disability_certification_#{new_status}" if new_status.present?
    end

    # Highest priority_score wins. The newest event breaks a tie.
    def select_best_event(group)
      group.max_by do |event|
        [priority_score(event), self.class.event_time(event), event.id || 0]
      end
    end

    def priority_score(event)
      return 4 if event.respond_to?(:action) && event.action == 'application_created'

      case event
      when ApplicationStatusChange
        3
      when ProofReview, Event
        2
      when Notification
        1
      else
        0
      end
    end
  end
end
