# frozen_string_literal: true

module Admin
  module EmailTemplatesHelper
    LAYOUT_PLACEHOLDER_NAMES = %w[header_text footer_text header_html footer_html].freeze

    def email_body_preview(body, locale)
      return tag.pre(body, lang: locale, class: 'email-body whitespace-pre-wrap text-sm [overflow-wrap:anywhere]') unless body.html_safe?

      tag.div(body, lang: locale, class: 'email-body space-y-3 text-sm [overflow-wrap:anywhere] [&_a]:underline ' \
                                         '[&_h1]:text-xl [&_h1]:font-semibold [&_h2]:text-lg [&_h2]:font-semibold ' \
                                         '[&_ul]:list-disc [&_ol]:list-decimal [&_li]:ms-5')
    end

    def template_locale_label(locale)
      case locale.to_s
      when 'en' then 'English (EN)'
      when 'es' then 'Spanish (ES)'
      else locale.to_s.upcase
      end
    end

    def counterpart_locale(locale)
      locale.to_s == 'en' ? 'es' : 'en'
    end

    def template_last_updated_text(template)
      return 'Last updated: unavailable' unless template&.updated_at

      editor_name = template.updated_by&.full_name.presence || 'System'
      formatted_time = template.updated_at.strftime('%B %d, %Y at %I:%M %p')
      "Last updated (#{template.locale.to_s.upcase}): #{formatted_time} by #{editor_name}"
    end

    def template_sync_status(template)
      template&.locale_needs_sync? ? 'Needs sync' : 'In sync'
    end

    def template_sync_badge_classes(template)
      badge_classes(template&.locale_needs_sync? ? :warning : :success)
    end

    def email_template_audit_target(event)
      name = event.metadata['email_template_name'].presence || event.auditable&.name || 'Removed template'
      format = event.metadata['email_template_format'].presence || event.auditable&.format
      [name, format&.titleize].compact.join(' · ')
    end

    def email_template_audit_action(event)
      return 'Edited' if event.action == 'email_template_updated'

      event.metadata['new_value'] ? 'Turned on' : 'Turned off'
    end

    def email_template_audit_details(event)
      metadata = event.metadata
      return metadata['old_values'].to_h.keys.sort.map(&:upcase).join(', ') if event.action == EmailDelivery::ControlWriter::TEMPLATE_AUDIT_ACTION

      locale = metadata['email_template_locale'].presence || metadata['locale'].presence || event.auditable&.locale
      version = metadata['email_template_version']
      changed_fields = metadata['changes'].to_h.keys.map(&:humanize).join(', ')
      [locale&.upcase, ("v#{version}" if version.present?), changed_fields.presence].compact.join(' · ')
    end

    def template_syntax_label(_template_or_syntax) = 'Liquid'

    def template_syntax_badge_classes(_template) = badge_classes(:info)

    def variable_placeholder_for(_template, variable) = "{{ #{variable} }}"

    def variable_display_label(variable)
      case variable.to_s
      when 'constituent_first_name' then 'Applicant first name'
      when 'user_first_name', 'user.first_name' then 'First name'
      when 'expiration_date_formatted' then 'Expiration date'
      when 'check_number_line' then 'Check number with label'
      else variable.to_s.tr('._', ' ').squish.titleize
      end
    end

    def display_template_body(template)
      template.body.to_s.lines.map { |line| display_template_body_line(line) }.join
    end

    def template_render_error_message(error_or_messages)
      messages = Array(error_or_messages.respond_to?(:message) ? error_or_messages.message : error_or_messages)
                 .map(&:to_s)
                 .uniq
      message = messages.join(', ')

      return message.sub('Use variables from Insert Variable only.', 'Use Insert a variable to add information.') if admin_actionable_template_error?(message)

      return 'Check the inserted variables, then preview again.' if template_placeholder_error?(message)

      'This template could not be previewed. Check the inserted variables and try again.'
    end

    def template_validation_error_messages(messages)
      Array(messages).map { |message| template_validation_error_message(message) }.uniq
    end

    def template_validation_error_message(message)
      cleaned_message = message.to_s.sub(/\A(?:Base|Body|Subject|Syntax) /, '')

      return 'Check the inserted variables, then save again.' if invalid_liquid_syntax_error?(cleaned_message)

      if (match = cleaned_message.match(/\AMust include the required variable (.+) in the subject or body\z/))
        return "Use Insert a variable to add #{variable_display_label(match[1])}."
      end

      cleaned_message.sub('Use variables from Insert Variable only.', 'Use Insert a variable to add information.')
    end

    private

    def display_template_body_line(line)
      placeholder_name = layout_placeholder_line_name(line)
      return line unless placeholder_name

      "[Layout placeholder: #{placeholder_for_line(line)}]\n"
    end

    def layout_placeholder_line_name(line)
      stripped = line.to_s.strip
      legacy_placeholder_name(stripped) || liquid_placeholder_name(stripped)
    end

    def legacy_placeholder_name(stripped)
      name = stripped.match(/\A%[<{]([a-zA-Z_]\w*)[>}]s?\z/)&.captures&.first
      LAYOUT_PLACEHOLDER_NAMES.include?(name) ? name : nil
    end

    def liquid_placeholder_name(stripped)
      name = stripped.match(/\A\{\{-?\s*([a-zA-Z_]\w*(?:\.[a-zA-Z_]\w*)*)\s*-?\}\}\z/)&.captures&.first
      LAYOUT_PLACEHOLDER_NAMES.include?(name) ? name : nil
    end

    def placeholder_for_line(line)
      line.to_s.strip
    end

    def admin_actionable_template_error?(message)
      message.include?('Use variables from Insert Variable only') ||
        message.include?('still has legacy placeholders')
    end

    def template_placeholder_error?(message)
      message.match?(/Liquid|placeholder|syntax|variable|required|render/i)
    end

    def invalid_liquid_syntax_error?(message)
      message.match?(/Invalid Liquid syntax|Liquid syntax error/i)
    end
  end
end
