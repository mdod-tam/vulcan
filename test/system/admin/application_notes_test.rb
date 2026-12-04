# frozen_string_literal: true

require 'application_system_test_case'

module Admin
  class ApplicationNotesTest < ApplicationSystemTestCase
    test 'the note audience determines confirmation and the follow-up stays attached to the note' do
      admin = create(:admin, first_name: 'Jordan', last_name: 'Lee')
      application = create(:application, :in_progress)
      note_form = "form[action='#{admin_application_notes_path(application)}']"
      sign_in(admin, bypass_mfa_enrollment: true)
      visit admin_application_path(application)

      within note_form do
        assert_checked_field 'application_note_internal_only_true'
        assert_field 'application_note_internal_only_false', disabled: false
        fill_in 'Note', with: 'Check the returned form before calling.'
        select admin.full_name, from: 'Assign follow-up (optional)'
        find_button('Add Note').double_click
      end
      assert_text 'Check the returned form before calling.'
      assert_text "Follow-up assigned to #{admin.full_name}"
      assert application.application_notes.internal_notes.sole

      within note_form do
        choose 'application_note_internal_only_false'
        fill_in 'Note', with: 'We received your form. We will call you this week.'
      end
      take_screenshot('application-notes-shared-selected', full: true, html: true)

      within note_form do
        dismiss_confirm('This note will be shared with the constituent. Proceed?') { click_button 'Add Note' }
        assert_checked_field 'application_note_internal_only_false'
        assert_field 'Note', with: 'We received your form. We will call you this week.'
        assert_empty application.application_notes.public_notes

        accept_confirm('This note will be shared with the constituent. Proceed?') { click_button 'Add Note' }
      end
      assert_selector "#{note_form} #application_note_internal_only_true:checked"
      shared_note = application.application_notes.public_notes.sole
      within "#application-note-#{shared_note.id}" do
        assert_text 'Shared with constituent'
        find('summary', text: 'Assign follow-up').click
        select admin.full_name, from: 'Administrator'
        click_button 'Assign', exact: true
      end
      within "#application-note-#{shared_note.id}" do
        assert_text "Follow-up assigned to #{admin.full_name}"
        click_button 'Mark as Done'
        assert_button 'Reopen'
      end
      assert shared_note.reload.completed_at
      take_screenshot('application-notes-with-follow-up', full: true, html: true)
    end
  end
end
