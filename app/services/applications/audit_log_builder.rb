# frozen_string_literal: true

module Applications
  class AuditLogBuilder < BaseService
    attr_reader :application, :delivery_owners_by_id

    def initialize(application)
      super()
      @application = application
      @delivery_owners_by_id = {}
    end

    def build_audit_logs
      return [] unless application

      events = ([build_creation_event] + combined_events).sort_by { |event| [EventDeduplicationService.event_time(event), event.id || 0] }.reverse
      preload_display_dependencies(events)
      events
    rescue StandardError => e
      Rails.logger.error "Failed to build audit logs: #{e.class.name}"
      add_error("Failed to build audit logs: #{e.message}")
      []
    end

    def build_deduplicated_audit_logs
      return [] unless application

      events = EventDeduplicationService.new.deduplicate([build_creation_event] + combined_events)
      preload_display_dependencies(events)
      events
    rescue StandardError => e
      Rails.logger.error "Failed to build deduplicated audit logs: #{e.class.name}"
      add_error("Failed to build deduplicated audit logs: #{e.message}")
      []
    end

    private

    def preload_display_dependencies(events)
      ActiveRecord::Associations::Preloader.new(
        records: events.grep(Event) + events.grep(ApplicationStatusChange), associations: :user
      ).call
      ActiveRecord::Associations::Preloader.new(records: events.grep(ProofReview), associations: :admin).call

      notifications = events.grep(Notification)
      ActiveRecord::Associations::Preloader.new(records: notifications, associations: :actor).call
      recipient_notifications = notifications.select do |notification|
        notification.action.in?(%w[provider_info_requested proof_resubmission_requested])
      end
      ActiveRecord::Associations::Preloader.new(records: recipient_notifications, associations: :recipient).call
      EmailDelivery::Visibility.preload(notifications.select do |notification|
        notification.action.in?(%w[max_rejections_reached equipment_shipment_notice equipment_pickup_ready])
      end)
      preload_delivery_owners(events)
    end

    def preload_delivery_owners(events)
      owner_ids = events.grep(Notification).filter_map do |notification|
        notification.metadata&.[]('delivery_owner_id')
      end
      @delivery_owners_by_id = User.where(id: owner_ids.map(&:to_i).uniq).index_by(&:id)
    end

    def build_creation_event
      # Prefer the persisted event to preserve its recorded actor.
      persisted = Event
                  .select('id, user_id, action, created_at, metadata, change_values, auditable_type, auditable_id')
                  .where(action: 'application_created', auditable_type: 'Application', auditable_id: application.id)
                  .order(created_at: :asc)
                  .first

      return persisted if persisted.present?

      persisted_by_metadata = Event
                              .select('id, user_id, action, created_at, metadata, change_values, auditable_type, auditable_id')
                              .where(action: 'application_created')
                              .where("(metadata->>'application_id' = ?) OR metadata @> ?", application.id.to_s, { application_id: application.id }.to_json)
                              .order(created_at: :asc)
                              .first

      return persisted_by_metadata if persisted_by_metadata.present?

      # Without a persisted creation event, the fallback uses current application attributes.
      Event.new(
        user: application.user,
        auditable: application,
        action: 'application_created',
        created_at: application.created_at,
        metadata: {
          'submission_method' => application.submission_method,
          'initial_status' => application.status
        }
      )
    end

    def combined_events
      [
        load_proof_reviews,
        load_status_changes,
        load_notifications,
        load_application_events,
        load_equipment_events,
        load_user_profile_changes
      ].flatten
    end

    def load_proof_reviews
      ProofReview
        .select('id, application_id, admin_id, proof_type, status, created_at, reviewed_at, rejection_reason, rejection_reason_code, notes')
        .where(application_id: application.id)
        .recent
        .to_a
    end

    def load_status_changes
      ApplicationStatusChange
        .select('id, application_id, user_id, from_status, to_status, created_at, metadata, notes')
        .where(application_id: application.id)
        .order(created_at: :desc)
        .to_a
    end

    def load_notifications
      Notification
        .select('id, recipient_id, actor_id, notifiable_id, notifiable_type, action, read_at, created_at, message_id, delivery_status, metadata')
        .where(notifiable_type: 'Application', notifiable_id: application.id)
        .where(action: %w[
                 disability_certification_requested
                 disability_certification_received
                 disability_certification_approved
                 disability_certification_rejected
                 provider_info_requested
                 proof_resubmission_requested
                 cert_upload_requested
                 review_requested
                 documents_requested
                 max_rejections_reached
                 equipment_shipment_notice
                 equipment_pickup_ready
               ])
        .order(created_at: :desc)
        .to_a
    end

    def load_application_events
      Event
        .select('id, user_id, action, created_at, metadata, change_values, auditable_type, auditable_id')
        .where(
          "action IN (?) AND (metadata->>'application_id' = ? OR metadata @> ? OR (auditable_type = 'Application' AND auditable_id = ?))",
          %w[
            voucher_assigned voucher_redeemed voucher_expired voucher_cancelled
            initial_voucher_issuance_attention
            document_signing_request_unconfirmed document_signing_follow_up_failed
            application_created application_post_creation_step_failed
            duplicate_review_case_resolved
            evaluator_assigned evaluator_reassigned trainer_assigned trainer_unassigned trainer_reassigned
            trainer_access_removed evaluator_access_removed
            evaluation_working_notes_updated
            disability_certification_requested disability_certification_status_changed
            alternate_contact_updated certifying_professional_info_updated proof_secure_submission_refused
            proof_resubmission_request_failed
            provider_info_request_revoked proof_resubmission_request_revoked
            proof_resubmission_request_expired
            cert_upload_request_revoked cert_upload_request_expired
            proof_submitted_via_secure_form cert_submitted_via_secure_form
          ],
          application.id.to_s,
          { application_id: application.id }.to_json,
          application.id
        )
        .order(created_at: :desc)
        .to_a
    end

    def load_user_profile_changes
      user_ids = [application.user_id]
      user_ids << application.managing_guardian_id if application.managing_guardian_id.present?

      Event
        .select('id, user_id, action, created_at, metadata, change_values, auditable_type, auditable_id')
        .where(action: ['profile_updated', *UserProfile::PROFILE_CHANGE_ON_BEHALF_ACTIONS])
        .where(
          "(action = 'profile_updated' AND user_id IN (?)) OR (action IN (?) AND metadata->>'user_id' IN (?))",
          user_ids, UserProfile::PROFILE_CHANGE_ON_BEHALF_ACTIONS, user_ids.map(&:to_s)
        )
        .order(created_at: :desc)
        .to_a
    end

    def load_equipment_events
      related = Event.where(auditable: application).or(Event.with_metadata(:application_id, application.id))
                     .or(Event.with_metadata(:application_ids, [application.id]))
      units = EquipmentItem.where(application_id: application.id)
      unit_ids = units.ids
      related = related.or(Event.where(auditable_type: 'EquipmentItem', auditable_id: unit_ids))
      related = related.or(Event.where(auditable_type: 'Evaluation', auditable_id: application.evaluations.select(:id)))
                       .or(Event.where(auditable_type: 'TrainingSession', auditable_id: application.training_sessions.select(:id)))
                       .or(Event.where(auditable_type: 'ApplicationServiceExpense', auditable_id: application.application_service_expenses.select(:id)))
      unit_ids.each { |id| related = related.or(Event.with_metadata(:equipment_item_ids, [id])) }
      acquisition_bids = BidGroupLine.where(id: units.select(:acquisition_bid_group_line_id)).select(:bid_group_id)
      related = related.or(Event.where(auditable_type: 'BidGroup', auditable_id: acquisition_bids))
      equipment = Event.where("action LIKE 'equipment\\_%' ESCAPE '\\'")
      financial = Event.where(action: Icanconnect::FINANCIAL_HISTORY_ACTIONS)
      equipment.or(financial).merge(related).order(created_at: :desc, id: :desc).to_a
    end
  end
end
