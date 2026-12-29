# frozen_string_literal: true

class TrainingSession < ApplicationRecord
  has_many :email_delivery_attempts, as: :origin, dependent: :nullify
  include StatusManagement
  include Icanconnect::ServiceCost

  # `rescheduled` is a legacy display status. Current reschedules keep sessions scheduled.
  OPEN_STATUSES = %i[requested scheduled confirmed].freeze
  HISTORICAL_STATUSES = %i[completed cancelled no_show].freeze

  belongs_to :application
  belongs_to :trainer, class_name: 'User'
  belongs_to :provider, class_name: 'User', optional: true
  belongs_to :training_trip, optional: true
  has_one :constituent, through: :application, source: :user
  belongs_to :product_trained_on, class_name: 'Product', optional: true
  has_many :training_session_equipment_items, inverse_of: :training_session, dependent: :restrict_with_error
  # The unscoped association restricts deletion for links of either purpose.
  has_many :used_equipment_links, -> { used_for_training }, class_name: 'TrainingSessionEquipmentItem', # rubocop:disable Rails/HasManyOrHasOneDependent
                                                            inverse_of: :training_session
  has_many :equipment_items, through: :used_equipment_links, before_remove: :retain_claimed_equipment_link

  enum :cancellation_initiator, {
    constituent: 0,
    trainer: 1,
    admin: 2,
    program: 3
  }, prefix: true

  # The canonical open-session set includes requested rows. StatusManagement.active excludes them.
  scope :assigned_or_scheduled, -> { where(status: OPEN_STATUSES) }

  # Open assigned work for access changes and recovery queues: everything neither completed nor cancelled, so
  # requested and legacy rescheduled rows count. A no-show is still owed a follow-up only until a later session
  # exists for the application.
  scope :open_assigned, lambda {
    where.not(status: %i[completed cancelled]).where(<<~SQL.squish, no_show: statuses.fetch('no_show'))
      training_sessions.status <> :no_show OR NOT EXISTS (
        SELECT 1 FROM training_sessions later
        WHERE later.application_id = training_sessions.application_id
          AND (later.created_at, later.id) > (training_sessions.created_at, training_sessions.id)
      )
    SQL
  }

  scope :latest_per_application, lambda {
    select('DISTINCT ON (training_sessions.application_id) training_sessions.*')
      .order('training_sessions.application_id, training_sessions.created_at DESC, training_sessions.id DESC')
  }

  def self.latest_per_application_records
    unscoped.from("(#{unscoped.latest_per_application.to_sql}) AS training_sessions")
  end

  def self.latest_followup_per_application(statuses = %i[no_show cancelled])
    latest_per_application_records.where(status: statuses)
  end

  def self.ordered_followup_per_application(statuses = %i[no_show cancelled])
    latest_followup_per_application(statuses)
      .includes(application: :user)
      .order(updated_at: :desc)
  end

  validates :scheduled_for, presence: true, if: -> { status_scheduled? || status_confirmed? || will_be_scheduled? }
  validates :reschedule_reason, presence: true, if: :rescheduling?
  validate :trainer_must_be_trainer_type, if: -> { new_record? || will_save_change_to_trainer_id? }
  validate :scheduled_time_must_be_future
  validate :linked_equipment_includes_training_product
  validate :confirmed_training_product
  validate :recorded_outcome_cannot_change
  validates :funding_source, presence: true
  validate :training_session_capacity_available, if: :reserving_funded_slot?

  validates :cancellation_reason, presence: true, if: :status_cancelled?
  validates :no_show_notes, presence: true, if: :status_no_show?
  validates :provider, :constituent_summary, :summary_locale, :completed_at, :report_submitted_at, :product_trained_on, presence: true, if: :status_completed?
  validates :summary_locale, inclusion: { in: ->(_session) { I18n.available_locales.map(&:to_s) } }, if: :status_completed?
  validate :actual_completion_within_request_lifetime, if: :status_completed?
  validate :visit_start_precedes_end, if: :actual_started_at?
  validate :fixed_visit_fee_uses_cents
  validates :planned_minutes, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 1440 }, allow_nil: true
  validates :fixed_visit_fee, numericality: { greater_than: 0, less_than: 10_000_000_000 }, allow_nil: true
  validates :hourly_rate, :billable_hours, :mileage, :mileage_rate, absence: true, if: :fixed_visit_fee?
  validates :mileage, :mileage_rate, absence: true, if: :training_trip_id?
  validates :funding_source, inclusion: { in: ['icanconnect'] }, if: :training_trip_id?
  validate :one_open_appointment, if: :entering_open_status?
  validates :duration_hours, presence: true, numericality: { greater_than: 0 }, if: :status_completed?

  before_save :set_cancelled_at, if: :status_changed_to_cancelled?
  before_save :ensure_status_schedule_consistency

  def status_changed_to_cancelled?
    status_cancelled? && status_changed?
  end

  def set_cancelled_at
    self.cancelled_at = Time.current if status_cancelled? && cancelled_at.nil?
  end

  def rescheduling?
    persisted? && %w[scheduled confirmed].include?(status_was) &&
      (status_scheduled? || status_confirmed?) && scheduled_for_changed?
  end

  def will_be_scheduled?
    return false unless status_changed?

    status_was != 'scheduled' && status == 'scheduled'
  end

  def actual_service_cost
    fixed_visit_fee || super
  end

  def service_trainer
    status_completed? ? provider : trainer
  end

  def previous_completed_sessions
    return self.class.none unless application && created_at

    application.training_sessions
               .completed_sessions
               .where.not(id: id)
               .where('training_sessions.created_at < :time OR (training_sessions.created_at = :time AND training_sessions.id < :id)', time: created_at, id: id)
               .includes(:provider, :product_trained_on)
               .order(completed_at: :desc, created_at: :desc, id: :desc)
  end

  def follow_up_reason
    cancellation_reason.presence || no_show_notes.presence
  end

  def follow_up_reference_time
    scheduled_for || cancelled_at || updated_at
  end

  def self.appointment_numbers(sessions)
    where(application_id: sessions.map(&:application_id).uniq)
      .pluck(:id, Arel.sql('ROW_NUMBER() OVER (PARTITION BY application_id ORDER BY created_at, id)')).to_h
  end

  def appointment_number
    self.class.appointment_numbers([self])[id] if persisted?
  end

  # Locks the acting user, then the application, then this session, the order access changes use. The locked row
  # decides whether the actor may still work: a request that loaded the user before a capability change commits
  # must not act on the stale copy.
  def with_current_trainer_lock(actor)
    transaction do
      actor = User.lock_for_merge_integrity!(actor).fetch(actor.id) if actor&.persisted?
      application.with_lock do
        with_lock do
          errors.clear
          raise TrainingSessions::OperationError, I18n.t('training_rules.current_trainer_change') unless assigned_to?(actor)

          yield
        end
      end
    end
  end

  def open_status?
    OPEN_STATUSES.include?(status&.to_sym)
  end

  # True while the person still holds this row, as the application's covering trainer, and may take trainer work.
  def assigned_to?(user)
    user.present? && trainer_id == user.id && application.current_trainer?(user) && user.assignable_trainer?
  end

  private

  def retain_claimed_equipment_link(_equipment_item)
    return unless icc_claimed? && !icc_correction_write

    errors.add(:base, 'Filed equipment links require an audited correction')
    raise ActiveRecord::RecordInvalid, self
  end

  def entering_open_status?
    return false unless application_id
    return false unless OPEN_STATUSES.include?(status&.to_sym)
    return false if reopening_historical_session?

    new_record? || will_save_change_to_status?
  end

  def linked_equipment_includes_training_product
    return unless status_completed? && equipment_items.any?
    return if equipment_items.any? { |item| item.product_id == product_trained_on_id }

    errors.add(:equipment_items, 'must include the catalog product trained on')
  end

  def confirmed_training_product
    return unless status_completed? && (new_record? || will_save_change_to_status? || will_save_change_to_product_trained_on_id?)
    return if product_trained_on&.model_confirmed?

    errors.add(:product_trained_on, 'must be a confirmed catalog model')
  end

  def reserving_funded_slot?
    return false unless open_status?

    new_record? || will_save_change_to_funding_source? || (will_save_change_to_status? && OPEN_STATUSES.exclude?(status_was&.to_sym))
  end

  def training_session_capacity_available
    return unless application && Icanconnect::FUNDING_SOURCES.include?(funding_source)

    balance = TrainingSessions::Capacity.new(application, excluding: self).balance_for(application, funding_source)
    errors.add(:base, :training_session_quota_exhausted) if balance.remaining&.zero?
  end

  def reopening_historical_session?
    return false unless persisted? && will_save_change_to_status?
    return false unless OPEN_STATUSES.include?(status&.to_sym)

    HISTORICAL_STATUSES.include?(status_was&.to_sym)
  end

  def recorded_outcome_cannot_change
    return unless persisted? && will_save_change_to_status? && HISTORICAL_STATUSES.include?(status_was&.to_sym)

    if OPEN_STATUSES.include?(status&.to_sym)
      errors.add(:base, :historical_session_reopen)
    else
      errors.add(:base, I18n.t('training_rules.outcome_recorded'))
    end
  end

  # Checked for a new or changed assignee only, so a former assignee who lost eligibility can still be cancelled or edited.
  def trainer_must_be_trainer_type
    return unless trainer

    return if trainer.assignable_trainer?

    errors.add(:trainer, 'must be an active staff member with training capability')
  end

  def scheduled_time_must_be_future
    return unless status_scheduled? || status_confirmed?
    return unless scheduled_for_changed? || new_record?
    return unless scheduled_for.present? && scheduled_for <= Time.current

    errors.add(:scheduled_for, 'must be in the future')
  end

  def fixed_visit_fee_uses_cents
    value = fixed_visit_fee_before_type_cast
    return if value.blank? || value.to_d == value.to_d.round(2)

    errors.add(:fixed_visit_fee, 'must have no more than two decimal places')
  end

  def visit_start_precedes_end
    return if completed_at && actual_started_at < completed_at

    errors.add(:actual_started_at, :before_visit_end)
  end

  def actual_completion_within_request_lifetime
    return unless completed_at

    errors.add(:completed_at, I18n.t('training_rules.future_actual_completion')) if completed_at.future?
    errors.add(:completed_at, I18n.t('training_rules.completion_before_creation')) if completed_at < (created_at || Time.current)
  end

  def one_open_appointment
    return unless application.training_sessions.assigned_or_scheduled.where.not(id: id).exists?

    errors.add(:base, I18n.t('training_rules.close_open_first'))
  end

  def ensure_status_schedule_consistency
    self.status = :scheduled if scheduled_for_changed? && scheduled_for.present? && status_requested?

    return unless scheduled_for_changed? && scheduled_for.blank? && (status_scheduled? || status_confirmed?)

    errors.add(:scheduled_for, "cannot be removed while status is #{status}")
    throw(:abort)
  end
end
