# frozen_string_literal: true

require_relative 'email_template_migration_helpers'

class ConvertEmailTemplatesToLiquid < ActiveRecord::Migration[8.1]
  LIQUID_SYNTAX = 1
  LEGACY_PLACEHOLDER_PATTERN = /%\{([a-zA-Z_]\w*)\}|%<([a-zA-Z_]\w*)>s?/

  def up
    change_column_default :email_templates, :syntax, from: 0, to: LIQUID_SYNTAX

    EmailTemplateMigrationHelpers::Record.find_each do |template|
      subject = convert_placeholders(template.subject)
      body = convert_placeholders(template.body)
      content_changed = subject != template.subject || body != template.body
      syntax_changed = template[:syntax] != LIQUID_SYNTAX
      next unless content_changed || syntax_changed

      updates = {
        syntax: LIQUID_SYNTAX,
        updated_at: Time.current
      }
      if content_changed
        updates[:subject] = subject
        updates[:body] = body
      end

      template.update_columns(updates)
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration, 'Converted templates may have been edited using Liquid syntax.'
  end

  private

  def convert_placeholders(text)
    return if text.nil?

    text.gsub(LEGACY_PLACEHOLDER_PATTERN) do
      variable = Regexp.last_match(1) || Regexp.last_match(2)
      "{{ #{variable} }}"
    end
  end
end
