# frozen_string_literal: true

class ApplicationNote < ApplicationRecord
  belongs_to :application
  belongs_to :admin, -> { where(type: 'Users::Administrator') }, class_name: 'User'
  belongs_to :assigned_to, class_name: 'User', optional: true

  validates :content, presence: true
  validate :assignee_can_take_follow_up, if: :will_save_change_to_assigned_to_id?

  scope :recent_first, -> { order(created_at: :desc) }
  scope :public_notes, -> { where(internal_only: false) }
  scope :internal_notes, -> { where(internal_only: true) }
  scope :assigned, -> { where.not(assigned_to_id: nil) }
  scope :unassigned, -> { where(assigned_to_id: nil) }
  scope :assigned_to, ->(user) { where(assigned_to_id: user.id) }
  scope :incomplete, -> { where(completed_at: nil) }
  scope :completed, -> { where.not(completed_at: nil) }

  def self.assignable_admins
    User.admins.in_standing.order(:last_name, :first_name, :id)
  end

  def assign_to!(user)
    with_lock do
      if assigned_to_id != user.id
        update!(assigned_to: user)

        AuditEventService.log(
          action: 'note_assigned',
          actor: Current.user,
          auditable: application,
          metadata: {
            note_id: id,
            assigned_to_id: user.id,
            assigned_to_name: user.full_name
          }
        )
      end
    end
    true
  rescue StandardError => e
    Rails.logger.error "Failed to assign note: #{e.class.name}"
    false
  end

  def unassign!
    with_lock do
      update!(assigned_to_id: nil)

      AuditEventService.log(
        action: 'note_unassigned',
        actor: Current.user,
        auditable: application,
        metadata: {
          note_id: id
        }
      )
    end
    true
  rescue StandardError => e
    Rails.logger.error "Failed to unassign note: #{e.class.name}"
    false
  end

  def mark_as_done!
    with_lock do
      update!(completed_at: Time.current)

      if Current.user.present?
        AuditEventService.log(
          action: 'note_completed',
          actor: Current.user,
          auditable: application,
          metadata: {
            note_id: id,
            completed_by_id: Current.user.id,
            completed_by_name: Current.user.full_name
          }
        )
      end
    end
    true
  rescue StandardError => e
    Rails.logger.error "Failed to mark note as done: #{e.class.name}"
    false
  end

  def mark_as_incomplete!
    with_lock do
      update!(completed_at: nil)

      if Current.user.present?
        AuditEventService.log(
          action: 'note_reopened',
          actor: Current.user,
          auditable: application,
          metadata: {
            note_id: id
          }
        )
      end
    end
    true
  rescue StandardError => e
    Rails.logger.error "Failed to reopen note: #{e.class.name}"
    false
  end

  private

  def assignee_can_take_follow_up
    return if assigned_to_id.nil? || self.class.assignable_admins.exists?(assigned_to_id)

    errors.add(:assigned_to, 'must be an active administrator')
  end
end
