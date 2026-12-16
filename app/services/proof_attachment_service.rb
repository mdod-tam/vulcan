# frozen_string_literal: true

# Attaches proofs for portal resubmission, paper intake, and secure requests.
# UploadedDocument resolves and validates the file. This service owns proof state, audit, and metrics.
# Attachment and proof state changes share its transaction.
#
# Integration tests must call the real attach_proof method.
# A stub can report success without storing an attachment.
class ProofAttachmentService
  class ProofNoLongerNeeded < ArgumentError; end
  class IncomeUpdateUnavailable < ProofNoLongerNeeded; end

  AttachmentEventContext = Struct.new(
    :application, :proof_type, :status, :submission_method,
    :admin, :metadata, :blob_size, :skip_audit_events,
    keyword_init: true
  )
  # Attaches a proof document to an application.
  #
  # @param args [Hash] attachment arguments:
  #   - :application [Application] (required) The application to attach the proof to.
  #   - :proof_type [Symbol] (required) The type of proof (:income, :residency, or :id).
  #   - :blob_or_file [ActiveStorage::Blob, String, ActionDispatch::Http::UploadedFile] (required) The file to attach.
  #     A String is a signed blob ID; see UploadedDocument for how each input is resolved and refused.
  #   - :submission_method [Symbol] (required) The method of submission (:paper, :web, :email, etc.).
  #   - :status [Symbol] (optional, default: :not_reviewed) The status to set for the proof.
  #   - :admin [User] (optional) Acting administrator or signed-in portal submitter.
  #   - :portal_resubmission [Boolean] Recheck portal access and eligibility under the application lock.
  #   - :metadata [Hash] (optional) Additional metadata to store with the attachment audit.
  #   - :signed_ids [Boolean] (optional, default: true) Whether a signed blob ID is an accepted input.
  #   - :min_bytes [Integer, nil] (optional) Smallest accepted file, for channels that require one.
  #
  # @return [Hash] Result hash with :success, :error, and :duration_ms keys.
  # @raise [UploadedDocument::Refused] when the file is refused. The refusal is audited as an attachment failure
  #   and no proof state changes.
  def self.attach_proof(args)
    params = {
      status: :not_reviewed,
      admin: nil,
      metadata: {},
      skip_audit_events: false,
      signed_ids: true,
      min_bytes: nil
    }.merge(args)

    context = {
      application: params.fetch(:application),
      proof_type: params.fetch(:proof_type),
      admin: params.fetch(:admin),
      submission_method: params.fetch(:submission_method),
      metadata: params.fetch(:metadata),
      status: params.fetch(:status)
    }

    with_service_flow(context) do |result|
      perform_attachment_flow(result, params)
    end
  end

  # Rejects a proof without a file.
  #
  # @param application [Application] The application to reject the proof for
  # @param proof_type [Symbol] The type of proof (:income, :residency, or :id)
  # @param admin [User] The admin user performing the rejection (required)
  # @param submission_method [Symbol] The method of submission (:paper, :web, :email, etc.)
  # @param rejection_details [Hash] Details about the rejection, including:
  #   - :decision_key [String] Stable identifier for this decision, retained on request retries (required)
  #   - :reviewed_blob_id [Integer, nil] Reviewed document identifier, or nil for a missing document (required)
  #   - :reason [String] Custom reason text or a fallback for a selected code
  #   - :reason_code [String, nil] The structured reason chosen on the form
  #   - :notes [String, nil] Optional notes explaining the rejection
  #   - :metadata [Hash] Additional metadata to store with the rejection audit
  #
  # @return [Hash] Result hash with :success, :error, and :duration_ms keys
  def self.reject_proof_without_attachment(application:, proof_type:, admin:, submission_method:, **rejection_details)
    context = {
      application: application, proof_type: proof_type, admin: admin,
      submission_method: submission_method, metadata: rejection_details.fetch(:metadata, {}),
      status: :rejected
    }

    key = rejection_details.fetch(:decision_key)
    review = nil
    commit = Applications::ReviewCommit.new(application: application, subject: 'proof review', again: 'reviewing it again') do
      {
        review: application.proof_reviews.find_by(decision_key: key)&.attributes_for_database,
        application: Application.where(id: application.id).pick(:status, "#{proof_type}_proof_status", :total_rejections)
      }
    end
    result = AttachmentOperation.measure("Proof #{proof_type} rejected", on_error: ->(error) { record_failure(error, context) }) do |outcome|
      commit.run(on_committed: ->(error) { review&.log_follow_up_failure(error) }) do
        commit.transaction do
          review = perform_rejection(application: application, proof_type: proof_type, admin: admin,
                                     submission_method: submission_method, rejection_details: rejection_details)
        end
      end
      outcome[:success] = true
      outcome[:proof_review] = review
      outcome[:warning] = commit.warning if commit.warning
    end
    result[:commit_state] = :unknown if result[:error].is_a?(Applications::ReviewCommit::Unconfirmed)
    result
  end

  def self.record_failure(error, context)
    log_error(error, context.fetch(:application).id)
    record_failure_audit_after_transaction(error, context)
  rescue StandardError => e
    Rails.logger.error "Failed to record proof failure: #{e.class.name}"
  end

  # A caller's rollback would remove an audit event written inside its transaction.
  # Write the event after that transaction ends.
  def self.record_failure_audit_after_transaction(error, context)
    transaction = ApplicationRecord.current_transaction
    return log_failure_audit_event(error, context) unless transaction.open?

    transaction.after_commit { log_failure_audit_event(error, context) }
    transaction.after_rollback { log_failure_audit_event(error, context) }
  end

  # The failure audit's metadata. Only a failed result reaches it, so no blob size is reported.
  def self.build_context(result, proof_type, status)
    context = build_base_context(result, proof_type, status)
    add_error_details_to_context(context, result)
    context
  end

  def self.build_base_context(result, proof_type, status)
    {
      proof_type: proof_type,
      status: status,
      success: result[:success],
      duration_ms: result[:duration_ms],
      environment: Rails.env,
      transaction_id: SecureRandom.uuid
    }
  end

  def self.add_error_details_to_context(context, result)
    return unless result[:error]

    context[:error_class] = result[:error].class.name
  end

  class << self
    private

    def perform_attachment_flow(result, params)
      if params[:portal_resubmission]
        income_update_admins = lock_portal_request!(params)
      elsif params[:require_requestable]
        application = params.fetch(:application)
        application.lock!
        raise ProofNoLongerNeeded unless application.proof_requestable_via_secure_form?(params.fetch(:proof_type))
      end
      flow_data = prepare_flow_data(params)

      prepare_income_update!(flow_data)
      attach_and_verify_initial_save(flow_data.application, flow_data.proof_type, flow_data.attachment_param)
      if params[:require_requestable]
        Applications::PostalRequestClosure.fulfill!(application: flow_data.application, kind: "#{flow_data.proof_type}_proof_resubmission", actor: params[:admin])
      end
      context, event_metadata = log_attachment_events_from_flow_data(flow_data, params)
      result[:proof_review] = record_attachment_approval(context) if context.status.to_s == 'approved'
      result[:blob_size] = flow_data.blob_size
      result[:success] = true

      # Keep reconciliation in the attachment transaction so attachment and workflow changes remain atomic.
      # A caller with paper context already active owns final reconciliation. Otherwise, reconcile here,
      # including for a paper submission.
      if params.fetch(:status).to_sym == :approved && !Current.paper_context
        reconcile_if_approved(
          application: flow_data.application,
          admin: params.fetch(:admin),
          proof_type: flow_data.proof_type
        )
      end

      send_notification(context, event_metadata, income_update_admins)
    end

    # Audit and notification foreign keys need these users. Match staff issuance's
    # lock order and refuse a changed applicant instead of locking more users late.
    def lock_portal_request!(params)
      application = params.fetch(:application)
      actor = params.fetch(:admin)
      proof_type = params.fetch(:proof_type).to_s
      applicant_id = application.user_id
      admin_ids = User.admins.ids if proof_type == 'income' && application.status_approved?
      User.lock_for_merge_integrity!(applicant_id, actor, admin_ids, references_only: true)
      application.lock!
      raise ProofNoLongerNeeded unless application.user_id == applicant_id && application.accessible_by?(actor)

      if proof_type == 'income' && application.status_approved?
        raise IncomeUpdateUnavailable unless admin_ids && application.proof_resubmittable_via_portal?(proof_type)

        return User.admins.where(id: admin_ids)
      end

      raise ProofNoLongerNeeded unless application.proof_resubmittable_via_portal?(proof_type)
    end

    # Paper acceptance already owns its attachment audit and notifications. Record the same decision here
    # without running the separate admin-review follow-up or reconciling each proof during paper intake.
    def record_attachment_approval(context)
      blob_id = context.application.document_attachment_for(context.proof_type).blob.id
      decision = ProofReview.record_decision!(
        application: context.application, admin: context.admin, proof_type: context.proof_type, status: :approved,
        decision_key: "attachment-approval:#{context.proof_type}:#{blob_id}", reviewed_blob_id: blob_id
      ) do |review|
        review.record!(submission_method: context.submission_method)
      end
      decision.review
    end

    def prepare_income_update!(flow_data)
      application = flow_data.application
      return unless flow_data.proof_type.to_s == 'income' && application.income_proof_update_available?

      application.lock!
      raise IncomeUpdateUnavailable, 'Income proof no longer needs updating' unless application.income_proof_update_available?

      previous = application.income_proof.blob
      return unless previous && previous.id != flow_data.attachment_param.id && !application.previous_income_proofs.blobs.exists?(id: previous.id)

      application.previous_income_proofs.attach(previous)
    end

    def attach_and_verify_initial_save(application, proof_type, blob)
      application.document_attachment_for(proof_type).attach(blob)
      save_application_with_attachment(application)
      AttachmentOperation.verify_attached!(application, DocumentType.fetch(proof_type).attachment_name)
    end

    def save_application_with_attachment(application)
      application.save!
    rescue StandardError => e
      Rails.logger.error "Save failed for application #{application.id}: #{e.class.name}"
      raise "Failed to save application with attachment: #{e.message}"
    end

    def log_error(error, application_id)
      context = Rails.env.test? ? '[TEST_ATTACHMENT] ' : '[ATTACHMENT_ERROR] '
      message = "#{context}Proof attachment error for application #{application_id}: #{error.class.name}"

      # Digest failures use DEBUG in tests to reduce error log noise.
      if Rails.env.test? && error.message.to_s.match?(/mismatched digest/i)
        Rails.logger.debug(message)
      else
        Rails.logger.error(message)
      end
    end

    # Use a fresh record after the caller's transaction ends.
    # The original object can retain changes from a rollback or refer to a deleted record.
    # Auditing that object could save it and its associations again.
    def log_failure_audit_event(error, context)
      application = Application.find_by(id: context.fetch(:application).id)
      return unless application

      proof_type = context.fetch(:proof_type)

      result_for_context = { success: false, error: error }
      audit_metadata = build_context(result_for_context, proof_type, :attachment_failed)

      safe_submission_method = determine_submission_method(application, context.fetch(:submission_method))
      audit_metadata[:submission_method] = safe_submission_method

      final_metadata = context.fetch(:metadata).merge(audit_metadata)

      AuditEventService.log(
        action: "#{proof_type}_proof_attachment_failed",
        auditable: application,
        actor: context.fetch(:admin) || application.user,
        metadata: final_metadata
      )
    rescue StandardError => e
      Rails.logger.error "Failed to record audit for failure: #{e.class.name}"
    end

    def determine_submission_method(application, submission_method)
      return submission_method.to_sym if submission_method.present?

      method = application.submission_method.presence
      method ? method.to_sym : SubmissionMethodValidator.validate(submission_method)
    end

    # Returns the result. A failure is recorded and returned, not raised. A refused upload is the caller's input to
    # correct, so it is recorded the same way and then raised, as every other upload consumer receives it. It is
    # refused before any proof state changes, so nothing is left to roll back.
    def with_service_flow(context)
      subject = "Proof #{context.fetch(:proof_type)} #{context.fetch(:status)}"
      result = AttachmentOperation.measure(subject, on_error: ->(error) { record_failure(error, context) }) do |outcome|
        ApplicationRecord.transaction { yield(outcome) }
      end
      raise result[:error] if result[:error].is_a?(UploadedDocument::Refused)

      result
    end

    def log_attachment_events(context)
      event_metadata = build_event_metadata(context)

      log_audit_event(context, event_metadata) unless context.skip_audit_events
      update_application_status(context)

      event_metadata
    end

    def build_event_metadata(context)
      attached_blob = context.application.document_attachment_for(context.proof_type).blob
      blob_id = attached_blob&.id

      context.metadata.merge(
        proof_type: context.proof_type,
        submission_method: context.submission_method,
        status: context.status,
        has_attachment: true,
        blob_id: blob_id,
        blob_size: context.blob_size,
        success: true,
        filename: attached_blob&.filename.to_s
      )
    end

    def log_audit_event(context, event_metadata)
      AuditEventService.log(
        action: "#{context.proof_type}_proof_attached",
        auditable: context.application,
        actor: context.admin || context.application.user,
        metadata: event_metadata
      )
    end

    def update_application_status(context)
      attrs = { "#{context.proof_type}_proof_status" => context.status }

      context.application.update!(attrs)
      context.application.reload
    end

    def reconcile_if_approved(application:, admin:, proof_type:)
      actor = admin || Current.user || application.user
      application.reconcile_workflow_state!(
        actor: actor,
        trigger: :"#{proof_type}_proof_approved"
      )
    rescue StandardError => e
      Rails.logger.error "Workflow reconciliation failed for Application #{application.id}: #{e.class.name}"
    end

    def send_notification(context, event_metadata, income_update_admins)
      # The paper intake owns notifications for a paper submission, and while its paper context is active.
      return if context.submission_method.to_sym == :paper || Current.paper_context

      NotificationService.create_and_deliver!(
        type: "#{context.proof_type}_proof_attached",
        recipient: context.application.user,
        actor: context.admin || context.application.user,
        notifiable: context.application,
        metadata: event_metadata
      )
      return unless context.proof_type.to_s == 'income' && context.application.status_approved?

      (income_update_admins || User.admins).find_each do |admin|
        NotificationService.create_and_deliver!(type: 'income_proof_update_received', recipient: admin,
                                                actor: context.admin || context.application.user, notifiable: context.application,
                                                metadata: event_metadata, deliver: false)
      end
    end

    def perform_rejection(application:, proof_type:, admin:, submission_method:, rejection_details:)
      raw_reason = rejection_details.fetch(:reason, 'other')
      reason_code = rejection_details[:reason_code]
      notes = rejection_details[:notes]
      decision = ProofReview.record_decision!(
        application: application, decision_key: rejection_details.fetch(:decision_key),
        reviewed_blob_id: rejection_details.fetch(:reviewed_blob_id), proof_type: proof_type, status: :rejected,
        admin: admin, rejection_reason: raw_reason, rejection_reason_code: reason_code, notes: notes
      ) do |review|
        resolved = RejectionReason.resolve_for_persistence(
          code: reason_code, proof_type: proof_type.to_s, fallback: raw_reason, application: application
        )
        review.record!(rejection_reason: resolved[:text], rejection_reason_code: resolved[:code], submission_method: submission_method)
        application.reject_proof_without_attachment!(
          proof_type, admin: admin, reason: resolved[:text], notes: notes || 'Rejected during paper application submission'
        )
        ActiveRecord.after_all_transactions_commit { Applications::ProofDecisionFollowUp.new(review).call }
      end
      decision.review
    end

    # Resolves the file before proof state changes. Refusal raises at this boundary.
    def prepare_flow_data(params)
      application = params.fetch(:application)
      proof_type = params.fetch(:proof_type)
      blob = UploadedDocument.resolve!(
        params.fetch(:blob_or_file),
        record: application,
        name: DocumentType.fetch(proof_type).attachment_name,
        signed_ids: params.fetch(:signed_ids),
        min_bytes: params.fetch(:min_bytes),
        scan_owner: params[:scan_owner] || params[:admin] || application.user
      )

      Struct.new(:application, :proof_type, :attachment_param, :blob_size, :submission_method, keyword_init: true).new(
        application: application,
        proof_type: proof_type,
        attachment_param: blob,
        blob_size: blob.byte_size,
        submission_method: params.fetch(:submission_method)
      )
    end

    def log_attachment_events_from_flow_data(flow_data, params)
      context = AttachmentEventContext.new(
        application: flow_data.application,
        proof_type: flow_data.proof_type,
        status: params.fetch(:status),
        submission_method: flow_data.submission_method,
        admin: params.fetch(:admin),
        metadata: params.fetch(:metadata),
        blob_size: flow_data.blob_size,
        skip_audit_events: params.fetch(:skip_audit_events)
      )

      [context, log_attachment_events(context)]
    end
  end
end
