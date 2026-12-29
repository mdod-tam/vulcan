# frozen_string_literal: true

module Trainers
  class TrainingSessionsController < Trainers::BaseController
    APPOINTMENT = %i[scheduled_for appointment_time appointment_period].freeze
    VISIT = %i[completed_at appointment_time appointment_period actual_started_at start_time start_period provider_choice provider_id].freeze
    FORM_FIELDS = {
      schedule: APPOINTMENT + %i[planned_minutes location internal_notes],
      schedule_additional: APPOINTMENT + %i[planned_minutes location internal_notes],
      follow_up: APPOINTMENT + %i[planned_minutes location internal_notes reschedule_reason],
      reschedule: APPOINTMENT + %i[planned_minutes location reschedule_reason],
      complete: VISIT + [:product_trained_on_id, :duration_hours, :trip_choice, :trip_origin,
                         :trip_destination, :trip_mileage, :trip_hours, :internal_notes, :constituent_summary, :summary_locale,
                         { equipment_item_ids: [], delivered_equipment_item_ids: [] }],
      cancel: %i[cancellation_reason cancellation_initiator],
      no_show: %i[no_show_notes]
    }.freeze

    FORM_ERROR_FIELD_ALIASES = { product_trained_on: :product_trained_on_id }.freeze

    before_action :set_training_session, only: %i[show equipment_choices complete schedule schedule_additional reschedule cancel no_show]
    before_action :authorize_training_session_mutation!, only: %i[equipment_choices complete schedule schedule_additional reschedule cancel no_show]

    def index
      render_filtered_sessions(params[:status])
    end

    def filter
      render_filtered_sessions(params[:status])
    end

    def requested
      render_filtered_sessions('requested')
    end

    def scheduled
      render_filtered_sessions('scheduled')
    end

    def completed
      render_filtered_sessions('completed')
    end

    def needs_followup
      render_filtered_sessions('needs_followup')
    end

    def show
      confirmation = flash[:training_confirmation]
      @confirmation = confirmation['action'] if confirmation && confirmation['session_id'] == @training_session.id
      flash.delete(:training_confirmation)
      prepare_show_context
    end

    def equipment_choices
      no_store
      return head :unprocessable_content unless @training_session.can_complete?

      visit = params.permit(*VISIT)
      parsed = appointment(visit, :completed_at)
      return render json: { invalid_time: t("appointment.errors.#{parsed.error}") } if parsed.error

      completed_at = parsed.value

      choices = visit_equipment_choices(@training_session.application, completed_at)
      if @training_session.funding_source == 'icanconnect'
        choices[:travel] = travel_options(visit, completed_at)
        choices[:duration] = visit_duration_text(appointment(visit, :actual_started_at).value, completed_at)
      end
      render json: choices
    end

    def complete
      run_training_command(:complete, ::TrainingSessions::CompleteService)
    end

    def schedule
      run_training_command(:schedule, ::TrainingSessions::ScheduleService)
    end

    def schedule_additional
      run_training_command(:schedule_additional, ::TrainingSessions::ScheduleAdditionalService)
    end

    def reschedule
      run_training_command(:reschedule, ::TrainingSessions::RescheduleService)
    end

    def cancel
      run_training_command(:cancel, ::TrainingSessions::CancelService)
    end

    def no_show
      run_training_command(:no_show, ::TrainingSessions::NoShowService)
    end

    private

    def run_training_command(action, service)
      attempted = params.permit(*FORM_FIELDS.fetch(action))
      attributes = attempted.to_h
      errors = parse_appointment_fields(action, attributes)
      return render_training_failure(action, attempted, errors:) if errors.any?

      result = service.new(@training_session, current_user, attributes).call
      if result.success?
        outcome = result.data[:notification_outcome]
        flash[:alert] = t('training_feedback.save_warning') if outcome&.warning?
        session = result.data[:training_session] || @training_session
        if %i[cancel no_show].include?(action)
          redirect_to trainers_training_session_path(session, **helpers.training_list_filters), notice: result.message, status: :see_other
        else
          confirmation = { complete: 'complete', reschedule: 'rescheduled' }.fetch(action, 'scheduled')
          flash[:training_confirmation] = { 'action' => confirmation, 'session_id' => session.id }
          redirect_to trainers_training_session_path(session, **helpers.training_list_filters, anchor: 'training-confirmation'), status: :see_other
        end
      else
        render_training_failure(action, attempted, result.message, result.data&.[](:training_session))
      end
    end

    def appointment(values, field)
      return AppointmentTime.parse(values, field, :start_time, :start_period) if field == :actual_started_at

      AppointmentTime.parse(values, field)
    end

    def parse_appointment_fields(action, attributes)
      errors = {}
      fields = []
      fields << :scheduled_for if FORM_FIELDS.fetch(action).include?(:scheduled_for)
      if action == :complete
        fields << :actual_started_at if @training_session.funding_source == 'icanconnect'
        fields << :completed_at
        provider = report_provider(attributes)
        if provider
          attributes[:provider_id] = provider.id
        elsif attributes[:provider_choice] == 'other'
          errors[:provider_id] = [t('report_provider.trainer.prompt')]
        else
          errors[:provider_choice] = [t('trainer_workflow.forms.choose_provider_choice')]
        end
      end
      fields.each do |field|
        parsed = appointment(attributes, field)
        attributes[field] = parsed.value
        errors[parsed.error_field] = [t("appointment.errors.#{parsed.error}")] if parsed.error
      end
      errors
    end

    def other_trainers
      ReportProviders.new(:can_train, excluding: current_user)
    end

    def report_provider(values)
      case values[:provider_choice]
      when 'self' then current_user
      when 'other' then other_trainers.find_other(values[:provider_id])
      end
    end

    def travel_options(values, time)
      ::TrainingSessions::Billing.new(@training_session, time&.to_date, provider_id: report_provider(values)&.id).options
    end

    def render_training_failure(action, attempted, message = nil, result_record = nil, errors: nil)
      errors ||= training_action_errors(action, result_record || @training_session)
      errors[:base] = [message] if errors.empty?
      @training_session.reload
      unless current_user.admin? || current_assignment? || @training_session.status_completed?
        redirect_to trainers_training_sessions_path, alert: t('training_feedback.coverage_changed'), status: :see_other
        return
      end
      @training_form_values = { action => attempted.to_h.with_indifferent_access }
      @training_form_errors = { action => errors }
      @failed_training_action = action
      prepare_show_context
      render 'trainers/training_sessions/show', status: :unprocessable_content
    end

    def training_action_errors(action, session)
      fields = FORM_FIELDS.fetch(action)
      groups = fields.grep(Hash).flat_map(&:keys)
      session.errors.each_with_object({}) do |error, mapped|
        attribute = FORM_ERROR_FIELD_ALIASES.fetch(error.attribute, error.attribute)
        group_error = groups.include?(attribute)
        key = fields.include?(attribute) || group_error ? attribute : :base
        (mapped[key] ||= []) << (group_error ? error.message : error.full_message)
      end
    end

    def prepare_show_context
      @training_form_values ||= {}
      @training_form_errors ||= {}
      @application = @training_session.application
      @constituent = @application.user
      @session_number = @training_session.appointment_number
      @can_manage_training_session = current_assignment?
      @available_actions = helpers.training_available_actions(@training_session, can_manage: @can_manage_training_session)
      @next_action = helpers.training_next_action(@training_session, can_manage: @can_manage_training_session, actor: current_user)
      @current_training_access = current_user.admin? || @can_manage_training_session
      return unless @current_training_access

      @contact_context = ::Applications::ContactContext.new(application: @application)
      capacity = ::TrainingSessions::Capacity.new(@application)
      @training_balance = capacity.balance_for(@application, @training_session.funding_source)
      @open_training_sessions = @application.training_sessions.assigned_or_scheduled.includes(:trainer).order(:created_at, :id)
      @previous_training_sessions = @training_session.previous_completed_sessions
      @evaluation_recommendations = @application.evaluations.completed_sessions.by_report_submission.includes(:recommended_products).first
      @known_products = ::Applications::ProductHistory.new(applications: Application.where(id: @application.id)).products
      @available_products = @known_products.select(&:model_confirmed?) + Product.model_confirmed.order(:name, :id).where.not(id: @known_products.map(&:id)).to_a
      @equipment_for_delivery = Equipment::ConstituentDelivery.for_trainer(current_user)
                                                              .where(application_id: @application.id).includes(:product).order(:id).to_a
      @delivery_plan = Equipment::DeliveryPlan.new([@application]) if @can_manage_training_session && @training_session.open_status? && @application.status_approved?
      prepare_completion_equipment if @can_manage_training_session && @training_session.can_complete?
      @activity_logs = ::TrainingSessions::AuditLogBuilder.new(@training_session).build
      @training_notifications = Notification.where(notifiable: @training_session).order(created_at: :desc, id: :desc)
      EmailDelivery::Visibility.preload(@training_notifications)
      @unlinked_training_attempts = @training_session.email_delivery_attempts.where(notification_id: nil).includes(:delivery_owner).order(:id)
    end

    def prepare_completion_equipment
      received = @application.equipment_items.received_by_constituent.includes(:product).to_a
      @completion_equipment_items = (received + @equipment_for_delivery).sort_by(&:id)
      @providers = other_trainers.options
      values = @training_form_values[:complete]
      icc = @training_session.funding_source == 'icanconnect'
      @visit_start = values ? appointment(values, :actual_started_at).value : @training_session.scheduled_for
      @completion_time = if values
                           appointment(values, :completed_at).value
                         elsif icc && @visit_start && @training_session.planned_minutes
                           @visit_start + @training_session.planned_minutes.minutes
                         end
      @visit_equipment_choices = visit_equipment_choices(@application, @completion_time)
      return unless icc

      @travel_options = travel_options(values || {}, @completion_time)
      @visit_duration_text = visit_duration_text(@visit_start, @completion_time)
    end

    def visit_duration_text(started_at, completed_at)
      return t('trainer_workflow.billing.duration_missing') unless started_at && completed_at

      hours = ::TrainingSessions::Billing.duration_hours(started_at, completed_at)
      return t('trainer_workflow.billing.duration_invalid') unless hours&.positive?

      t('trainer_workflow.billing.duration', count: hours.to_f, hours: helpers.number_with_precision(hours, precision: 2, strip_insignificant_zeros: true))
    end

    def visit_equipment_choices(application, completed_at)
      return { delivered: [], used: [] } unless completed_at

      delivered = Equipment::ConstituentDelivery.for_visit(current_user, application_id: application.id, completed_at:).ids
      received = application.equipment_items.received_by_constituent(by: completed_at.to_date).ids
      { delivered:, used: (received | delivered) }
    end

    def render_filtered_sessions(status)
      @current_scope = current_user.admin? && params[:scope] != 'mine' ? 'all' : 'mine'
      @current_status = status if TrainingSession.statuses.key?(status.to_s) || status == 'needs_followup'
      @trainer_filter = User.find_by(id: params[:trainer_id]) if current_user.admin? && params[:trainer_id].present?
      query = if current_user.admin? && @current_scope == 'all'
                TrainingSession.all
              else
                TrainingSession.where(trainer_id: current_user.id).joins(:application)
                               .where('applications.assigned_trainer_id = :trainer OR training_sessions.status = :completed',
                                      trainer: current_user.id, completed: TrainingSession.statuses.fetch('completed'))
              end
      query = query.where(trainer_id: @trainer_filter.id) if @trainer_filter
      query = filtered_status(query, @current_status)
      @pagy, @training_sessions = paginate_or_first_page(query.includes(application: :user))
      @appointment_numbers = TrainingSession.appointment_numbers(@training_sessions)
      @latest_followup_ids = latest_followup_ids(@training_sessions)
      render :index
    end

    def latest_followup_ids(sessions)
      outcomes = sessions.select(&:needs_followup?)
      TrainingSession.latest_followup_per_application.where(application_id: outcomes.map(&:application_id), id: outcomes.map(&:id)).ids
    end

    def filtered_status(query, status)
      case status
      when 'scheduled'
        query.where(status: %i[scheduled confirmed]).order(:scheduled_for, :id)
      when 'completed'
        query.where(status: :completed).order(completed_at: :desc, id: :desc)
      when 'needs_followup', 'cancelled', 'no_show'
        query.merge(TrainingSession.ordered_followup_per_application(status == 'needs_followup' ? %i[cancelled no_show] : status))
             .joins(:application).where('applications.assigned_trainer_id = training_sessions.trainer_id')
      else
        query = query.where(status: status) if status.present?
        query.order(created_at: :desc, id: :desc)
      end
    end

    def set_training_session
      scope = if current_user.admin?
                TrainingSession.all
              else
                TrainingSession.where(trainer_id: current_user.id)
              end
      @training_session = scope.find(params[:id] || params[:training_session_id])
      return if current_user.admin? || current_assignment? || @training_session.status_completed?

      raise ActiveRecord::RecordNotFound
    end

    def authorize_training_session_mutation!
      return if current_assignment?

      redirect_to trainers_training_session_path(@training_session),
                  alert: t('trainers.training_sessions.flash.assigned_trainer_only'), status: :see_other
    end

    def current_assignment?
      @training_session.assigned_to?(current_user)
    end
  end
end
