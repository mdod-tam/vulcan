# frozen_string_literal: true

require 'bcrypt'

# STI base class for all user types.
class User < ApplicationRecord
  include UserAuthentication
  include UserRolesAndCapabilities
  include UserProfile
  include UserContactPredicates
  include UserGuardianship
  include UserEmailSearch
  include UserMergeIntegrity

  after_update :reconcile_pending_letters_after_identity_change

  def reconcile_pending_letters_after_identity_change
    return unless saved_changes.keys.intersect?(PrintQueueItem::RECIPIENT_IDENTITY_FIELDS)

    Letters::ReconcilePendingJob.schedule(recipient_id: id)
  end
  private :reconcile_pending_letters_after_identity_change

  attr_accessor :portal_self_registration

  def self.normalize_email(email_value)
    email_value.to_s.strip.downcase.presence
  end

  def self.system_audit_email?(email_value)
    normalize_email(email_value) == PublicAuditActor::SYSTEM_AUDIT_EMAIL
  end

  def system_audit_account?
    self.class.system_audit_email?(email)
  end

  def self.system_user
    PublicAuditActor.system_audit_actor_or_report('system operation')
  end

  def self.find_by_email(email_value)
    normalized_email = normalize_email(email_value)
    return nil if normalized_email.blank?

    # Rails encryption supports this ordinary find_by query.
    User.find_by(email: normalized_email)
  end

  def self.find_by_phone(phone_value)
    normalized_phone = PhoneNumber.normalize(phone_value)
    return nil if normalized_phone.blank?

    User.find_by(phone: normalized_phone)
  end

  def self.login_identifier_looks_like_email?(contact)
    contact.to_s.strip.include?('@')
  end

  def self.login_identifier_valid_email?(contact)
    normalized = contact.to_s.strip
    normalized.match?(URI::MailTo::EMAIL_REGEXP)
  end

  # Public login and recovery require public_login_active? and real_email?. A real phone can identify that account.
  # For paper/admin contact matching, use a contact lookup. Delivery uses find_for_account_access.
  def self.find_by_login_identifier(contact)
    normalized = contact.to_s.strip.presence
    return nil if normalized.blank?

    if login_identifier_looks_like_email?(normalized)
      return nil unless login_identifier_valid_email?(normalized)

      user = find_by_email(normalized)
      return nil if user.blank?
      return nil unless user.real_email?
      return nil unless user.public_login_active?

      return user
    end

    phone_user = find_by_phone(normalized)
    return nil if phone_user.blank?
    return nil unless phone_user.real_email?
    return nil unless phone_user.real_phone?
    return nil unless phone_user.public_login_active?

    phone_user
  end

  def self.find_for_account_access(contact)
    user = find_by_login_identifier(contact)
    return [nil, nil] unless user&.real_email?

    [user, account_access_delivery_method_for(user, contact)]
  end

  def self.account_access_delivery_method_for(user, contact)
    normalized = contact.to_s.strip.presence
    return nil if normalized.blank?

    if login_identifier_looks_like_email?(normalized)
      return :email if user.real_email?
    elsif user.sms_capable_phone?
      return :sms
    end

    nil
  end
  private_class_method :account_access_delivery_method_for

  # A well-formed address a person could read, as opposed to a blank or system-generated one.
  def self.real_email_address?(email_value)
    email_value.present? && email_value.to_s.match?(URI::MailTo::EMAIL_REGEXP) && !system_generated_email?(email_value)
  end

  def self.system_generated_email?(email)
    return false if email.blank?

    normalize_email(email).to_s.end_with?('@system.matvulcan.local')
  end

  def self.exists_with_email?(email_value, excluding_id: nil)
    normalized_email = normalize_email(email_value)
    return false if normalized_email.blank?

    query = User.where(email: normalized_email)
    query = query.where.not(id: excluding_id) if excluding_id
    query.exists?
  end

  def self.exists_with_phone?(phone_value, excluding_id: nil)
    normalized_phone = PhoneNumber.normalize(phone_value)
    return false if normalized_phone.blank?

    query = User.where(phone: normalized_phone)
    query = query.where.not(id: excluding_id) if excluding_id
    query.exists?
  end

  has_many :document_scans, dependent: :nullify
  has_many :events, dependent: :restrict_with_error
  has_many :audit_events, as: :auditable, class_name: 'Event', dependent: :restrict_with_error
  has_many :received_notifications,
           class_name: 'Notification',
           foreign_key: :recipient_id,
           dependent: :restrict_with_error,
           inverse_of: :recipient
  has_many :applications, inverse_of: :user, dependent: :restrict_with_error
  # Work assigned to this user as a practitioner, by discipline. A grant gives either discipline to its other role.
  has_many :provided_training_sessions, class_name: 'TrainingSession', foreign_key: :provider_id,
                                        inverse_of: :provider, dependent: :restrict_with_error
  has_many :assigned_training_sessions, class_name: 'TrainingSession', foreign_key: :trainer_id,
                                        inverse_of: :trainer, dependent: :restrict_with_error
  has_many :provided_evaluations, class_name: 'Evaluation', foreign_key: :provider_id,
                                  inverse_of: :provider, dependent: :restrict_with_error
  has_many :assigned_evaluations, class_name: 'Evaluation', foreign_key: :evaluator_id,
                                  inverse_of: :evaluator, dependent: :restrict_with_error
  has_many :assigned_training_constituents, through: :assigned_training_sessions, source: :constituent
  has_many :recovery_requests, dependent: :restrict_with_exception
  has_many :subject_duplicate_review_cases,
           class_name: 'DuplicateReviewCase',
           foreign_key: :subject_user_id,
           dependent: :nullify,
           inverse_of: :subject_user

  # A same-person merge points the retired duplicate at its canonical survivor.
  belongs_to :merged_into_user, class_name: 'User', optional: true, inverse_of: :merged_duplicate_users
  belongs_to :merged_by, class_name: 'User', optional: true
  has_many :merged_duplicate_users,
           class_name: 'User',
           foreign_key: :merged_into_user_id,
           dependent: :nullify,
           inverse_of: :merged_into_user
  has_many :income_verified_applications,
           class_name: 'Application',
           foreign_key: :income_verified_by_id,
           inverse_of: :income_verified_by,
           dependent: :nullify

  # Paper intake must not trust UI filters or +existing_constituent_id+ alone.
  # A merged duplicate still passes +constituent?+, but new applications belong to its survivor.
  def paper_applicant_candidate?
    return false if merged?

    constituent?
  end

  # The same rule in SQL, for searches that must choose candidates before they apply a limit.
  scope :paper_applicant_candidates, -> { where(type: 'Users::Constituent', merged_into_user_id: nil) }

  # Paper guardians supply intake context and may receive notifications. Exclude merged, suspended, and inactive constituents.
  # Duplicate-review flags do not gate intake. Legacy NULL status remains eligible.
  def paper_guardian_candidate?
    constituent? && in_standing?
  end

  # The same rule in SQL.
  scope :paper_guardian_candidates, -> { paper_applicant_candidates.in_standing }

  # Guardian contact and synthetic credentials do not disqualify dependents.
  # Public-login status does not gate this role. Application eligibility is separate.
  def paper_dependent_candidate?
    paper_applicant_candidate?
  end

  def merged?
    merged_into_user_id.present?
  end

  # Shared gate for sign-in, account access, and password-reset tokens.
  # Legacy NULL status predates the enum and remains active.
  def public_login_active?
    in_standing?
  end

  # Issuance callers requalify persisted recipients under a lock for new forms and resends.
  # This delivery gate does not grant login access or change an issued form's lifecycle.
  def secure_request_delivery_eligible?
    constituent? && in_standing?
  end

  # Not merged, suspended, or inactive. Legacy NULL status predates the enum and stays in standing.
  # A plain NOT IN would drop those NULL rows, so the SQL form keeps them explicitly.
  scope :in_standing, lambda {
    where(merged_into_user_id: nil)
      .where('users.status IS NULL OR users.status NOT IN (?)', User.statuses.values_at(:inactive, :suspended))
  }

  def deactivate!(actor:)
    change_login_status!(:inactive, actor: actor)
  end

  def reactivate!(actor:)
    change_login_status!(:active, actor: actor)
  end

  def login_status_change_refusal_reason(actor:)
    return 'An active administrator is required' unless actor&.admin? && actor.public_login_active?
    return 'You cannot change your own account status' if actor.id == id
    return 'The system audit account cannot be deactivated or reactivated' if system_audit_account?
    return 'A merged record cannot be reactivated or deactivated' if merged?

    nil
  end

  private

  def in_standing?
    !merged? && !suspended? && !inactive?
  end

  def change_login_status!(new_status, actor:)
    raise ArgumentError, 'actor is required' if actor.blank?

    User.transaction do
      locked_users = User.lock_for_merge_integrity!(self, actor)
      user = locked_users.fetch(id)
      admin = locked_users.fetch(actor.id)
      validate_login_status_change!(user, admin)

      unless user.status == new_status.to_s
        old_status = user.status
        user.update!(status: new_status)
        revoked_sessions = user.sessions.destroy_all.size
        AuditEventService.log(
          action: new_status == :inactive ? 'user_deactivated' : 'user_reactivated',
          actor: admin,
          auditable: user,
          metadata: { old_status: old_status, new_status: new_status.to_s,
                      revoked_sessions_count: revoked_sessions, operation_id: SecureRandom.uuid }
        )
      end
    end
    reload
  end

  def validate_login_status_change!(user, actor)
    reason = user.login_status_change_refusal_reason(actor: actor)
    user.errors.add(:base, reason) if reason
    raise ActiveRecord::RecordInvalid, user if user.errors.any?
  end

  def active_application
    applications.where.not(status: 'draft').order(created_at: :desc).first
  end
end
