# frozen_string_literal: true

class GuardianRelationship < ApplicationRecord
  belongs_to :guardian_user, class_name: 'User', foreign_key: 'guardian_id', inverse_of: :guardian_relationships_as_guardian
  belongs_to :dependent_user, class_name: 'User', foreign_key: 'dependent_id', inverse_of: :guardian_relationships_as_dependent

  validates :guardian_id, presence: true
  validates :dependent_id, presence: true
  validates :relationship_type, presence: true

  validates :dependent_id, uniqueness: { scope: :guardian_id, message: 'relationship already exists for this guardian and dependent' }

  # Prevent circular relationships - a user cannot be their own guardian/dependent
  validate :guardian_and_dependent_must_be_different

  # Lock in the same order as secure-request issuance. Removal and revocation must commit together.
  def remove_by!(actor)
    self.class.transaction(requires_new: true) do
      users = User.lock_for_merge_integrity!(guardian_id, dependent_id, actor.id)
      actor = users.fetch(actor.id)
      next false unless actor.public_login_active? && (actor.admin? || (actor.constituent? && actor.id == guardian_id))

      applications = Application.where(user_id: dependent_id).order(:id).lock.to_a
      next false unless self.class.where(id: id, guardian_id: guardian_id, dependent_id: dependent_id).lock.first

      destroy!
      applications.each { |application| revoke_access!(application, actor) }
      clear_shared_contact!(users.fetch(dependent_id), users.fetch(guardian_id))
      log_change!('guardian_relationship_removed', actor)
      true
    end
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotDestroyed => e
    Rails.logger.error("Guardian relationship removal rolled back relationship_id=#{id} error=#{e.class.name}")
    false
  end

  def log_change!(action, actor)
    AuditEventService.log(action: action, actor: actor, auditable: dependent_user,
                          metadata: { guardian_id: guardian_id, dependent_id: dependent_id, relationship_id: id, operation_id: SecureRandom.uuid })
  end

  private

  def revoke_access!(application, actor)
    if application.managing_guardian_id == guardian_id
      application.managing_guardian = nil
      application.save!(context: :guardian_revocation)
      AuditEventService.log(action: 'managing_guardian_removed', actor: actor, auditable: application,
                            metadata: { guardian_id: guardian_id, relationship_id: id, operation_id: SecureRandom.uuid })
    end
    requests = application.secure_request_forms.where(status: %i[sent preparing_email], submitted_at: nil, revoked_at: nil)
    requests = requests.where(recipient_id: guardian_id).or(requests.where(delivery_owner_id: guardian_id))
    closed = requests.order(:id).lock.select { |form| form.revoke!(actor: actor, reason: :guardian_removed) }
    Letters::Delivery.cancel_closed_requests!(closed.select(&:recipient_channel_letter?).map(&:id), actor: actor)
  end

  def clear_shared_contact!(dependent, guardian)
    changes = {}
    if guardian.real_email? && User.normalize_email(dependent.dependent_email) == guardian.email
      changes[:dependent_email] = dependent.real_email? ? dependent.email : nil
    end
    if guardian.real_phone? && PhoneNumber.normalize(dependent.dependent_phone) == guardian.phone
      changes[:dependent_phone] = dependent.real_phone? ? dependent.phone : nil
    end
    return if changes.empty?

    if changes.key?(:dependent_email) && !dependent.real_email?
      changes[:communication_preference] = dependent.complete_mailing_address? ? :letter : nil
    end
    dependent.update!(changes)
  end

  def guardian_and_dependent_must_be_different
    return if guardian_id.blank? || dependent_id.blank?

    return unless guardian_id == dependent_id

    errors.add(:base, 'A user cannot be their own guardian or dependent')
  end
end
