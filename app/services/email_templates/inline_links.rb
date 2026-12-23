# frozen_string_literal: true

module EmailTemplates
  # Only destinations supplied by the application get links. Editable prose, names and
  # rejection reasons are text, never HTML or a source of link labels.
  class InlineLinks
    W9_FORM = 'https://www.irs.gov/pub/irs-pdf/fw9.pdf'
    URL_KEYS = %i[admin_dashboard_url admin_application_url verification_url confirmation_url reset_url sign_in_url
                  evaluators_evaluation_url training_assignment_url report_url vendor_portal_url secure_url
                  secure_upload_url download_form_url dashboard_url new_application_url website_url program_website_url].freeze

    # Only dashboard navigation accepts template-authored filters and fragments.
    # All other destinations, including signed and single-use URLs, are complete.
    DASHBOARDS = %w[admin_dashboard_url dashboard_url vendor_portal_url].freeze

    def self.dashboard_suffix(source, output_pattern)
      return unless source.match?(/\A(?:\?[\w.\[\]-]+=|#)/)

      # A period or comma inside a filter belongs to its value. Sentence
      # punctuation after the final URL component stays in the prose.
      part = %r{(?:#{output_pattern}|[[:alnum:]_~%+/\[\]@&=$*#-])}
      source[/\A[?#]#{part}+(?:[.,:;!?()]+#{part}+)*/]
    end

    def self.upload_key(variables)
      return :w9_upload_url if variables.key?(:w9_resubmission_instructions)
      return :certification_upload_url if variables.key?(:certification_submission_instructions) || variables.key?(:certification_resubmission_instructions)

      :secure_upload_url
    end

    def self.destinations(variables)
      variables = variables.symbolize_keys
      urls = variables.slice(*URL_KEYS)
      urls[upload_key(variables)] = urls.delete(:secure_upload_url)
      urls.delete(:website_url)
      urls[:program_website_url] = ProgramContact.website_url
      urls[:w9_form] = W9_FORM
      urls
    end

    def self.render(text, links, locale:)
      new(locale).render(text, links)
    end

    def initialize(locale)
      @locale = locale
      @helpers = ApplicationController.helpers
    end

    attr_reader :linked

    def label(key)
      I18n.t!("inline_links.#{key}", locale: @locale)
    end

    def anchor(key, url)
      return String.new(url) unless WebUrlValidator.safe?(url)

      @linked = true
      @helpers.link_to(label(key), url)
    end

    def render(text, links)
      # Generated instructions and footers put each destination in its own
      # whitespace-delimited field. Never link only the prefix of a field.
      labels = links.compact_blank.invert
      parts = String.new(text).split(/(\s+)/).map do |field|
        key = labels[field]
        key ? anchor(key, field) : field
      end
      @helpers.safe_join(parts)
    end
  end
end
