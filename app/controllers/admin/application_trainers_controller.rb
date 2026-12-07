# frozen_string_literal: true

module Admin
  # Assigns, transfers and removes the trainer coverage of an application.
  class ApplicationTrainersController < BaseController
    include LoadsApplication
    include PractitionerSelection

    def assign_trainer
      trainer = selected_practitioner(:can_train, :trainer_id)
      result = Applications::TrainerAssignment.assign(@application, trainer, actor: current_user, funding_source: params.fetch(:funding_source, 'mat'))
      flash[:training_funding_retry] = { application_id: @application.id, trainer_id: trainer&.id, funding_source: params[:funding_source] } if result.failure?

      finish(result, pass: t('admin.applications.assign_trainer.trainer_assign_pass'),
                     fail: t('admin.applications.assign_trainer.trainer_assign_fail'),
                     warning: 'Saved. A training notice could not be queued. Do not repeat the assignment.',
                     return_to_dashboard: params[:return_context] == 'training_dashboard')
    end

    def reassign_trainer
      trainer = selected_practitioner(:can_train, :trainer_id)
      result = Applications::TrainerAssignment.reassign(@application, trainer, actor: current_user,
                                                                               expected_version: params[:expected_version].to_s)

      finish(result, pass: t('admin.applications.reassign_trainer.trainer_reassign_pass'),
                     fail: t('admin.applications.reassign_trainer.trainer_reassign_fail'),
                     warning: 'Saved. A training notice could not be queued. Do not repeat the reassignment.')
    end

    def unassign_trainer
      result = Applications::TrainerAssignment.unassign(@application, actor: current_user, reason: params[:unassign_reason])

      finish(result, pass: t('admin.applications.unassign_trainer.trainer_unassign_pass'),
                     fail: t('admin.applications.unassign_trainer.trainer_unassign_fail'),
                     warning: 'Coverage removed. A cancellation notice could not be queued. Do not repeat the removal.')
    end

    private

    # A saved change whose notice could not be queued still succeeds, with a warning not to repeat it.
    def finish(result, pass:, fail:, warning:, return_to_dashboard: false)
      destination = return_to_dashboard ? trainers_dashboard_path(anchor: 'needs-trainer-section') : admin_application_path(@application)
      if result.success?
        flash[:alert] = warning if result.data[:notification_outcomes].any?(&:warning?)
        redirect_to destination, notice: pass
      else
        redirect_to destination, alert: result.message.presence || fail
      end
    end
  end
end
