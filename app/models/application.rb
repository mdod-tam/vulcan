# frozen_string_literal: true

# Owns application lifecycle rules for proofs, certification, training, evaluations, and fulfillment.
class Application < ApplicationRecord
  has_many :email_delivery_attempts, dependent: :nullify

  # Signing URLs require encryption at rest because they can expose document or audit data.
  encrypts :document_signing_audit_url
  encrypts :document_signing_document_url

  include ApplicationStatusManagement
  include ApplicationSubmissionEligibility
  include ProofManageable
  include Icanconnect::IncomeReview
  include ProofConsistencyValidation
  include ApplicationProviderInfoRequests
  include CertificationManagement
  include TrainingManagement
  include EvaluationManagement
  include Applications::EquipmentProfile
  include Applications::EquipmentFulfillment
  include ContactChangeAudit

  # The nested provider form uses this virtual attribute.
  attr_accessor :certifying_professional_attributes

  enum :status, {
    draft: 0,               # Incomplete application
    in_progress: 1,         # Submitted for processing
    approved: 2,
    rejected: 3,
    awaiting_proof: 4,
    reminder_sent: 5,
    awaiting_dcf: 6,        # Disability certification form (DCF) pending
    archived: 7
  }, prefix: true, validate: true

  enum :fulfillment_type, { equipment: 0, voucher: 1 }, prefix: true

  enum :income_proof_status, {
    not_reviewed: 0,
    approved: 1,
    rejected: 2
  }, prefix: true

  enum :residency_proof_status, {
    not_reviewed: 0,
    approved: 1,
    rejected: 2
  }, prefix: true

  enum :id_proof_status, {
    not_reviewed: 0,
    approved: 1,
    rejected: 2
  }, prefix: true

  enum :disability_certification_status, {
    not_requested: 0,
    requested: 1,
    received: 2,
    approved: 3,
    rejected: 4
  }, prefix: :disability_certification_status

  enum :document_signing_status, {
    not_sent: 0,
    sent: 1,
    opened: 2,
    signed: 3,
    declined: 4
  }, prefix: :document_signing_status

  belongs_to :user, -> { where(type: 'Users::Constituent') },
             class_name: 'User',
             foreign_key: :user_id,
             inverse_of: :applications
  belongs_to :income_verified_by,
             class_name: 'User',
             optional: true,
             inverse_of: :income_verified_applications
  belongs_to :managing_guardian,
             class_name: 'User',
             optional: true,
             inverse_of: :managed_applications
  belongs_to :disability_certification_verified_by,
             class_name: 'User',
             optional: true

  has_many :training_sessions, class_name: 'TrainingSession', dependent: :restrict_with_error
  has_many :trainers, through: :training_sessions
  has_many :evaluations, dependent: :restrict_with_error
  has_many :notifications, as: :notifiable, dependent: :restrict_with_error
  has_many :proof_reviews, dependent: :restrict_with_error
  has_many :status_changes, class_name: 'ApplicationStatusChange', dependent: :restrict_with_error
  has_many :events, as: :auditable, dependent: :restrict_with_error
  has_many :vouchers, dependent: :restrict_with_error
  has_many :equipment_needs, dependent: :restrict_with_error
  has_many :equipment_items, dependent: :restrict_with_error
  has_many :application_notes, dependent: :restrict_with_error
  has_many :application_service_expenses, dependent: :restrict_with_error
  has_many :certification_upload_forms, -> { certification_upload }, class_name: 'SecureRequestForm', inverse_of: :application, dependent: :restrict_with_error
  has_many :voucher_transactions, through: :vouchers, source: :transactions
  # Counts a purchase as Applications::ProductHistory does: a completed redemption, not a refund or adjustment.
  has_many :purchased_products, -> { merge(VoucherTransaction.fulfillable).distinct },
           through: :voucher_transactions, source: :products
  has_one_attached :income_proof
  has_one_attached :residency_proof
  has_one_attached :id_proof
  has_one_attached :disability_certification
  # Retain late DocuSeal or secure-upload submissions when certification is received or approved,
  # or when the request predates rejection.
  has_many_attached :additional_disability_certifications
  # Releasing a former guardian cannot require staff to repair an unrelated intake record.
  with_options except_on: :guardian_revocation do
    validates :disability_certification, :additional_disability_certifications, document: { purpose: :certification }

    validates :application_date, presence: true
    validates :maryland_resident, inclusion: { in: [true], message: 'You must be a Maryland resident to apply' }, unless: :status_draft?
    validates :terms_accepted, acceptance: { accept: true }, if: :submitted?
    validates :information_verified, acceptance: { accept: true }, if: :submitted?
    validates :disability_information_release_authorized, acceptance: { accept: true }, if: -> { submitted? && !skip_certifying_professional_validation? }
    validates :certifying_professional_name, presence: true, unless: :skip_certifying_professional_validation?
    validates :certifying_professional_phone, presence: true, unless: :skip_certifying_professional_validation?
    validates :certifying_professional_email, presence: true, unless: :skip_certifying_professional_validation?
    validates :self_certify_disability, inclusion: { in: [true, false] }, unless: :status_draft?
    validates :alternate_contact_phone,
              format: { with: /\A\+?[\d\-()\s]+\z/, allow_blank: true }
    validates :alternate_contact_email,
              format: { with: URI::MailTo::EMAIL_REGEXP, allow_blank: true }
    validate :constituent_must_have_disability, if: :validate_disability?
  end
  validates :status, presence: true
  validate :waiting_period_completed, on: :create
  validate :only_release_removed_guardian, on: :guardian_revocation
  validate :managing_guardian_cannot_be_applicant
  validate :managing_guardian_matches_applicant

  delegate :present?, to: :active_training_session, prefix: true

  before_validation :scrub_income_fields, if: :should_scrub_income?, except_on: :guardian_revocation
  before_validation :ensure_managing_guardian_set, if: -> { new_record? || will_save_change_to_user_id? }
  before_save :stamp_workflow_defaults!, if: :new_record?, prepend: true
  after_update :reconcile_pending_letters_after_owner_change

  scope :draft, -> { where(status: :draft) }
  scope :draft_for_constituent, lambda { |user_id|
    draft.where(user_id: user_id)
  }

  scope :active_for_constituent, lambda { |user_id|
    where(user_id: user_id)
      .where.not(status: %i[draft archived rejected])
  }

  # Archived and rejected records do not block submission through this scope.
  scope :blocking_new_submission, -> { where.not(status: %i[archived rejected]) }

  scope :managed_by, lambda { |guardian_user|
    where(managing_guardian_id: guardian_user.id, user_id: GuardianRelationship.where(guardian_id: guardian_user.id).select(:dependent_id))
  }

  scope :for_dependents_of, lambda { |guardian_user|
    if guardian_user
      joins('INNER JOIN guardian_relationships ON applications.user_id = guardian_relationships.dependent_id')
        .where(guardian_relationships: { guardian_id: guardian_user.id })
    else
      none
    end
  }

  # Includes dependent applications managed by other guardians. Use for viewing, not edit authorization.
  scope :related_to_guardian, lambda { |guardian_user|
    managed_by(guardian_user)
      .or(for_dependents_of(guardian_user))
  }

  # Applications an unmanaged applicant or a managing guardian controls, for viewing and editing alike.
  # Callers must also require draft status before allowing an edit.
  scope :accessible_by, lambda { |user|
    where(user_id: user.id, managing_guardian_id: nil).or(managed_by(user))
  }

  # Completion requires a submitted application, approved income/residency proofs, and at least one voucher, all redeemed.
  scope :complete, lambda {
    where.not(status: :draft)
         .where(residency_proof_status: :approved)
         .where(income_proof_status: :approved)
         .joins(:vouchers)
         .where(
           'NOT EXISTS (SELECT 1 FROM vouchers v WHERE v.application_id = applications.id AND v.status != ?)',
           Voucher.statuses[:redeemed]
         )
         .distinct # Multiple vouchers must not duplicate an application.
  }

  scope :with_proofs_needing_review, lambda {
    where(
      'residency_proof_status = :nr OR id_proof_status = :nr OR (income_proof_required = TRUE AND income_proof_status = :nr)',
      nr: residency_proof_statuses[:not_reviewed]
    )
  }

  scope :staff_review_queue, -> { active.or(awaiting_proof_review) }

  scope :awaiting_proofs, -> { where(status: %i[awaiting_proof reminder_sent]) }

  scope :with_pending_training_request, lambda {
    where(status: :approved)
      .where.not(training_requested_at: nil)
      .where.not(id: TrainingSession.assigned_or_scheduled.select(:application_id))
      .where(<<~SQL.squish)
        NOT EXISTS (
          SELECT 1
          FROM training_sessions
          WHERE training_sessions.application_id = applications.id
            AND training_sessions.created_at >= applications.training_requested_at
        )
      SQL
  }

  scope :awaiting_trainer_assignment, -> { with_pending_training_request.where(assigned_trainer_id: nil) }

  scope :approved_awaiting_training, lambda {
    status_approved.where(id: TrainingSession.assigned_or_scheduled.select(:application_id))
                   .or(with_pending_training_request)
  }

  # An explicit request timestamp drives this queue. Fulfillment type alone does not create a request.
  # An evaluation created at or after the request closes it, regardless of evaluation status, and so does any
  # open evaluation, however old.
  scope :with_pending_evaluation_request, lambda {
    where(status: :approved)
      .where.not(evaluation_requested_at: nil)
      .where.not(id: Evaluation.open_assigned.select(:application_id))
      .where(<<~SQL.squish)
        NOT EXISTS (
          SELECT 1
          FROM evaluations
          WHERE evaluations.application_id = applications.id
            AND evaluations.created_at >= applications.evaluation_requested_at
        )
      SQL
  }

  # Open work whose assignee no longer holds the capability. Membership follows the data; no flag is stored.
  # Training also counts a covering trainer who can no longer work, even with nothing open, because the coverage needs a new holder.
  scope :needing_trainer_reassignment, lambda {
    assignable = User.assignable_for(:can_train).select(:id)
    where(id: TrainingSession.open_assigned.where.not(trainer_id: assignable).select(:application_id))
      .or(where.not(assigned_trainer_id: nil).where.not(assigned_trainer_id: assignable))
  }
  scope :needing_evaluator_reassignment, lambda {
    where(id: Evaluation.open_assigned.where.not(evaluator_id: User.assignable_for(:can_evaluate).select(:id)).select(:application_id))
  }

  scope :with_pending_training, lambda {
    joins(:training_sessions).merge(TrainingSession.where(status: %i[requested scheduled confirmed])).distinct
  }

  scope :with_active_training_for_trainer, lambda { |trainer_id|
    joins(:training_sessions).where(
      training_sessions: {
        trainer_id: trainer_id,
        status: %i[scheduled confirmed]
      }
    ).distinct
  }

  # Preload income, residency, and disability certification attachments with their blobs.
  # Active Storage uses separate preload queries. Use with a relation or a single-record finder:
  #   Application.with_proof_blobs.includes(:user).page(params[:page])
  scope :with_proof_blobs, lambda {
    with_attached_income_proof
      .with_attached_residency_proof
      .with_attached_disability_certification
  }

  scope :digitally_signed_needs_review, lambda {
    where(document_signing_status: :signed)
      .where.not(status: %i[rejected archived])
      .where.not(disability_certification_status: %i[approved rejected])
  }

  scope :certifications_needing_review, lambda {
    review = staff_review_queue
    review.where(disability_certification_status: :received).or(review.digitally_signed_needs_review).distinct
  }

  scope :certifications_needing_request, lambda {
    status_awaiting_dcf.where(disability_certification_status: :not_requested)
                       .where.not(document_signing_status: :signed)
  }

  scope :certifications_awaiting_provider, lambda {
    staff_review_queue.where(disability_certification_status: :requested)
                      .where.not(document_signing_status: :signed)
  }

  def self.pain_point_analysis
    draft
      .where.not(last_visited_step: [nil, ''])
      .group(:last_visited_step)
      .order(count_all: :desc)
      .count
  end

  class BatchStatusUpdateRefused < StandardError; end

  def self.batch_update_status(ids, new_status, actor:)
    return { success: false, success_count: 0, errors: ['No applications selected'] } if ids.blank?

    status_change_ids = []
    writes_finished = false
    applications = []
    transaction(requires_new: true) do
      applications = where(id: ids).order(:id).lock.to_a
      missing_ids = ids.map(&:to_s).uniq - applications.map { |application| application.id.to_s }
      raise BatchStatusUpdateRefused, "Applications not found: #{missing_ids.join(', ')}" if missing_ids.any?

      applications.each do |application|
        previous_status = application.status
        case new_status.to_sym
        when :approved then application.approve!(user: actor)
        when :rejected then application.reject!(user: actor)
        else application.transition_status!(new_status, actor: actor, metadata: { trigger: 'batch_update' })
        end
        status_change_ids << application.status_changes.order(:id).last.id if previous_status != application.status
      end
      writes_finished = true
    end
    { success: true, success_count: applications.size, errors: [] }
  rescue StandardError => e
    Rails.logger.error("Application batch status update failed (error_class=#{e.class.name})")
    state = writes_finished ? batch_status_commit_state(status_change_ids) : :rolled_back
    if state == :committed
      { success: true, success_count: applications.size, errors: [], commit_state: state,
        warning: 'Applications were updated, but follow-up work failed. Check their history before retrying.' }
    else
      { success: false, success_count: 0, errors: [batch_status_error_message(e, state)], commit_state: state }
    end
  end

  def self.batch_status_error_message(error, state)
    return 'The outcome could not be confirmed. Check application history before retrying.' if state == :unknown
    return error.message if error.is_a?(BatchStatusUpdateRefused)
    return error.record.errors.full_messages.to_sentence if error.is_a?(ActiveRecord::RecordInvalid) && error.record.is_a?(Application)

    'Applications could not be updated.'
  end
  private_class_method :batch_status_error_message

  # History IDs are receipts for this batch, rather than an inference from possibly stale statuses.
  def self.batch_status_commit_state(status_change_ids)
    return :unknown if status_change_ids.empty?

    count = ApplicationStatusChange.where(id: status_change_ids).count
    return :committed if count == status_change_ids.size
    return :rolled_back if count.zero?

    :unknown
  rescue StandardError
    :unknown
  end
  private_class_method :batch_status_commit_state

  def skip_certifying_professional_validation?
    status_draft? ||
      status_awaiting_proof? ||
      ((status_awaiting_dcf? || disability_certification_status_approved?) && missing_required_provider_info?)
  end

  def missing_required_provider_info?
    %i[certifying_professional_name certifying_professional_phone certifying_professional_email].any? do |attribute|
      public_send(attribute).blank?
    end
  end

  def certifying_professional_info_present?
    %i[certifying_professional_name certifying_professional_phone certifying_professional_fax certifying_professional_email].any? do |attribute|
      public_send(attribute).present?
    end
  end

  def ready_for_docuseal?
    certifying_professional_name.present? && certifying_professional_email.present?
  end

  def approve!(user:)
    Applications::Approver.new(self, by: user).call
  end

  def reject!(user:)
    Applications::Rejecter.new(self, by: user).call
  end

  def submit!(actor:)
    transition_status!(
      :in_progress,
      actor: actor,
      metadata: { trigger: 'submission' }
    )
  end

  # Change status and its history in one transaction with audit logging.
  # An audit exception propagates and rolls back the status change.
  def transition_status!(new_status, actor:, notes: nil, metadata: {})
    raise ArgumentError, 'actor is required' if actor.blank?

    with_lock do
      old_status = status
      target_status = new_status.to_s

      unless old_status == target_status
        validate_status_transition!(target_status)
        changes = { status: target_status }
        changes[:needs_evaluator_since] = Time.current if target_status == 'approved' && needs_evaluator_since.nil?
        update!(changes)

        status_change = status_changes.create!(
          from_status: old_status,
          to_status: status,
          user: actor,
          notes: notes,
          metadata: metadata.reverse_merge(
            application_id: id,
            old_status: old_status,
            new_status: status,
            submission_method: submission_method,
            notes: notes
          )
        )

        AuditEventService.log(
          action: 'application_status_changed',
          actor: actor,
          auditable: self,
          metadata: metadata.reverse_merge(
            operation_id: "application_status_change:#{status_change.id}",
            application_id: id,
            old_status: old_status,
            new_status: status,
            submission_method: submission_method,
            notes: notes
          )
        )

      end
    end
    true
  end

  def constituent_full_name
    if user && (user.first_name || user.last_name)
      "#{user.first_name} #{user.last_name}".strip
    else
      'Unknown Constituent'
    end
  end

  # A submission event newer than the latest review requires another review.
  # @param proof_type [String] The proof type ("income", "residency", or "id")
  # @return [Boolean] True for a submission with no review or one newer than the latest review
  def needs_proof_type_review?(proof_type)
    latest_review, latest_audit = latest_review_and_audit(proof_type)

    return true if latest_review.nil? && latest_audit.present?

    latest_audit.present? && latest_review.present? && latest_audit.created_at > latest_review.reviewed_at
  end

  def proof_review_state(proof_type)
    proof_type = proof_type.to_s
    return :not_applicable unless ProofReview.reviewable_proof_type?(proof_type)
    return :not_applicable if proof_type == 'income' && !income_proof_review_applicable?

    return :missing_attachment unless document_attachment_for(proof_type).attached?

    case self["#{proof_type}_proof_status"]
    when 'approved'
      needs_proof_type_review?(proof_type) ? :resubmitted : :approved_current
    when 'rejected'
      :rejected
    else
      :pending
    end
  end

  def proof_type_reviewable?(proof_type)
    proof_review_state(proof_type).in?(%i[pending rejected resubmitted])
  end

  def proofs_reviewable?
    %w[income id residency].any? { |proof_type| proof_type_reviewable?(proof_type) }
  end

  # @param proof_type [String] The proof type ("income", "residency", or "id")
  # @return [Array] The latest review and submission audit event, in that order
  def latest_review_and_audit(proof_type)
    latest_review = proof_reviews.where(proof_type: proof_type).recent.first
    latest_audit = latest_proof_submission_event(proof_type)

    [latest_review, latest_audit]
  end

  def latest_proof_submission_event(proof_type)
    proof_type = proof_type.to_s
    events
      .where(
        "(action = :generic_action AND metadata->>'proof_type' = :proof_type) OR action = :attached_action",
        generic_action: 'proof_submitted',
        proof_type: proof_type,
        attached_action: "#{proof_type}_proof_attached"
      )
      .order(created_at: :desc)
      .first
  end

  def certifying_professional_name
    self[:certifying_professional_name]
  end

  def for_dependent?
    managing_guardian_id.present?
  end

  def income_collection_enabled?
    if persisted?
      income_proof_required?
    else
      FeatureFlag.income_proof_required?
    end
  end

  def voucher_fulfillment?
    fulfillment_type_voucher?
  end

  def equipment_fulfillment?
    fulfillment_type_equipment?
  end

  # The purchased products, each carrying last_purchased_at: the date of its latest completed purchase.
  def purchased_products_with_dates
    purchased_products.distinct(false).group('products.id')
                      .select('products.*', 'MAX(voucher_transactions.processed_at) AS last_purchased_at')
  end

  def required_proofs_approved?
    residency_proof_status_approved? && id_proof_status_approved? &&
      (!income_proof_required? || income_proof_status_approved?)
  end

  def icanconnect_eligible?(on: Date.current)
    income_approved = if on.to_date < Date.current
                        income_review_as_of(on)&.status_approved?
                      else
                        income_proof_status_approved? && income_proof.attached?
                      end
    approved_deafblind? && income_approved
  end

  # Eligible for a voucher: voucher fulfillment, every requirement approved, and none issued yet.
  def can_create_voucher?
    voucher_fulfillment? &&
      status_approved? &&
      required_proofs_approved? &&
      disability_certification_status_approved? &&
      !vouchers.exists?
  end

  def active_training_session
    training_sessions.assigned_or_scheduled.order(created_at: :desc, id: :desc).first
  end

  def training_request_pending?
    training_requested_at.present? &&
      !active_training_session_present? &&
      training_sessions.where(created_at: training_requested_at..).none?
  end

  # Any evaluation created at or after the request closes it, regardless of evaluation status.
  def evaluation_request_pending?
    evaluation_requested_at.present? &&
      evaluations.where(created_at: evaluation_requested_at..).none? &&
      evaluations.open_assigned.none?
  end

  def request_evaluation!(actor:)
    with_lock(requires_new: true) do
      raise ArgumentError, 'Evaluation can only be requested on approved applications' unless status_approved?
      raise ArgumentError, 'An evaluation request is already pending' if evaluation_request_pending?

      update!(evaluation_requested_at: Time.current)
      AuditEventService.log(
        action: 'evaluation_requested', actor: actor, auditable: self,
        metadata: { application_id: id }
      )
    end
  end

  def service_window_active?(waiting_period_years: nil)
    return false unless status_approved?
    return false if application_date.blank?

    end_date = service_window_end_date(waiting_period_years:)
    end_date.present? && end_date > Date.current
  end

  # The current waiting_period_years policy sets the service window end. It returns nil when application_date is absent.
  # Eligibility and constituent copy share this calculation.
  def service_window_end_date(waiting_period_years: nil)
    return nil if application_date.blank?

    application_date.to_date + (waiting_period_years || Policy.waiting_period_years).years
  end

  def guardian_relationship_type
    return nil unless for_dependent?

    user.guardian_relationships_as_dependent.find { |relationship| relationship.guardian_id == managing_guardian_id }&.relationship_type
  end

  # The unmanaged applicant or the managing guardian, for viewing and editing alike.
  # Callers must also require draft status before allowing an edit.
  def accessible_by?(user)
    return false unless user&.id

    return user_id == user.id if managing_guardian_id.nil?

    managing_guardian_id == user.id && GuardianRelationship.exists?(guardian_id: user.id, dependent_id: user_id)
  end

  private

  def validate_status_transition!(target_status)
    errors.clear
    if status_archived? || (status_rejected? && target_status != 'archived')
      errors.add(:status, "cannot transition from #{status}")
    elsif target_status == 'approved' && !all_requirements_met?
      errors.add(:status, 'cannot be approved until all required proofs and disability certification are approved')
    end

    raise ActiveRecord::RecordInvalid, self if errors.any?
  end

  def reconcile_pending_letters_after_owner_change
    return unless saved_changes.keys.intersect?(PrintQueueItem::APPLICATION_IDENTITY_FIELDS)

    Letters::ReconcilePendingJob.schedule(application_id: id)
  end

  def stamp_workflow_defaults!
    income_required = FeatureFlag.income_proof_required?
    self.fulfillment_type = income_required ? :equipment : :voucher
    self.income_proof_required = income_required
  end

  def scrub_income_fields
    self.annual_income = nil
    self.household_size = nil
  end

  def should_scrub_income?
    !income_collection_enabled? && (new_record? || status_draft?)
  end

  def waiting_period_completed
    return unless user

    waiting_period = Policy.waiting_period_years
    result = Applications::AdmissionEligibility.call(user, excluding: self, waiting_period_years: waiting_period)
    return unless result.waiting_period_active?

    errors.add(:base, "You must wait #{waiting_period} years before submitting a new application.")
  end

  def needs_proof_review?
    saved_change_to_needs_review_since? && needs_review_since.present?
  end

  def pending_proof_types
    types = []
    types << 'income' if income_proof_required? && income_proof_status_not_reviewed?
    types << 'id' if id_proof_status_not_reviewed?
    types << 'residency' if residency_proof_status_not_reviewed?
    types
  end

  def constituent_must_have_disability
    return if user&.disability_selected?

    errors.add(:base, 'At least one disability must be selected before submitting an application.')
  end

  def validate_disability?
    return false if status_draft?
    return true if saved_change_to_status? && status_before_last_save == 'draft'
    return true if submitted?

    false
  end

  def only_release_removed_guardian
    previous = managing_guardian_id_in_database
    return if persisted? && previous && managing_guardian_id.nil? && changed_attribute_names_to_save == ['managing_guardian_id'] &&
              !GuardianRelationship.exists?(guardian_id: previous, dependent_id: user_id)

    errors.add(:base, 'Only a removed guardian can be released')
  end

  def managing_guardian_cannot_be_applicant
    return if managing_guardian_id.blank? || user_id.blank?

    return unless managing_guardian_id == user_id

    errors.add(:base, 'An application cannot be managed by the applicant themselves')
  end

  # Only an unambiguous relationship can supply an omitted manager.
  def ensure_managing_guardian_set
    return if managing_guardian_id.present? || user_id.blank?

    guardian_ids = GuardianRelationship.where(dependent_id: user_id).where.not(guardian_id: user_id).limit(2).pluck(:guardian_id)
    self.managing_guardian_id = guardian_ids.sole if guardian_ids.one?
  end

  def managing_guardian_matches_applicant
    return if user_id.blank?

    relationships = GuardianRelationship.where(dependent_id: user_id)
    if managing_guardian_id.present?
      errors.add(:managing_guardian, :invalid) unless relationships.exists?(guardian_id: managing_guardian_id)
    elsif (new_record? || will_save_change_to_user_id?) && relationships.limit(2).many?
      errors.add(:managing_guardian, :selection_required)
    end
  end
end
