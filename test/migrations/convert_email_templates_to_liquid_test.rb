# frozen_string_literal: true

require 'test_helper'
require_relative '../../db/migrate/20261209120000_convert_email_templates_to_liquid'

class ConvertEmailTemplatesToLiquidTest < ActiveSupport::TestCase
  test 'up converts stored placeholders without changing the content version' do
    template = create(
      :email_template, :text,
      syntax: :legacy_percent,
      subject: 'Hello %<name>s',
      body: 'Hello %{name}',
      version: 3
    )

    ConvertEmailTemplatesToLiquid.new.up

    template.reload
    assert_equal 'liquid', template.syntax
    assert_equal 'Hello {{ name }}', template.subject
    assert_equal 'Hello {{ name }}', template.body
    assert_nil template.previous_subject
    assert_nil template.previous_body
    assert_equal 3, template.version
  end

  test 'down is irreversible' do
    error = assert_raises(ActiveRecord::IrreversibleMigration) do
      ConvertEmailTemplatesToLiquid.new.down
    end

    assert_includes error.message, 'may have been edited using Liquid syntax'
  end
end
