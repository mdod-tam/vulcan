# frozen_string_literal: true

module Evaluators
  module EvaluationsHelper
    def evaluation_action_link(evaluation, **filters)
      label, anchor = evaluation_action_destination(evaluation)
      link_to label, evaluators_evaluation_path(evaluation, **filters, anchor: anchor),
              class: 'btn btn-primary btn-sm', aria: { label: t('evaluators.evaluations.navigation.named_action', action: label, name: evaluation.constituent.full_name) }
    end

    def evaluation_action_destination(evaluation)
      return [t('evaluators.evaluations.navigation.view_report'), nil] if evaluation.status_completed?
      return [t('evaluators.evaluations.navigation.details'), nil] unless evaluation.assigned_to?(current_user)

      actions = evaluation_visible_form_actions(evaluation, can_manage: true)
      return [t('evaluators.evaluations.forms.schedule'), 'schedule-heading'] if actions.include?(:schedule)
      return [t('evaluators.evaluations.navigation.report'), 'report-heading'] if actions.include?(:submit_report)
      return [t('evaluators.evaluations.forms.reschedule'), 'reschedule-heading'] if actions.include?(:reschedule)

      [t('evaluators.evaluations.navigation.details'), nil]
    end

    def evaluation_filter_classes(current)
      class_names('px-4 py-2 rounded-md font-medium transition-colors duration-200',
                  current ? 'bg-white shadow-elevation-1 text-primary-600' : 'text-gray-700 hover:bg-gray-200')
    end

    def evaluation_status_filter(status, scope:, selected:)
      current = status == 'needs_followup' ? %w[needs_followup cancelled no_show].include?(selected) : status == selected
      link_to t(status || :all, scope: 'evaluators.evaluations.filters'),
              evaluators_evaluations_path(scope: scope, status: status),
              class: evaluation_filter_classes(current), aria: { current: ('page' if current) }
    end

    def evaluation_list_filters
      params.permit(:scope, :status).to_h.symbolize_keys
    end

    def evaluation_appointment_fields(values, field, suggested)
      return values if values.key?(:appointment_time) || values.key?(:appointment_period) || values[field].to_s.match?(/\A\d{4}-\d{2}-\d{2}\z/)

      value = values.fetch(field, suggested)
      time = value.is_a?(String) ? Time.zone.parse(value) : value
      { field => time&.to_date, appointment_time: time&.strftime('%-I:%M'), appointment_period: time&.strftime('%p') }
    rescue ArgumentError
      {}
    end

    def evaluation_action_error_heading(action)
      t(
        "evaluators.evaluations.forms.error_headings.#{action}",
        default: t('evaluators.evaluations.forms.errors_heading')
      )
    end

    def evaluation_visible_form_actions(evaluation, can_manage:)
      return [] unless can_manage

      case evaluation.status
      when 'requested'
        return [] if evaluation.evaluation_date.present?

        actions = %i[schedule cancel]
        actions << :submit_report if evaluation.outside_specialist_report_allowed?(current_user)
        actions
      when 'scheduled', 'confirmed'
        actions = %i[submit_report reschedule cancel]
        actions.insert(1, :no_show) if evaluation.evaluation_date.present? && evaluation.evaluation_date < Time.current
        actions
      when 'cancelled', 'no_show', 'rescheduled'
        [:reschedule]
      when 'completed'
        [:supplemental_notes]
      else
        []
      end
    end

    def evaluation_assessment_source_options(evaluation)
      options = [[t('evaluators.evaluations.details.specialist'), 'outside_specialist']]
      options.unshift([t('evaluators.evaluations.details.direct'), 'direct_assessment']) unless evaluation.status_requested?
      options
    end

    def evaluation_recommendation_visible?(product, groups, selected_ids)
      product.eligible_for?(groups) || selected_ids.map(&:to_s).include?(product.id.to_s)
    end

    def evaluation_equipment_profile_values(evaluation, form_values)
      values = evaluation.application.suggested_constituent_shipping_snapshot
      values.merge(form_values.slice(*EquipmentShipping::FIELDS.map(&:to_s)))
    end

    def evaluation_report_error_targets
      {
        products_tried_inputs: 'products-tried-group',
        recommended_product_ids: 'catalog-recommendations-group',
        recommendation_outcome: 'recommendation-outcome-group',
        shipping_destination: 'report-shipping-destination',
        program_disability_groups: 'program-groups-group'
      }
    end
  end
end
