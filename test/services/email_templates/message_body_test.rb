# frozen_string_literal: true

require 'test_helper'

module EmailTemplates
  class MessageBodyTest < ActiveSupport::TestCase
    test 'the catalog has no decorative dividers and renders without exposing heading markers' do
      names = Catalog.files.map { |path| path.basename('.rb').to_s.delete_suffix('_es') }.uniq
      load_seeded_email_templates(*names)
      templates = EmailTemplate.where(name: names, format: :text)
      assert_equal Catalog.files.size, templates.count
      templates.each do |template|
        context = "#{template.name} (#{template.locale})"
        assert_no_match(/^[ \t]*([=*_~-])\1+[ \t]*$/, template.body, context)
        sample = SampleData.for_template(template)
        _subject, text, html = template.render_email(**sample)
        [text, Nokogiri::HTML5.fragment(html.to_s).text].each do |output|
          assert_no_match(/^(?:[ \t]*([=*_~-])\1+[ \t]*|\#{1,2} .+|! ATTENTION REQUIRED)$/, output, context)
        end
        next unless template.body.include?('## ')

        doc = Nokogiri::HTML5.fragment(html)
        assert_equal 1, doc.css('h1').length, context
        assert_equal template.body.lines.count { |line| line.start_with?('## ') }, doc.css('h2').length, context
      end
    end

    test 'step numbers and bullet items stay in reading order in both languages' do
      name = 'application_notifications_disability_certification_not_provided'
      load_seeded_email_templates(name, 'email_header_text', 'email_footer_text')
      %w[en es].each do |locale|
        template = EmailTemplate.find_by!(name: name, locale: locale)
        _subject, text, html = template.render_email(**SampleData.for_template(template))
        doc = Nokogiri::HTML5.fragment(html)
        assert_equal 1, doc.css('ol').length
        assert_equal 3, doc.css('ol > li').length
        assert_empty doc.css('ol[start], ol > li[value]')
        assert_equal 2, doc.css('ol > li:nth-child(2) > ul > li').length
        assert_equal %w[1 2 3], text.scan(/^(\d+)\. /).flatten
        assert_includes text, doc.at_css('h2').text
      end
    end

    test 'ordered steps keep deliberate starting numbers and gaps' do
      template = build(:email_template, :text, subject: 'Steps', body: "4. Start\n6. Skip\n7. Finish", variables: { 'required' => [] })
      _subject, text, html = template.render_email
      doc = Nokogiri::HTML5.fragment(html)
      assert_equal template.body, text
      assert_equal '4', doc.at_css('ol')['start']
      assert_equal [nil, '6', nil], doc.css('li').pluck('value')
    end

    test 'previews resolve localized headers and footers and optional links' do
      load_seeded_email_templates('application_notifications_proof_requested', 'email_header_text', 'email_footer_text',
                                  'vendor_notifications_w9_rejected')
      proof = EmailTemplate.find_by!(name: 'application_notifications_proof_requested', locale: 'es')
      subject, text, html = proof.render_email(**SampleData.for_template(proof))
      assert_equal subject, Nokogiri::HTML5.fragment(html).at_css('h1').text
      assert_includes text, 'Este es un mensaje automático'
      assert_not_includes text, '{{'

      vendor = EmailTemplate.find_by!(name: 'vendor_notifications_w9_rejected', locale: 'en')
      vendor.body += "\n{{ vendor_portal_url }}"
      sample = SampleData.for_template(vendor)
      doc = Nokogiri::HTML5.fragment(vendor.render_email(**sample).last)
      assert_equal sample.fetch('vendor_portal_url'), doc.css('a').find { |link| link.text == 'Open the vendor portal' }['href']
    end

    test 'a link can include an interpolated query value and a fragment' do
      template = EmailTemplate.new(name: 'example', format: :text, locale: 'en', subject: 'Reminder',
                                   body: '{{ admin_dashboard_url }}?id={{ id }}&filter=proofs#queue',
                                   variables: { 'required' => %w[id admin_dashboard_url] })
      _subject, text, html = template.render_email(id: 13, admin_dashboard_url: 'https://example.com/applications')
      assert_equal 'https://example.com/applications?id=13&filter=proofs#queue', text
      assert_equal text, Nokogiri::HTML5.fragment(html).at_css('a')['href']
    end

    test 'only an explicit dashboard query or fragment extends a navigation link' do
      url = 'https://example.com/admin/applications'
      body = 'View {{ admin_dashboard_url }}? See {{ admin_dashboard_url }}#queue. Or ({{ admin_dashboard_url }}?filter=pending,late&open#queue).'
      template = build(:email_template, :text, subject: 'Review', body: body, variables: { 'required' => %w[admin_dashboard_url] })
      _subject, text, html = template.render_email(admin_dashboard_url: url)
      doc = Nokogiri::HTML5.fragment(html)
      assert_equal [url, "#{url}#queue", "#{url}?filter=pending,late&open#queue"], doc.css('a').pluck('href')
      assert_equal 'View Review pending applications? See Review pending applications. Or (Review pending applications).', doc.text
      assert_equal body.gsub('{{ admin_dashboard_url }}', url), text
    end

    test 'generated instructions never link a prefix of another destination' do
      url = 'https://example.com/upload'
      html = InlineLinks.render("#{url}?other=1 #{url}#extra #{url}", { secure_upload_url: url }, locale: 'en')
      assert_equal [url], Nokogiri::HTML5.fragment(html).css('a').pluck('href')
    end

    test 'the template owns the structure and the complete link, including its query and fragment' do
      template = EmailTemplate.new(name: 'example', format: :text, locale: 'en', subject: 'Reminder',
                                   body: "## Next steps\n\n{{ note }}\n\n{{ admin_dashboard_url }}?filter=proofs_needing_review#queue",
                                   variables: { 'required' => %w[note admin_dashboard_url] })
      url = 'https://example.com/admin/applications'
      note = "## Literal\n---\n<script>content</script> #{url}/other"
      _subject, text, html = template.render_email(note: note, admin_dashboard_url: url)
      doc = Nokogiri::HTML5.fragment(html)
      assert_equal ['Next steps'], doc.css('h2').map(&:text)
      assert_empty doc.css('script')
      assert_includes doc.text, "#{url}/other"
      assert_includes doc.text, '## Literal'
      assert_includes text, note
      assert_equal ["#{url}?filter=proofs_needing_review#queue"], doc.css('a').pluck('href')
      assert_equal doc.at_css('a')['href'], text.lines.last
    end
  end
end
