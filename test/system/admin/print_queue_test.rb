# frozen_string_literal: true

require 'application_system_test_case'

module Admin
  # Letters move from awaiting release, to released (awaiting print confirmation), to printed.
  # Releasing and marking letters printed are covered in OutboundPrintControlsTest.
  class PrintQueueTest < ApplicationSystemTestCase
    setup do
      @admin = create(:admin)
      load_seeded_email_templates('application_notifications_registration_confirmation')
      @pending_letter = queue_registration_letter(large_print: true)
      @pending_letter2 = queue_registration_letter(large_print: false)
      @printed_letter = create(:print_queue_item, letter_type: :account_created, admin: @admin)

      sign_in(@admin, bypass_mfa_enrollment: true)
    end

    test 'the queue groups letters by stage and gates release on a selection' do
      visit admin_print_queue_index_path

      assert_selector 'h1', text: 'Print Queue'
      assert_selector 'h2', text: 'Awaiting release (2)'
      assert_selector 'h2', text: 'Released — awaiting print confirmation (0)'
      assert_selector 'h2', text: 'Recently printed (1)'

      assert_button 'Release and download selected', disabled: true
      find("#letter-#{@pending_letter.id}").check
      assert_button 'Release and download selected', disabled: false
    end

    test 'each letter opens its review page' do
      visit admin_print_queue_index_path

      assert_text 'Large print', count: 1
      take_screenshot('print-queue-large-print', html: true, full: true)
      click_link "Review letter ##{@pending_letter.id}"

      assert_selector 'h1', text: "Letter ##{@pending_letter.id}"
      assert_text 'Large print'
    end

    test 'staff can change the large print preference on a constituent profile' do
      user = @pending_letter2.constituent
      visit edit_admin_user_path(user)

      check 'Large print for mailed letters'
      take_screenshot('constituent-large-print-preference', html: true, full: true)
      click_button 'Update User'

      assert_current_path admin_user_path(user)
      assert_text 'Mailed letters: Large print'
      assert_predicate user.reload, :large_print_letters?
    end

    private

    def queue_registration_letter(large_print:)
      recipient = create(:constituent, communication_preference: :letter, large_print_letters: large_print)
      ApplicationNotificationsMailer.registration_confirmation(recipient).deliver_now
      PrintQueueItem.where(constituent: recipient, letter_type: :registration_confirmation).sole
    end
  end
end
