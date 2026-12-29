# frozen_string_literal: true

# Provides proof eligibility, required-attachment validation, approval checks, and review timestamps.
# Application declares attachments. DocumentValidator enforces type and size policy.
# ProofAttachmentService owns file uploads, Applications::ProofReviewer owns the review workflow, and ProofReview
# records each review.
module ProofManageable
  extend ActiveSupport::Concern

  REVIEW_PROOF_TYPES = %w[income residency id].freeze

  included do
    validates :income_proof, :residency_proof, :id_proof, document: { purpose: :proof }
    validate :require_proof_attachments, if: :proofs_due_on_submission?

    before_save :sync_proof_review_marker, if: :proof_review_input_changed?

    scope :income_proof_review_applicable, -> { where(income_proof_required: true).or(where(id: approved_deafblind.select(:id))) }
    scope :with_rejected_proof, lambda {
      where(residency_proof_status: :rejected)
        .or(where(id_proof_status: :rejected))
        .or(income_proof_review_applicable.where(income_proof_status: :rejected))
    }

    scope :with_missing_proof, lambda {
      REVIEW_PROOF_TYPES.map do |type|
        attachments = ActiveStorage::Attachment.where(record_type: base_class.name, name: "#{type}_proof").select(:record_id)
        required = type == 'income' ? income_proof_review_applicable : all
        required.where("#{type}_proof_status" => :not_reviewed).where.not(id: attachments)
      end.reduce(&:or)
    }

    scope :with_approved_proofs, lambda {
      income_satisfied = where(income_proof_status: :approved).or(where.not(id: income_proof_review_applicable.select(:id)))
      income_satisfied.where(residency_proof_status: :approved, id_proof_status: :approved)
    }

    scope :awaiting_income_proof_review, lambda {
      attachments = ActiveStorage::Attachment.where(record_type: base_class.name, name: 'income_proof')
      income_proof_review_applicable.where(income_proof_status: :not_reviewed, id: attachments.select(:record_id))
    }

    scope :awaiting_proof_review, lambda {
      pending = REVIEW_PROOF_TYPES.map do |type|
        next awaiting_income_proof_review if type == 'income'

        attachments = ActiveStorage::Attachment.where(record_type: base_class.name, name: "#{type}_proof").select(:record_id)
        where("#{type}_proof_status" => :not_reviewed, id: attachments)
      end.reduce(&:or)
      active.merge(pending).or(status_approved.awaiting_income_proof_review)
    }
  end

  # Alias of Application#required_proofs_approved?.
  def all_proofs_approved?
    required_proofs_approved?
  end

  # Alias of Application#required_proofs_approved? for the DCF escalation trigger.
  def required_proofs_for_dcf_approved?
    required_proofs_approved?
  end

  def can_submit_proof?
    !status_archived? && (!status_approved? || income_proof_update_available?)
  end

  def income_proof_review_applicable?
    income_proof_required? || approved_deafblind?
  end

  def income_proof_review_pending?
    income_proof_status_not_reviewed? && income_proof_review_applicable? && income_proof.attached?
  end

  # Reaching the warning limit still permits one final corrected submission.
  def proof_submission_attempts_remaining
    return 0 if status_archived?

    [ProofReview::MAX_REJECTIONS + 1 - total_rejections, 0].max
  end

  # The attachment for a document type: income, residency, id, or disability_certification.
  def document_attachment_for(type)
    public_send(DocumentType.fetch(type).attachment_name)
  end

  # Secure proof links serve rejected proofs or missing proofs with not_reviewed status.
  # An archived application is closed: ProofReview refuses to review it, so an upload could never be reviewed.
  # Public submissions keep using this rule after a link has been issued.
  def proof_requestable_via_secure_form?(proof_type)
    return false if status_archived?

    proof_type = proof_type.to_s
    return true if proof_type == 'income' && income_proof_update_available?
    return false if proof_type == 'income' && !income_proof_required?

    case self["#{proof_type}_proof_status"]
    when 'rejected'
      true
    when 'not_reviewed'
      !document_attachment_for(proof_type).attached?
    else
      false
    end
  end

  def proof_request_issuable?(proof_type)
    return income_proof_update_offered? if status_approved? && proof_type.to_s == 'income'

    proof_requestable_via_secure_form?(proof_type)
  end

  # The constituent portal accepts replacements for rejected proofs and offered income updates.
  def proof_resubmittable_via_portal?(proof_type)
    return income_proof_update_offered? if status_approved? && proof_type.to_s == 'income'
    return false if proof_type.to_s == 'income' && !income_proof_required?

    can_submit_proof? && public_send("#{proof_type}_proof_status_rejected?")
  end

  # Records rejection status without a file. The service owns rejection orchestration.
  def reject_proof_without_attachment!(proof_type, admin: nil, reason: 'other', notes: nil)
    status_attr = "#{proof_type}_proof_status"
    update!(status_attr => :rejected)

    Rails.logger.info "Rejected #{proof_type} proof for app #{id} by #{admin&.id || 'system'} " \
                      "(reason_present=#{reason.present?}, notes_present=#{notes.present?})"

    true
  end

  def proof_review_pending?
    return income_proof_review_pending? if status_approved?
    return false unless workflow_active?
    return true if income_proof_review_pending?

    %w[id residency].any? do |type|
      public_send("#{type}_proof_status_not_reviewed?") && document_attachment_for(type).attached?
    end
  end

  # Applications::ProofReviewer calls this after it sets the rejected status.
  def purge_rejected_proof(proof_type_key)
    attachment = document_attachment_for(proof_type_key)

    return unless attachment.attached?

    Rails.logger.info "[ProofManageable] Purging #{attachment.name} for App ##{id}."
    # purge_later detaches immediately. Keep the rejected scan out of form recovery until the job deletes it.
    DocumentScan.find_by(blob_id: attachment.blob_id)&.dismiss!
    attachment.purge_later
  end

  # ID is needed for approval. Income (when collected) and residency are due at submission.
  def proof_attachment_required_for_submission?(type)
    case type.to_sym
    when :income
      income_collection_enabled? && !income_proof_status_rejected? && !income_proof.attached?
    when :residency
      !residency_proof_status_rejected? && !residency_proof.attached?
    else
      false
    end
  end

  private

  # A rejected proof can have no attachment until the constituent resubmits.
  def require_proof_attachments
    errors.add(:income_proof, :missing_for_submission) if proof_attachment_required_for_submission?(:income)

    return unless proof_attachment_required_for_submission?(:residency)

    errors.add(:residency_proof, :missing_for_submission)
  end

  # The required proofs are due when an application leaves draft. A later save does not check them again, so the
  # services that change proof state mid-flow need no way to switch the check off. A paper submission brings its
  # proofs on paper.
  def proofs_due_on_submission?
    !new_record? && !submission_method_paper? && will_save_change_to_status?(from: 'draft')
  end

  def proof_review_input_changed?
    new_record? || will_save_change_to_status? || will_save_change_to_income_proof_required? ||
      REVIEW_PROOF_TYPES.any? do |type|
        will_save_change_to_attribute?("#{type}_proof_status") || attachment_changes["#{type}_proof"].present?
      end
  end

  def sync_proof_review_marker
    if proof_review_pending?
      pending_upload = REVIEW_PROOF_TYPES.any? do |type|
        (type != 'income' || income_proof_review_applicable?) && public_send("#{type}_proof_status_not_reviewed?") &&
          attachment_changes["#{type}_proof"].present?
      end
      self.needs_review_since = Time.current if needs_review_since.nil? || pending_upload
    else
      self.needs_review_since = nil
    end
  end
end
