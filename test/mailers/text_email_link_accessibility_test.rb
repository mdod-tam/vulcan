# frozen_string_literal: true

require 'test_helper'

class TextEmailLinkAccessibilityTest < ActiveSupport::TestCase
  URL_TOKEN_PATTERN = %r{
    https?://\S+ |
    %\{[a-z_]*(?:url|link)\} |
    %<[a-z_]*(?:url|link)>s |
    \{\{\s*[\w.]*(?:url|link)\s*\}\}
  }x

  AMBIGUOUS_LINK_TEXT_PATTERN = /
    \bclick\b |
    \bhere\b |
    link\s+below |
    below\s+to |
    haga\s+clic |
    hacer\s+clic |
    aqu[ií] |
    a\s+continuaci[oó]n
  /ix

  TEMPLATE_NAMES = %w[
    application_notifications_account_created
    application_notifications_proof_rejected
    application_notifications_proof_needs_review_reminder
    application_notifications_proof_requested
    application_notifications_provider_info_requested
    application_notifications_security_key_recovery_approved
    application_notifications_training_requested
    email_footer_text
    evaluator_mailer_new_evaluation_assigned
    certifying_professional_certification_rejected
    certifying_professional_request_certification
    training_session_notifications_trainer_assigned
    user_mailer_email_verification
    user_mailer_password_reset
    vendor_notifications_w9_rejected
    vendor_notifications_w9_expired
    vendor_notifications_w9_expiring_soon
  ].freeze

  ENGLISH_ONLY_STAFF_TEMPLATE_NAMES = %w[
    application_notifications_proof_needs_review_reminder
    evaluator_mailer_new_evaluation_assigned
  ].freeze

  CONSTITUENT_FACING_TEMPLATE_NAMES = %w[
    application_notifications_account_created
    application_notifications_application_submitted
    application_notifications_income_threshold_exceeded
    application_notifications_max_rejections_reached
    application_notifications_disability_certification_not_provided
    application_notifications_proof_approved
    application_notifications_proof_received
    application_notifications_proof_rejected
    application_notifications_proof_requested
    application_notifications_provider_info_requested
    application_notifications_registration_confirmation
    application_notifications_security_key_recovery_approved
    evaluator_mailer_evaluation_submission_confirmation
    training_session_notifications_training_cancelled
    training_session_notifications_training_completed
    training_session_notifications_training_no_show
    training_session_notifications_training_rescheduled
    training_session_notifications_training_scheduled
    user_mailer_email_verification
    user_mailer_password_reset
    voucher_notifications_voucher_assigned
    voucher_notifications_voucher_expired
    voucher_notifications_voucher_expiring_soon
    voucher_notifications_voucher_redeemed
  ].freeze

  # Templates whose mailers resolve locale from non-admin recipients, including mixed admin/trainer notices.
  # When adding new recipient-localized templates, register the name here and keep _es seeds.
  RECIPIENT_LOCALIZED_EMAIL_TEMPLATE_NAMES = %w[
    application_notifications_training_requested
    certifying_professional_certification_approved
    certifying_professional_certification_rejected
    certifying_professional_request_certification
    training_session_notifications_trainer_assigned
    vendor_notifications_w9_approved
    vendor_notifications_w9_expired
    vendor_notifications_w9_expiring_soon
    vendor_notifications_w9_rejected
  ].freeze

  # Locale keys used for plain-text email/SMS bodies that embed URLs via I18n.
  # When adding new locale-generated copy with URLs, register the dotted path here.
  LOCALE_SNIPPET_PATHS = [
    %w[application_notifications provider_info_requested email_instructions],
    %w[application_notifications proof_requested submission_options online],
    %w[application_notifications proof_rejected resubmission_options online],
    %w[vendor_notifications w9_rejected secure_upload_instructions],
    %w[vendor_notifications w9_rejected vendor_portal_instructions],
    %w[vendor_notifications w9_upload_requested body],
    %w[secure_provider_info_forms sms message],
    %w[secure_proof_forms sms message],
    %w[passwords account_access_sms message],
    %w[document_signing disability_certification_request body],
    %w[certifying_professional_mailer certification_submission_instructions form_and_return],
    %w[certifying_professional_mailer certification_submission_instructions secure_upload],
    %w[certifying_professional_mailer certification_resubmission_instructions secure],
    %w[certifying_professional_mailer certification_resubmission_instructions fax]
  ].freeze

  test 'stored text email template sources label URL-like lines with nearby purpose text' do
    TEMPLATE_NAMES.each do |template_name|
      seed_paths_for(template_name).each do |path|
        assert_accessible_url_lines(path.basename.to_s, template_bodies(path).join("\n"))
      end
    end
  end

  test 'English-only staff email templates exclude Spanish seed data' do
    ENGLISH_ONLY_STAFF_TEMPLATE_NAMES.each do |template_name|
      assert seed_path_for(template_name, 'en').exist?, "Expected English seed for #{template_name}"
      assert_not seed_path_for(template_name, 'es').exist?, "Unexpected Spanish seed for #{template_name}"
    end
  end

  test 'constituent-facing email templates include Spanish seed data' do
    CONSTITUENT_FACING_TEMPLATE_NAMES.each do |template_name|
      assert seed_path_for(template_name, 'en').exist?, "Expected English seed for #{template_name}"
      assert seed_path_for(template_name, 'es').exist?, "Expected Spanish seed for #{template_name}"
    end
  end

  test 'recipient-localized email templates include Spanish seed data' do
    RECIPIENT_LOCALIZED_EMAIL_TEMPLATE_NAMES.each do |template_name|
      assert seed_path_for(template_name, 'en').exist?, "Expected English seed for #{template_name}"
      assert seed_path_for(template_name, 'es').exist?, "Expected Spanish seed for #{template_name}"
    end
  end

  test 'locale-generated text email snippets label URL-like lines with nearby purpose text' do
    %w[en es].each do |locale|
      locale_data = locale_data_for(locale)

      LOCALE_SNIPPET_PATHS.each do |path|
        snippet = locale_data.dig(*path)

        assert snippet.present?, "Expected #{locale}.#{path.join('.')} to be present"
        assert_accessible_url_lines("#{locale}.#{path.join('.')}", snippet)
      end
    end
  end

  test 'seeded text messages with links render descriptive HTML in their supported languages' do
    names = TEMPLATE_NAMES + %w[registration_email_verification contact_change_verification training_session_notifications_training_completed]
    load_seeded_email_templates(*names)
    EmailTemplate.where(name: names, format: :text).find_each do |template|
      sample = EmailTemplates::SampleData.for_template(template)
      email = AccessibleLinkTestMailer.with(template: template, variables: sample).labelled_link
      context = "#{template.name} (#{template.locale})"
      assert_predicate email, :multipart?, context
      html = Nokogiri::HTML5(email.html_part.decoded)
      assert_equal template.locale, html.at_css('html')['lang'], context
      assert_no_match %r{https?://|www\.}, html.at_css('body').text, context
      assert_not_empty html.css('a'), context
      destinations = email.text_part.decoded.scan(%r{https?://[^\s]+})
      assert_equal destinations, html.css('a').pluck('href'), context
      html.css('a').each do |link|
        assert_predicate link.text, :present?, context
        assert_no_match AMBIGUOUS_LINK_TEXT_PATTERN, link.text, context
        assert WebUrlValidator.safe?(link['href']), context
      end
    end
  end

  test 'a saved mixed list keeps the reset link under its step and preserves the next step' do
    load_seeded_email_templates('user_mailer_password_reset')
    template = EmailTemplate.find_by!(name: 'user_mailer_password_reset', locale: 'en')
    template.update!(body: <<~TEXT)
      - Account for {{ user_email }}
        1. Set a new password
           - {{ reset_url }}
        2. Sign in
        - Review your account
    TEXT

    email = UserMailer.with(user: create(:constituent, locale: 'en')).password_reset.message
    url = email.text_part.decoded[%r{https?://\S+}]
    assert_predicate url, :present?
    html = Nokogiri::HTML5(email.html_part.decoded)
    link = html.css('a').sole
    assert link['href'] == url, 'The HTML reset link should match the full plain-text URL'
    assert_equal 'Reset your password', html.at_css('ul > li > ol > li:first-child > ul > li > a').text
    assert_equal 'Sign in', html.at_css('ol > li:nth-child(2)').text
    assert_equal 'Review your account', html.at_css('ol + ul > li').text
  end

  test 'edited footer headings and labelled links survive voucher previews and delivery' do
    name = 'voucher_notifications_voucher_assigned'
    load_seeded_email_templates(name, 'email_header_text', 'email_footer_text')
    voucher = create(:voucher, application: create(:application), issued_at: 6.months.ago)
    { 'en' => ['Contact', 'Maryland Accessible Telecommunications'],
      'es' => ['Contacto', 'Telecomunicaciones Accesibles de Maryland'] }.each do |locale, (heading, label)|
      voucher.application.user.update!(locale: locale)
      footer = EmailTemplate.find_by!(name: 'email_footer_text', locale: locale)
      footer.update!(body: "## #{heading}\n{{ contact_email }}\n({{ website_url }}).")
      template = EmailTemplate.find_by!(name: name, locale: locale)
      preview = template.render_email(**EmailTemplates::SampleData.for_template(template)).last
      email = VoucherNotificationsMailer.with(voucher: voucher).voucher_assigned.message

      assert_includes email.text_part.decoded, "(#{ProgramContact.website_url})."
      [Nokogiri::HTML5.fragment(preview), Nokogiri::HTML5(email.html_part.decoded)].each do |html|
        assert_includes html.css('h2').map(&:text), heading
        link = html.css('a').find { |a| a['href'] == ProgramContact.website_url }
        assert_equal label, link&.text
        assert_includes link.parent.text, "(#{label})."
      end
    end
  end

  test 'only supplied destinations become links and markup in copy stays literal' do
    url = 'https://example.test/proof?locale=en&token=A%2BB'
    body = %(<img src="untrusted"> Update ({{ secure_upload_url }}) & repeat {{ secure_upload_url }}. https://other.example/test)
    email = AccessibleLinkTestMailer.with(body: body, variables: { secure_upload_url: url, reset_url: 'javascript:invalid' }).labelled_link
    html = Nokogiri::HTML5(email.html_part.decoded)
    assert_empty html.css('img, script')
    assert_includes html.at_css('body').text, '<img src="untrusted">'
    assert_equal [url, url], html.css('a').pluck('href')
    assert_equal ['Upload your proof securely'] * 2, html.css('a').map(&:text)
    assert_includes html.at_css('body').text, 'https://other.example/test'
    assert_includes email.text_part.decoded, body.gsub('{{ secure_upload_url }}', url)
  end

  test 'the renderer rejects unsafe destinations even when supplied as link variables' do
    body = 'javascript:invalid'
    html = EmailTemplates::InlineLinks.render(body, { reset_url: body }, locale: :en)
    assert_empty Nokogiri::HTML5.fragment(html).css('a')
  end

  test 'link purpose is in the anchor even when an editor changes the words and layout around it' do
    reset = 'https://example.test/password/edit?token=abc'
    proof = 'https://example.test/secure_proof_form?token=def'
    body = "Account access\n{{ reset_url }}\n\nSupporting documents ({{ secure_upload_url }})"
    email = AccessibleLinkTestMailer.with(body: body, variables: { reset_url: reset, secure_upload_url: proof }).labelled_link
    links = Nokogiri::HTML5(email.html_part.decoded).css('a')
    labelled_links = links.map { |link| [link['href'], link.text] }
    assert_equal [[reset, 'Reset your password'], [proof, 'Upload your proof securely']], labelled_links
    assert_equal "Account access\n#{reset}\n\nSupporting documents (#{proof})", email.text_part.decoded
  end

  test 'punctuation and query-like prose do not extend secure destinations' do
    %i[reset_url verification_url confirmation_url secure_url secure_upload_url].each do |key|
      url = "https://example.test/#{key}?token=A%2BB"
      body = "Use {{ #{key} }}? Or {{ #{key} }}?other=value or {{ #{key} }}#section."
      email = AccessibleLinkTestMailer.with(body: body, variables: { key => url }).labelled_link
      html = Nokogiri::HTML5(email.html_part.decoded)
      assert_equal [url] * 3, html.css('a').pluck('href'), key.to_s
      assert_includes html.at_css('p').text, '?other=value'
      assert_includes html.at_css('p').text, '#section.'
    end
  end

  test 'free-form URL lines without a supplied destination stay plain text' do
    reset_url = 'https://example.test/password/edit?token=abc'
    proof_url = 'https://example.test/secure_proof_form?token=def'
    body = <<~TEXT
      Password reset link:
      #{reset_url}

      1. Secure proof upload link:
         #{proof_url}
    TEXT

    email = AccessibleLinkTestMailer.with(body: body).labelled_link

    assert_not email.multipart?
    assert_includes email.body.decoded, "Password reset link:\n#{reset_url}"
    assert_includes email.body.decoded, "Secure proof upload link:\n   #{proof_url}"
  end

  test 'headings, bullets and numbered instructions have semantic HTML even without links' do
    { '## Next steps' => 'h2', "- One\n- Two" => 'ul > li', "1. One\n2. Two" => 'ol > li' }.each do |body, selector|
      email = AccessibleLinkTestMailer.with(body: body).labelled_link
      assert_equal 'multipart/alternative', email.mime_type, body
      html = Nokogiri::HTML5(email.html_part.decoded)
      assert_not_empty html.css(selector), body
      assert_empty html.css('a'), body
      assert_equal body.delete_prefix('## '), email.text_part.decoded
    end
  end

  test 'an unstructured message without supplied links remains plain text' do
    email = AccessibleLinkTestMailer.with(body: 'No link in this message.').labelled_link

    assert_not email.multipart?
    assert_includes email.content_type, 'text/plain'
    assert_includes email.body.decoded, 'No link in this message.'
  end

  private

  def seed_paths_for(template_name)
    [
      seed_path_for(template_name, 'en'),
      seed_path_for(template_name, 'es')
    ].select(&:exist?)
  end

  def seed_path_for(template_name, locale)
    suffix = locale.to_s == 'en' ? '' : "_#{locale}"
    Rails.root.join('db/seeds/email_templates', "#{template_name}#{suffix}.rb")
  end

  def template_bodies(path)
    path.read.scan(/template\.body\s*=\s*<<~TEXT\n(.*?)^\s*TEXT/m).flatten.tap do |bodies|
      assert bodies.any?, "Expected #{path} to define at least one text template body"
    end
  end

  def locale_data_for(locale)
    YAML.safe_load_file(Rails.root.join('config/locales', "#{locale}.yml")).fetch(locale)
  end

  def assert_accessible_url_lines(source_name, text)
    lines = text.lines.map(&:rstrip)

    lines.each_with_index do |line, index|
      next unless line.match?(URL_TOKEN_PATTERN)

      assert_no_match AMBIGUOUS_LINK_TEXT_PATTERN, line,
                      "Ambiguous link text in #{source_name}: #{line.strip}"

      if bare_url_line?(line)
        label = previous_nonblank_line(lines, index)

        assert label.present?, "URL-like line in #{source_name} needs a purpose label: #{line.strip}"
        assert label.strip.end_with?(':'),
               "URL-like line in #{source_name} should follow a label ending with ':': #{line.strip}"
        assert_no_match AMBIGUOUS_LINK_TEXT_PATTERN, label,
                        "Ambiguous purpose label in #{source_name}: #{label.strip}"
      else
        text_before_url = line.split(URL_TOKEN_PATTERN).first.to_s

        assert text_before_url.include?(':'),
               "Inline URL-like token in #{source_name} needs a specific label before it: #{line.strip}"
      end
    end
  end

  def bare_url_line?(line)
    line.strip.match?(/\A(?:\d+\.\s*)?#{URL_TOKEN_PATTERN}\z/)
  end

  def previous_nonblank_line(lines, index)
    lines[0...index].rfind { |candidate| candidate.strip.present? }
  end
end
