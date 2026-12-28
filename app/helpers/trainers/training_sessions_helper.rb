# frozen_string_literal: true

module Trainers
  module TrainingSessionsHelper
    def training_form_value(action, field, default = nil, form_values:)
      form_values.fetch(action, {}).fetch(field, default)
    end

    def training_required_label(text)
      safe_join([text, tag.span(t('trainer_workflow.forms.required'), class: 'text-sm font-normal')], ' ')
    end

    def training_filter_link(label, filters, selected)
      css = class_names('rounded-md border px-3 py-2 text-sm font-medium',
                        selected ? 'bg-primary-50 text-primary-800 border-primary-600' : 'bg-white border-gray-300 hover:bg-gray-50')
      link_to label, trainers_training_sessions_path(**filters), class: css, aria: { current: ('true' if selected) }
    end

    def training_list_filters
      params.permit(:scope, :status, :trainer_id, :page).to_h.symbolize_keys
    end

    def training_session_link(session, number:, filters: {}, latest_followup: false)
      action, anchor = training_session_destination(session, latest_followup:)
      label = t("trainer_workflow.list.actions.#{action}")
      name = t('trainer_workflow.list.action_name', action: label, name: session.application.constituent_full_name, number:)

      link_to label, trainers_training_session_path(session, **filters, anchor:), class: 'text-primary-700 underline', aria: { label: name }
    end

    def training_session_destination(session, latest_followup:)
      return [:view_report, 'session-heading'] if session.status_completed?
      return [:view_details, nil] unless session.assigned_to?(current_user)
      return [:view_schedule, 'session-actions'] if session.status_requested?
      return [:complete_report, 'report-heading'] if session.can_complete?
      return [:follow_up_link, 'session-actions'] if latest_followup

      [:view_details, nil]
    end

    def training_delivery_status(item, trainer)
      status = if item.trainer_handed_off_at?
                 item.handoff_trainer_id == trainer.id ? :in_your_care : :with_trainer
               elsif item.available_at_mat?
                 :at_mat
               elsif item.shipped_at?
                 :in_transit
               else
                 :awaiting_shipment
               end
      t("equipment_deliveries.#{status}")
    end

    def training_action_url(action, session)
      case action
      when :schedule then schedule_trainers_training_session_path(session, **training_list_filters)
      when :cancel then cancel_trainers_training_session_path(session, **training_list_filters)
      when :no_show then no_show_trainers_training_session_path(session, **training_list_filters)
      when :reschedule then reschedule_trainers_training_session_path(session, **training_list_filters)
      when :schedule_additional then schedule_additional_trainers_training_session_path(session, **training_list_filters)
      when :follow_up then trainers_training_session_follow_up_path(session, **training_list_filters)
      end
    end

    def training_available_actions(session, can_manage:)
      return [] unless can_manage
      return %i[schedule cancel] if session.status_requested?
      return [] unless session.status_scheduled? || session.status_confirmed?

      actions = %i[complete reschedule cancel]
      actions << :no_show if session.scheduled_for.present? && session.scheduled_for <= Time.current
      actions
    end

    def training_next_action(session, can_manage:, actor:)
      return unless can_manage
      return :follow_up if session.needs_followup? && session.application.latest_training_follow_up_session&.id == session.id
      return :schedule_additional if session.application.additional_training_session_eligible?(session, actor: actor)

      nil
    end

    def training_next_action_unavailable_reason(session, can_manage:, actor:)
      return unless can_manage && (session.status_completed? || session.needs_followup?)
      return if session.status_completed? && session.application.latest_training_session&.id != session.id

      session.application.new_training_work_eligibility_error(actor: actor, source: session)
    end
  end
end
