# frozen_string_literal: true

module Letters
  module PostalPreview
    def self.generate(template)
      locale = template.locale
      variables = EmailTemplates::SampleData.for_template(template).symbolize_keys
      variables[:constituent_summary] = I18n.t('letters.pdf.preview.training_summary', locale: locale)
      body = PostalBody.for(template.name, variables: variables, locale: locale)
      TextTemplateToPdfService.new(template_name: template.name, recipient: sample_recipient(locale),
                                   locale: locale, variables: variables, letter_body: body).generate_pdf(large_print: false)
    end

    def self.sample_recipient(locale)
      first_name, last_name = locale == 'es' ? ['Destinatario', 'de ejemplo'] : %w[Sample Recipient]
      User.new(first_name: first_name, last_name: last_name, locale: locale, physical_address_1: '123 Sample Street',
               city: 'Baltimore', state: 'MD', zip_code: '21201')
    end
    private_class_method :sample_recipient
  end
end
