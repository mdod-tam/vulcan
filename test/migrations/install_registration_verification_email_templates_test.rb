# frozen_string_literal: true

require 'test_helper'
require_relative '../../db/migrate/20261203154000_install_registration_verification_email_templates'
require_relative '../../db/migrate/20261209120000_convert_email_templates_to_liquid'

class InstallRegistrationVerificationEmailTemplatesTest < ActiveSupport::TestCase
  test 'release installation renders both signup locales and preserves an existing customized row' do
    name = 'registration_email_verification'
    templates = EmailTemplate.where(name: name, format: :text).order(:locale)
    seed_bodies = templates.pluck(:locale, :body).to_h
    templates.destroy_all

    migration = InstallRegistrationVerificationEmailTemplates.new
    assert_difference -> { templates.count }, 2 do
      migration.up
      ConvertEmailTemplatesToLiquid.new.up
    end
    assert_equal %w[en es], templates.pluck(:locale)
    assert_equal seed_bodies, templates.pluck(:locale, :body).to_h
    verification_url = 'https://mat.example.test/registration_verifications/proof/edit'
    deadline = '11:00 AM EST'
    templates.reload.each do |template|
      assert_equal %w[verification_url expires_at], template.required_variables
      subject, body = template.render(verification_url: verification_url, expires_at: deadline)
      assert_predicate subject, :present?
      assert_includes body, verification_url
      assert_includes body, deadline
    end

    fields = %w[locale subject description body variables version syntax enabled]
    spanish = templates.find_by!(locale: 'es')
    initial_spanish = spanish.attributes.slice(*fields)

    english = templates.find_by!(locale: 'en')
    english.update!(body: "#{english.body}\nAdministrator closing.")
    english.email_control_write = true
    english.update!(enabled: false, delivery_generation: 2)
    edited = english.reload.attributes
    spanish.destroy!

    2.times do
      migration.up
      ConvertEmailTemplatesToLiquid.new.up
    end

    assert_equal edited, english.reload.attributes
    assert_equal initial_spanish, templates.find_by!(locale: 'es').attributes.slice(*fields)
    assert_equal %w[en es], templates.reload.pluck(:locale)
  end
end
