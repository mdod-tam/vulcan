# frozen_string_literal: true

require 'application_system_test_case'

module Admin
  class EmailLinksTest < ApplicationSystemTestCase
    test 'application reminder previews identify the dashboard link after a draft edit' do
      name = 'application_notifications_proof_needs_review_reminder'
      load_seeded_email_templates(name)
      template = EmailTemplate.find_by!(name: name, format: :text, locale: 'en')
      sign_in(create(:admin), bypass_mfa_enrollment: true)

      visit admin_email_template_path(template)
      assert_reminder_link
      take_screenshot('reminder-saved', full: true, html: true)

      visit edit_admin_email_template_path(template)
      find_by_id('email-template-subject-en').set('Draft review reminder')
      click_button 'Preview Draft'
      within '#template-preview-en' do
        assert_text 'Draft review reminder'
        assert_reminder_link
      end
      take_screenshot('reminder-draft', full: true, html: true)

      visit new_test_email_admin_email_template_path(template)
      assert_reminder_link
      take_screenshot('reminder-test-send', full: true, html: true)
    end

    private

    def assert_reminder_link
      assert_selector '.email-body h1'
      assert_selector '.email-body h2', text: 'Pending applications (5)'
      assert_selector '.email-body ul li', count: 5
      assert_no_text '===='
      assert_link 'Review pending applications', href: 'https://example.com/admin/applications'
      assert_no_text 'https://example.com/admin/applications'
    end
  end
end
