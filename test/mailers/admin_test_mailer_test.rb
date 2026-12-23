# frozen_string_literal: true

require 'test_helper'

class AdminTestMailerTest < ActionMailer::TestCase
  setup do
    @admin = create(:admin)
    @template_name = 'application_notifications_account_created'
    @subject = 'Test Email Subject'
    @body = 'This is a test email body for template testing.'
  end

  test 'test_email with text format' do
    params = {
      user: @admin,
      recipient_email: @admin.email,
      template_name: @template_name,
      subject: @subject,
      body: @body,
      format: 'text'
    }

    email = nil
    assert_emails 1 do
      email = AdminTestMailer.with(params).test_email
      email.deliver_now
    end

    assert_equal ['no_reply@mdmat.org'], email.from
    assert_equal [@admin.email], email.to
    assert_equal "[TEST] #{@subject} (Template: #{@template_name})", email.subject

    assert_equal @body.to_s, email.body.to_s.strip
  end

  test 'test_email respects custom recipient_email' do
    custom_email = 'test.recipient@example.com'

    params = {
      user: @admin,
      recipient_email: custom_email,
      template_name: @template_name,
      subject: @subject,
      body: @body,
      format: 'text'
    }

    email = nil
    assert_emails 1 do
      email = AdminTestMailer.with(params).test_email
      email.deliver_now
    end

    assert_equal [custom_email], email.to
  end

  test 'test_email falls back to user email if recipient_email is nil' do
    params = {
      user: @admin,
      recipient_email: nil,
      template_name: @template_name,
      subject: @subject,
      body: @body,
      format: 'text'
    }

    email = nil
    assert_emails 1 do
      email = AdminTestMailer.with(params).test_email
      email.deliver_now
    end

    assert_equal [@admin.email], email.to
  end

  test 'test sends preserve step numbers and sanitize the supplied HTML string' do
    fragment = <<~HTML
      <ol start="3"><li>Third</li><li value="5" onclick="unexpected()">Fifth</li></ol>
      <a href="https://example.test/review">Review</a>
      <a href="javascript:unexpected()">Unsafe</a>
    HTML
    params = { user: @admin, template_name: @template_name, subject: @subject, body: @body, html: fragment, locale: 'en' }
    email = AdminTestMailer.with(params).test_email
    doc = Nokogiri::HTML5(email.html_part.decoded)
    assert_equal '3', doc.at_css('ol')['start']
    assert_equal '5', doc.at_css('li:last-child')['value']
    assert_empty doc.css('[onclick]')
    assert_equal ['https://example.test/review'], doc.css('a[href]').pluck('href')
  end

  test 'unstructured test email without link variables remains plain text' do
    params = {
      user: @admin,
      template_name: @template_name,
      subject: @subject,
      body: @body,
      format: 'text'
    }

    email = AdminTestMailer.with(params).test_email

    assert_includes email.content_type, 'text/plain'
  end
end
