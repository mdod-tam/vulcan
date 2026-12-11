# frozen_string_literal: true

require_relative 'email_template_migration_helpers'

class AddLinkToTrainerAssignmentTemplates < ActiveRecord::Migration[8.1]
  include EmailTemplateMigrationHelpers

  TEMPLATE_NAME = 'training_session_notifications_trainer_assigned'
  VARIABLE = 'training_assignment_url'
  LABELS = { 'en' => 'Open training assignment:', 'es' => 'Abrir la asignación de capacitación:' }.freeze

  def up
    update_templates do |template, variables|
      next if variables.fetch('required', []).include?(VARIABLE)

      header = "#{placeholder(template, 'header_text')}\n\n"
      link = link_block(template)
      body = template.body
      body = body.start_with?(header) ? "#{header}#{link}#{body.delete_prefix(header)}" : "#{link}#{body}"
      [body, variables.merge('required' => variables.fetch('required', []) + [VARIABLE])]
    end
  end

  def down
    update_templates do |template, variables|
      next unless variables.fetch('required', []).include?(VARIABLE)

      body = template.body.sub(link_block(template), '')
      if body == template.body || [template.subject, body].any? { |text| text.include?(VARIABLE) }
        raise ActiveRecord::IrreversibleMigration, 'The training assignment link has been edited.'
      end

      [body, variables.merge('required' => variables.fetch('required') - [VARIABLE])]
    end
  end

  private

  def update_templates
    Record.where(name: TEMPLATE_NAME, format: TEXT_EMAIL_FORMAT, locale: LABELS.keys).find_each do |template|
      variables = template.variables || {}
      body, updated_variables = yield(template, variables)
      next unless body

      template.update_columns(body: body, variables: updated_variables, version: template.version + 1, updated_at: Time.current)
    end
  end

  def link_block(template)
    "#{LABELS.fetch(template.locale)}\n#{placeholder(template, VARIABLE)}\n\n"
  end

  def placeholder(template, variable)
    template.syntax == 1 ? "{{ #{variable} }}" : "%<#{variable}>s"
  end
end
