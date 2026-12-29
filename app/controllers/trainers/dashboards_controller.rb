# frozen_string_literal: true

module Trainers
  class DashboardsController < Trainers::BaseController
    TRAINING_ACTIVITY_ACTIONS = %w[
      training_scheduled
      training_completed
      training_cancelled
      training_rescheduled
      training_followup_scheduled
      training_no_show
      training_missed
      training_status_changed
    ].freeze

    def show
      @equipment_delivery_count = Equipment::ConstituentDelivery.for_trainer(current_user).count
      @equipment_pickup_count = Equipment::OfficeHandoff.pickups_for(current_user).count
      load_training_sessions
      load_display_data
      load_recent_activity
      load_training_limits if current_user.admin?
    end

    private

    def load_training_limits
      no_store
      @training_limits = Applications::TrainingLimitQueue.new.entries
      @training_limit_trainers = @training_limits.filter_map { |entry| entry.application.assigned_trainer }.uniq.sort_by(&:full_name)
      @training_limit_trainer_id = params[:training_limit_trainer].to_s
      return if @training_limit_trainer_id.blank?

      @training_limits = @training_limits.select { |entry| entry.application.assigned_trainer_id.to_s == @training_limit_trainer_id }
    end

    def load_training_sessions
      now = Time.current
      @requested_sessions = training_sessions.where(status: :requested)
                                             .includes(application: :user)
                                             .order(created_at: :desc, id: :desc)
      @scheduled_sessions = training_sessions.where(status: %i[scheduled confirmed])
      @overdue_sessions = @scheduled_sessions.where(scheduled_for: ..now).includes(application: :user).order(:scheduled_for, :id)
      @overdue_sessions_count = @overdue_sessions.count
      @completed_sessions = training_sessions.where(status: :completed)
      @followup_sessions = ordered_followup_sessions
      load_admin_training_sessions
      @pending_training_requests = if current_user.admin?
                                     Application.with_pending_training_request
                                                .includes(:user)
                                                .order(training_requested_at: :asc, id: :asc)
                                   else
                                     Application.with_pending_training_request.where(assigned_trainer_id: current_user.id)
                                                .includes(:user).order(:training_requested_at, :id)
                                   end
      @unassigned_training_requests =
        if current_user.admin?
          Application.awaiting_trainer_assignment.includes(:user, :income_proof_attachment, :disability_certification_attachment).order(:training_requested_at, :id)
        else
          Application.none
        end
      if current_user.admin?
        @needs_trainer_summary = Applications::TrainingQueueSummary.new(applications: @unassigned_training_requests).call
        @assignment_capacity = ::TrainingSessions::Capacity.new(@unassigned_training_requests)
      end
      @assignable_trainers = User.assignable_for(:can_train).order(:last_name, :first_name, :id).to_a if current_user.admin? && @unassigned_training_requests.load.any?
      @pending_training_requests = @pending_training_requests.where.not(assigned_trainer_id: nil).includes(:assigned_trainer)
      summaries = ServiceDashboardSummary.new(training_sessions, timings: ServiceDashboardSummary::TRAINING,
                                                                 pending_requests: @pending_training_requests).call
      @scheduling_summary = summaries.fetch(:requested)
      @scheduled_summary = summaries.fetch(:scheduled)
      @scheduled_sessions_count = @scheduled_summary.count
      @needs_scheduling_count = @scheduling_summary.count
      @pending_request_sessions = TrainingSession.latest_per_application_records
                                                 .where(application: @pending_training_requests)
                                                 .index_by(&:application_id)
      @followup_sessions_count = @followup_sessions.count
      @my_scheduled_sessions_count = current_user.admin? ? @my_scheduled_sessions.count : 0

      @upcoming_sessions = @scheduled_sessions.where('scheduled_for > ?', now).order(:scheduled_for, :id)
                                              .includes(application: :user)
      @upcoming_sessions_count = @upcoming_sessions.count unless current_user.admin?
      @my_upcoming_sessions = @my_scheduled_sessions.where('scheduled_for > ?', now)
    end

    def load_admin_training_sessions
      @my_scheduled_sessions = TrainingSession.none
      return unless current_user.admin?

      @my_scheduled_sessions = TrainingSession.where(trainer_id: current_user.id, status: %i[scheduled confirmed])
                                              .includes(application: :user)
                                              .order(scheduled_for: :asc)
    end

    def load_display_data
      @overdue_sessions_display = @overdue_sessions.limit(10)
      @requested_sessions_display = @requested_sessions.includes(:trainer).limit(10)
      @upcoming_sessions_display = @upcoming_sessions.includes(:trainer).limit(10).load
      @my_scheduled_sessions_display = @my_upcoming_sessions.includes(:trainer).limit(10)
      @recent_completed_sessions = @completed_sessions
                                   .includes(:provider, application: :user)
                                   .order(completed_at: :desc)
                                   .limit(5)
      @recent_followup_sessions = @followup_sessions.limit(5)
      displayed = @overdue_sessions_display + @requested_sessions_display + @upcoming_sessions_display +
                  @my_scheduled_sessions_display + @recent_completed_sessions + @recent_followup_sessions
      @appointment_numbers = TrainingSession.appointment_numbers(displayed)
    end

    def ordered_followup_sessions
      scope = TrainingSession.ordered_followup_per_application
      current_user.admin? ? scope : scope.joins(:application).where(trainer_id: current_user.id, applications: { assigned_trainer_id: current_user.id })
    end

    def load_recent_activity
      @activity_logs = if current_user.admin?
                         admin_recent_activity
                       else
                         trainer_recent_activity
                       end
      Event.preload_auditable_associations(@activity_logs)
    end

    def admin_recent_activity
      Event.includes(:user, :auditable)
           .where(action: TRAINING_ACTIVITY_ACTIONS)
           .where("auditable_type = 'TrainingSession' OR metadata ? 'training_session_id'")
           .order(created_at: :desc)
           .limit(10)
           .to_a
    end

    def trainer_recent_activity
      training_session_ids = training_sessions.unscope(:includes).pluck(:id)
      return [] if training_session_ids.blank?

      Event.includes(:user, :auditable)
           .where(action: TRAINING_ACTIVITY_ACTIONS)
           .where(
             "(auditable_type = 'TrainingSession' AND auditable_id IN (:ids)) OR metadata->>'training_session_id' IN (:id_strings)",
             ids: training_session_ids,
             id_strings: training_session_ids.map(&:to_s)
           )
           .order(created_at: :desc)
           .limit(10)
           .to_a
    end

    def training_sessions
      @training_sessions ||= if current_user.admin?
                               # Admins see every training session.
                               TrainingSession.includes(application: :user)
                             else
                               # Trainers see their own sessions. After a reassignment only the completed ones stay visible.
                               TrainingSession.where(trainer_id: current_user.id).joins(:application)
                                              .where('applications.assigned_trainer_id = :trainer OR training_sessions.status = :completed',
                                                     trainer: current_user.id, completed: TrainingSession.statuses.fetch('completed'))
                                              .includes(application: :user)
                             end
    end
  end
end
