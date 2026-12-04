# frozen_string_literal: true

require 'test_helper'

module Admin
  class ApplicationNotesControllerTest < ActionDispatch::IntegrationTest
    setup do
      @admin = create(:admin)
      @application = create(:application, user: create(:constituent, email: "constituent#{@admin.email}"))
      sign_in_as(@admin, bypass_mfa_enrollment: true)
    end

    test 'should create internal note' do
      assert_difference('ApplicationNote.count') do
        post admin_application_notes_path(@application), params: {
          application_note: {
            content: 'This is an internal note',
            internal_only: true
          }
        }
      end

      assert_redirected_to notes_path, status: :see_other
      assert_equal 'Note added successfully.', flash[:notice]

      note = ApplicationNote.last
      assert_equal @application, note.application
      assert_equal @admin, note.admin
      assert_equal 'This is an internal note', note.content
      assert note.internal_only
    end

    test 'should create public note' do
      assert_difference('ApplicationNote.count') do
        post admin_application_notes_path(@application), params: {
          application_note: {
            content: 'This is a public note',
            internal_only: false
          }
        }
      end

      assert_redirected_to notes_path, status: :see_other
      assert_equal 'Note added successfully.', flash[:notice]

      note = ApplicationNote.last
      assert_equal @application, note.application
      assert_equal @admin, note.admin
      assert_equal 'This is a public note', note.content
      assert_not note.internal_only
    end

    test 'should not create note with empty content' do
      assert_no_difference('ApplicationNote.count') do
        post admin_application_notes_path(@application), params: {
          application_note: {
            content: '',
            internal_only: true
          }
        }
      end

      assert_redirected_to notes_path, status: :see_other
      assert_match(/Failed to add note/, flash[:alert])
    end

    test 'the admin can assign complete reopen and unassign an existing note with attributed history' do
      note = create(:application_note, application: @application, admin: @admin)
      assignee = create(:admin)
      actions = [
        [{ assigned_to_id: assignee.id }, 'note_assigned', "Note assigned to #{assignee.full_name}."],
        [{ mark_done: true }, 'note_completed', 'Note marked as done.'],
        [{ mark_incomplete: true }, 'note_reopened', 'Note reopened.'],
        [{ unassign: true }, 'note_unassigned', 'Note unassigned successfully.']
      ]
      actions.each do |params, action, notice|
        assert_difference -> { @application.events.where(action: action).count }, 1 do
          patch admin_application_note_path(@application, note), params: params
        end
        assert_redirected_to notes_path, status: :see_other
        assert_equal notice, flash[:notice]
        note.reload
        if params[:unassign]
          assert_nil note.assigned_to_id, 'Unassign must clear the assignee'
        else
          assert_equal assignee.id, note.assigned_to_id, "#{action} must retain the selected assignee"
        end
        params[:mark_done] ? assert_not_nil(note.completed_at) : assert_nil(note.completed_at)
        event = @application.events.find_by!(action: action)
        assert_equal [@admin.id, note.id], [event.user_id, event.metadata['note_id']]
      end
      assert_equal 'This is a note about the application.', note.content
    end

    test 'a note from another application and a request without an action leave note state unchanged' do
      note = create(:application_note, application: @application, admin: @admin)
      other_application = create(:application)
      foreign_note = create(:application_note, application: other_application, admin: @admin)
      original = [note.attributes, foreign_note.attributes]

      assert_no_difference('Event.count') do
        patch admin_application_note_path(@application, foreign_note), params: { mark_done: true }
      end
      assert_response :not_found
      assert_equal original, [note.reload.attributes, foreign_note.reload.attributes]

      assert_no_difference('Event.count') do
        patch admin_application_note_path(@application, note)
      end
      assert_redirected_to notes_path, status: :see_other
      assert_equal 'No action provided.', flash[:alert]
      assert_equal original, [note.reload.attributes, foreign_note.reload.attributes]
    end

    test 'creates distinct audit events for notes assigned on the same application' do
      freeze_time
      other_admin = create(:admin)
      %w[First Second].each do |label|
        assert_difference(['ApplicationNote.count', -> { @application.events.where(action: 'note_assigned').count }]) do
          post admin_application_notes_path(@application), params: {
            application_note: {
              content: "#{label} assigned note",
              internal_only: true,
              assigned_to_id: other_admin.id
            }
          }
        end
        assert_redirected_to notes_path, status: :see_other
      end

      notes = @application.application_notes.order(:id).to_a
      events = @application.events.where(action: 'note_assigned').order(:id).to_a
      assert_equal(notes.map(&:id), events.map { |event| event.metadata['note_id'] })
      assert_equal [other_admin.id] * 2, notes.map(&:assigned_to_id)
      assert_equal([other_admin.id] * 2, events.map { |event| event.metadata['assigned_to_id'] })
      assert_equal [@admin.id] * 2, events.map(&:user_id)
      assert_no_match(/assigned note/, events.map(&:metadata).to_json)
      assert_equal 2, Applications::EventDeduplicationService.new.deduplicate(events).size

      assert_no_difference('Event.count') do
        patch admin_application_note_path(@application, notes.first), params: { assigned_to_id: other_admin.id }
      end
      assert_redirected_to notes_path, status: :see_other
    end

    test 'a failed assignment audit rolls back the new note' do
      other_admin = create(:admin)
      AuditEventService.expects(:log).with(has_entries(action: 'note_assigned')).raises(ActiveRecord::RecordNotSaved)

      assert_no_difference(['ApplicationNote.count', 'Event.count']) do
        post admin_application_notes_path(@application), params: {
          application_note: { content: 'Follow up', assigned_to_id: other_admin.id }
        }
      end

      assert_redirected_to notes_path, status: :see_other
      assert_equal 'Failed to add note with the selected assignee.', flash[:alert]
    end

    test 'a missing or unrecognized audience saves an internal note' do
      [{}, { internal_only: '0' }, { internal_only: '' }].each do |audience|
        assert_difference('ApplicationNote.count') do
          post admin_application_notes_path(@application), params: { application_note: { content: 'Admin note' }.merge(audience) }
        end
        assert ApplicationNote.last.internal_only?
      end
    end

    test 'follow-up can only be assigned to an active administrator on create or update' do
      note = create(:application_note, application: @application, admin: @admin)
      [@application.user.id, create(:admin, status: :inactive).id, User.maximum(:id) + 1].each do |id|
        assert_no_difference('ApplicationNote.count') do
          post admin_application_notes_path(@application), params: { application_note: { content: 'Follow up', assigned_to_id: id } }
        end
        assert_match(/active administrator/, flash[:alert])

        assert_no_difference('Event.count') do
          patch admin_application_note_path(@application, note), params: { assigned_to_id: id }
        end
        assert_match(/active administrator/, flash[:alert])
        assert_nil note.reload.assigned_to_id
      end
    end

    test 'the constituent sees shared text and cannot write an admin note' do
      create(:application_note, application: @application, admin: @admin, content: 'INTERNAL TEST NOTE')
      create(:application_note, :public, application: @application, admin: @admin, assigned_to: create(:admin),
                                         content: "Please contact us.\nUse the program phone number.")
      sign_in_as(@application.user, bypass_mfa_enrollment: true)

      get constituent_portal_application_path(@application, locale: :es)
      assert_response :success
      assert_select '#notes-heading', text: 'Notas del personal del programa'
      assert_select 'section[aria-labelledby=notes-heading] article', count: 1
      assert_select 'section[aria-labelledby=notes-heading] article p', text: /Please contact us.*Use the program phone number/m, count: 1
      assert_no_match(/INTERNAL TEST NOTE|Follow-up assigned/, response.body)

      assert_no_difference('ApplicationNote.count') do
        post admin_application_notes_path(@application), params: { application_note: { content: 'Forged admin note', internal_only: false } }
      end
      assert_redirected_to root_path
    end

    private

    def notes_path
      admin_application_path(@application, anchor: 'notes-title')
    end
  end
end
