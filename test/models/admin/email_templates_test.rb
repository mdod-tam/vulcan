# frozen_string_literal: true

require 'test_helper'

module Admin
  class EmailTemplatesTest < ActiveSupport::TestCase
    setup do
      DatabaseCleaner.clean if defined?(DatabaseCleaner)

      @admin = create(:admin)
      unique_id = SecureRandom.hex(4)
      html_name  = "test_template_html_#{unique_id}"
      text_name  = "test_template_text_#{unique_id}"

      @template_html = create(:email_template, :html, name: html_name, subject: 'HTML Subject',
                                                      body: '<p>HTML Body {{ name }}</p>')
      @template_text = create(:email_template, :text, name: text_name, subject: 'Text Subject', body: 'Text Body {{ name }}')

      EmailTemplates::SampleData.stubs(:for_template_name).returns({ 'name' => 'System Test User' })
    end

    teardown do
      ActionMailer::Base.deliveries.clear
    end

    test 'sending a test email' do
      # Delivers through the mailer directly, without the UI.

      sample_data = { 'name' => 'System Test User Text' }
      rendered_subject, rendered_body = @template_text.render(**sample_data.symbolize_keys)

      assert_emails 1 do
        AdminTestMailer.with(
          user: @admin,
          recipient_email: @admin.email,
          template_name: @template_text.name,
          subject: rendered_subject,
          body: rendered_body,
          format: @template_text.format
        ).test_email.deliver_now
      end

      last_email = ActionMailer::Base.deliveries.last
      assert_not_nil last_email, 'No email was delivered'
      assert_equal "[TEST] Text Subject (Template: #{@template_text.name})", last_email.subject
      assert_equal [@admin.email], last_email.to

      email_body = if last_email.multipart? && last_email.text_part
                     last_email.text_part.body.to_s
                   else
                     last_email.body.to_s
                   end
      assert_match 'Text Body System Test User Text', email_body
    end

    test 'previewing a template with variables' do
      sample_data = { 'name' => 'System Test User HTML' }
      _rendered_subject, rendered_body = @template_html.render(**sample_data)
      assert_match 'HTML Body System Test User HTML', rendered_body
    end

    test 'validate_variables_in_body rejects unauthorized variables' do
      @template_text.body = 'Hello {{ name }}, here is an unauthorized variable: {{ unauthorized_var }}'

      assert_not @template_text.valid?, 'Template should be invalid with unauthorized variables'
      assert @template_text.errors[:body].any?, 'Should have body errors'
      assert_includes @template_text.errors[:body].first, 'Use variables from Insert Variable only'
      assert_includes @template_text.errors[:body].first, 'unauthorized_var'
    end

    test 'validate_variables_in_body allows optional variables' do
      optional_vars = @template_text.optional_variables

      if optional_vars.any?
        @template_text.body = "Hello {{ name }}, optional: {{ #{optional_vars.first} }}"
        assert @template_text.valid?, 'Template should be valid with optional variables'
      else
        @template_text.body = 'Hello {{ name }}'
        assert @template_text.valid?, 'Template should remain valid when no optional variables are configured'
      end
    end

    test 'validate_variables_in_body allows required variables' do
      required_vars = @template_text.required_variables

      if required_vars.any?
        @template_text.body = "Hello {{ #{required_vars.first} }}"
        assert @template_text.valid?, 'Template should be valid with required variables'
      else
        @template_text.body = 'Hello {{ name }}'
        assert @template_text.valid?, 'Template should remain valid when no required variables are configured'
      end
    end

    test 'validate_variables_in_body rejects multiple unauthorized variables' do
      @template_text.body = 'Hello {{ name }}, bad1: {{ bad_var_1 }}, bad2: {{ bad_var_2 }}'

      assert_not @template_text.valid?, 'Template should be invalid'
      error_message = @template_text.errors[:body].first
      assert_includes error_message, 'bad_var_1'
      assert_includes error_message, 'bad_var_2'
    end
  end
end
