# frozen_string_literal: true

require 'application_system_test_case'

module Admin
  class PrintQueueTest < ApplicationSystemTestCase
    setup do
      @admin = create(:admin)
      load_seeded_email_templates('application_notifications_registration_confirmation')
      @pending_letter = queue_registration_letter(large_print: true)
      @pending_letter2 = queue_registration_letter(large_print: false)
      @printed_letter = create(:print_queue_item, letter_type: :account_created, admin: @admin)

      sign_in(@admin, bypass_mfa_enrollment: true)
    end

    test 'the queue groups active work, hides history and gates PDF generation on a selection' do
      visit admin_print_queue_index_path

      assert_selector 'h1', text: 'Print and mail queue'
      assert_selector 'h2', text: 'Ready to print (2)'
      assert_selector 'h2', text: 'Confirm printing (0)'
      assert_selector 'h2', text: 'Printed, waiting for mail (0)'
      within('nav[aria-label="Print queue navigation"]') do
        assert_selector 'a.btn.btn-outline', count: 2
        assert_link 'Communication settings', href: admin_email_templates_path(anchor: 'email-delivery')
        assert_link 'Back to Dashboard', href: admin_dashboard_path
      end

      assert_button 'Generate PDF', disabled: true
      find("#letter-#{@pending_letter.id}").check
      assert_button 'Generate PDF', disabled: false
      take_screenshot('print-and-mail-queue', html: true, full: true)

      assert_no_link "Review letter ##{@printed_letter.id}"
      page.current_window.resize_to(320, 844)
      assert_operator page.evaluate_script('document.documentElement.scrollWidth'), :<=, 320
      find('summary', exact_text: 'Recent activity').execute_script('this.focus()')
      page.driver.browser.keyboard.type(:Space)
      assert_selector 'details[open] summary:focus-visible', text: 'Recent activity'
      within('details[open]') do
        assert_selector 'h2', text: 'Print history (1)'
        assert_link "Review letter ##{@printed_letter.id}"
      end
      take_screenshot('print-and-mail-queue-history-phone', html: true, full: true)
    ensure
      page.current_window.resize_to(1200, 800)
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
