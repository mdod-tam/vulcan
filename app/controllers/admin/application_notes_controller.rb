# frozen_string_literal: true

module Admin
  # Application notes and staff follow-up.
  class ApplicationNotesController < BaseController
    before_action :set_application
    before_action :set_note, only: %i[update]

    def create
      attributes = note_params
      assignee_id = attributes.delete(:assigned_to_id).presence
      assignee = ApplicationNote.assignable_admins.find_by(id: assignee_id) if assignee_id
      return redirect_to_notes(alert: 'Choose an active administrator for follow-up.') if assignee_id && !assignee

      @note = @application.application_notes.new(attributes.merge(admin: current_user))
      redirect_with_result(save_note(assignee), notice: t('.note_added'), alert: 'Failed to add note with the selected assignee.')
    rescue ActiveRecord::RecordInvalid => e
      redirect_to_notes(alert: "Failed to add note: #{e.record.errors.full_messages.join(', ')}")
    end

    def update
      if params[:unassign]
        redirect_with_result(@note.unassign!, notice: 'Note unassigned successfully.', alert: 'Failed to unassign note.')
      elsif params[:mark_done]
        redirect_with_result(@note.mark_as_done!, notice: 'Note marked as done.', alert: 'Failed to mark note as done.')
      elsif params[:mark_incomplete]
        redirect_with_result(@note.mark_as_incomplete!, notice: 'Note reopened.', alert: 'Failed to reopen note.')
      elsif params[:assigned_to_id].present?
        assign_note
      else
        redirect_to_notes(alert: 'No action provided.')
      end
    end

    private

    def set_application
      @application = Application.find(params.expect(:application_id))
    end

    def set_note
      @note = @application.application_notes.find(params.expect(:id))
    end

    def note_params
      attributes = params.expect(application_note: %i[content internal_only assigned_to_id])
      attributes.merge(internal_only: [false, 'false'].exclude?(attributes[:internal_only]))
    end

    def save_note(assignee)
      @note.transaction(requires_new: true) do
        @note.save!
        raise ActiveRecord::Rollback if assignee && !@note.assign_to!(assignee)

        true
      end
    end

    def assign_note
      assignee = ApplicationNote.assignable_admins.find_by(id: params.expect(:assigned_to_id))
      return redirect_to_notes(alert: 'Choose an active administrator for follow-up.') unless assignee

      redirect_with_result(@note.assign_to!(assignee), notice: "Note assigned to #{assignee.full_name}.", alert: 'Failed to assign note.')
    end

    def redirect_with_result(success, notice:, alert:)
      flash_message = success ? { notice: } : { alert: }
      redirect_to_notes(**flash_message)
    end

    def redirect_to_notes(**flash_message)
      redirect_to admin_application_path(@application, anchor: 'notes-title'), status: :see_other, **flash_message
    end
  end
end
