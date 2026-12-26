# frozen_string_literal: true

require 'test_helper'

module EmailTemplates
  class AccessibleCopyTest < ActiveSupport::TestCase
    test 'a failed audit rolls back the template update' do
      load_seeded_email_templates('email_footer_text')
      template = EmailTemplate.find_by!(name: 'email_footer_text', locale: 'en')
      template.update!(body: "--\n#{template.body}")
      original = template.attributes
      actor = create(:admin)
      AuditEventService.stubs(:log).returns(nil)
      error = assert_raises(RuntimeError) { AccessibleCopy.apply!(actor:) }
      assert_match(/not audited/, error.message)
      assert_equal original, template.reload.attributes
    end

    test 'upgraded English and Spanish certification steps resume after a blank line' do
      name = 'application_notifications_disability_certification_not_provided'
      load_seeded_email_templates(name, 'email_header_text', 'email_footer_text')
      templates = EmailTemplate.where(name: name).order(:locale).to_a
      assert_equal %w[en es], templates.map(&:locale)
      templates.each do |template|
        previous = template.body.sub(/^## (Next steps|Próximos pasos)$/) { "#{Regexp.last_match(1).upcase}:" }.sub("\n3. ", "\n\n3. ")
        template.update!(body: previous)
      end

      assert_equal 2, AccessibleCopy.apply!(actor: create(:admin))
      templates.each do |template|
        template.reload
        _subject, text, html = template.render_email(**SampleData.for_template(template))
        doc = Nokogiri::HTML5.fragment(html)
        assert_equal %w[1 2 3], text.scan(/^(\d+)\. /).flatten
        lists = doc.css('ol')
        assert_equal [nil, '3'], lists.pluck('start')
        counts = lists.map { |list| list.xpath('./li').size }
        assert_equal [2, 1], counts
        assert_equal 2, doc.css('ol > li:nth-child(2) > ul > li').length
        assert_equal text[/^3\. (.*)$/, 1], doc.at_css('ol[start="3"] > li').text
      end
    end

    test 'updates only known formatting, preserves custom content and locale flags, and audits once' do
      actor = create(:admin)
      name = AccessibleCopy::REMINDER
      load_seeded_email_templates(name, 'email_footer_text')
      template = EmailTemplate.find_by!(name: name)
      original = "Staff instructions: A=B---C\n#{'=' * 50}\n! ATTENTION REQUIRED\n#{'=' * 50}\n#{template.body}"
      template.update!(body: original, subject: 'Staff subject', updated_by: actor)
      footer = EmailTemplate.find_by!(name: 'email_footer_text', locale: 'es')
      footer.update!(body: "--\n#{footer.body}Texto personalizado")
      flags = EmailTemplate.where(name: 'email_footer_text').pluck(:id, :locale_needs_sync).to_h
      version = template.version

      assert_equal 2, AccessibleCopy.apply!(actor: actor)
      assert_equal 0, AccessibleCopy.apply!(actor: actor)
      assert_equal version + 1, template.reload.version
      assert_equal original, template.previous_body
      assert_equal 'Staff subject', template.subject
      assert_includes template.body, 'Staff instructions: A=B---C'
      assert_no_match(/===|! ATTENTION REQUIRED/, template.body)
      assert_not footer.reload.body.start_with?('--')
      assert_includes footer.body, 'Texto personalizado'
      assert_equal flags, EmailTemplate.where(name: 'email_footer_text').pluck(:id, :locale_needs_sync).to_h
      assert_equal 1, Event.where(auditable: template, user: actor, action: 'email_template_updated').count
    end
  end
end
