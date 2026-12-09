# frozen_string_literal: true

require 'application_system_test_case'

module Admin
  class PostalTemplatePreviewsTest < ApplicationSystemTestCase
    test 'staff see the body source in the editor and can download the localized samples' do
      names = [Letters::PostalBody::CERTIFICATION_REMINDER, Letters::PostalBody::TRAINING_COMPLETION]
      load_seeded_email_templates(*names)
      system_test_sign_in(create(:admin), bypass_mfa_enrollment: true)

      reminder = EmailTemplate.find_by!(name: names.first, format: :text, locale: 'en')
      visit edit_admin_email_template_path(reminder)
      within 'section[aria-labelledby=postal-letter-en]' do
        assert_text 'The mailed reminder uses system-managed instructions.'
        assert_link 'Download sample postal PDF (EN)'
      end
      take_screenshot('postal-certification-editor', html: true)
      assert_includes sample_text('en', 'certification'), 'Mail a copy of the completed form'

      training = EmailTemplate.find_by!(name: names.last, format: :text, locale: 'es')
      page.current_window.resize_to(390, 812)
      visit edit_admin_email_template_path(training)
      panel = find('section[aria-labelledby=postal-letter-es]', text: /the trainer’s shared summary/)
      panel.scroll_to(:top)
      assert_no_horizontal_overflow
      take_screenshot('postal-training-editor-spanish-narrow', html: true)
      assert_includes sample_text('es', 'training'), 'Resumen de la sesión'
    ensure
      page.current_window.resize_to(1200, 800)
    end

    private

    def sample_text(locale, variant)
      link = find_link("Download sample postal PDF (#{locale.upcase})")
      result = page.evaluate_async_script(<<~JS, link[:href])
        const callback = arguments[arguments.length - 1];
        fetch(arguments[0], { credentials: "same-origin" }).then(async response => {
          const reader = new FileReader();
          reader.onload = () => callback({
            status: response.status,
            contentType: response.headers.get("Content-Type"),
            data: reader.result.split(",")[1]
          });
          reader.onerror = () => callback({ error: reader.error.name });
          reader.readAsDataURL(await response.blob());
        }).catch(error => callback({ error: error.name }));
      JS

      assert_equal 200, result.fetch('status')
      assert_equal 'application/pdf', result.fetch('contentType')
      pdf = Base64.strict_decode64(result.fetch('data'))
      label = "sample-postal-letter-#{variant}-#{locale}"
      path = Rails.root.join("tmp/capybara/1_#{label}.pdf")
      path.dirname.mkpath
      path.binwrite(pdf)
      path.sub_ext('.json').write(JSON.pretty_generate(generated_at: Time.current.iso8601, test_class: self.class.name, test_name: name,
                                                       label: label, artifact_usable_for_llm_qa: true, unusable_reasons: [], pdf_path: path.to_s))
      PDF::Reader.new(StringIO.new(pdf)).pages.map(&:text).join("\n")
    end
  end
end
