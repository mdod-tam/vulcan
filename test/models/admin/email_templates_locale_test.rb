# frozen_string_literal: true

require 'test_helper'

module Admin
  class EmailTemplatesLocaleTest < ActiveSupport::TestCase
    setup do
      unique_id = SecureRandom.hex(4)
      @template_text = create(
        :email_template, :text,
        name: "locale_template_text_#{unique_id}",
        subject: 'Text Subject',
        body: 'Text Body {{ name }}'
      )
    end

    test 'locale defaults to en' do
      assert_equal 'en', @template_text.locale
    end

    test 'locale lookup prefers the requested locale in the requested format' do
      spanish = create(:email_template, :text, name: @template_text.name, locale: 'es', body: 'Hola {{ name }}')
      create(:email_template, :html, name: @template_text.name, locale: 'es', body: '<p>Hola {{ name }}</p>')

      assert_equal spanish, EmailTemplate.find_with_locale(name: @template_text.name, format: :text, locale: :es)
    end

    test 'locale lookup uses the configured default rather than another format or ambient locale' do
      create(:email_template, :html, name: @template_text.name, locale: 'es', body: '<p>Hola {{ name }}</p>')

      I18n.with_locale(:es) do
        assert_equal @template_text, EmailTemplate.find_with_locale(name: @template_text.name, format: :text, locale: 'es')
      end
    end

    test 'locale lookup returns nil when neither requested nor default template exists' do
      name = "missing_locale_template_#{SecureRandom.hex(4)}"

      assert_nil EmailTemplate.find_with_locale(name: name, format: :text, locale: 'es')
      assert_nil EmailTemplate.find_with_locale(name: name, format: :text, locale: I18n.default_locale)
    end

    test 'name + format + locale must be unique together' do
      duplicate = build(
        :email_template, :text,
        name: @template_text.name,
        body: @template_text.body,
        locale: 'en'
      )
      assert_not duplicate.valid?
      assert duplicate.errors[:name].any?
    end

    test 'same name and format can coexist with different locales' do
      es_template = build(
        :email_template, :text,
        name: @template_text.name,
        body: @template_text.body,
        locale: 'es'
      )
      assert es_template.valid?
    end

    test 'updating body flags counterpart locale as locale_needs_sync' do
      es_template = create(
        :email_template, :text,
        name: @template_text.name,
        body: @template_text.body,
        locale: 'es'
      )

      @template_text.update!(body: 'Updated body {{ name }}.')
      es_template.reload

      assert es_template.locale_needs_sync?
    end

    test 'resolving out-of-sync locale does not flag counterpart' do
      en_template = @template_text
      es_template = create(
        :email_template, :text,
        name: en_template.name,
        body: 'Spanish body {{ name }}',
        locale: 'es',
        locale_needs_sync: true
      )

      es_template.update!(body: 'Updated Spanish body {{ name }}.')
      en_template.reload
      es_template.reload

      assert_not en_template.locale_needs_sync?
      assert_not es_template.locale_needs_sync?
    end

    test 'out-of-sync template can still be turned off through the control writer' do
      @template_text.update_columns(locale_needs_sync: true)

      result = EmailDelivery::ControlWriter.set_template_pair(name: @template_text.name, format: @template_text.format,
                                                              enabled: false, actor: create(:admin), operation_id: 'op-1')

      assert result.changed?
      assert_not @template_text.reload.enabled
    end

    test 'enabled cannot change outside the control writer' do
      assert_raises(ActiveRecord::RecordInvalid) { @template_text.update!(enabled: false) }
    end

    test 'template blocked from saving when locale_needs_sync is true and content is unchanged' do
      @template_text.update_column(:locale_needs_sync, true)
      @template_text.reload
      @template_text.description = 'New description only.'

      assert_not @template_text.valid?
      assert @template_text.errors[:base].any?
    end

    test 'out-of-sync template blocks syntax-only update' do
      @template_text.update_columns(locale_needs_sync: true, subject: 'Plain subject', body: 'Plain body',
                                    variables: { 'required' => [], 'optional' => [] })
      @template_text.reload
      @template_text.syntax = :legacy_percent

      assert_not @template_text.valid?
      assert_includes @template_text.errors[:base].join, 'out of sync'
    end

    test 'locale_out_of_sync? reflects renamed sync flag' do
      @template_text.update_columns(locale_needs_sync: true)
      @template_text.reload

      assert @template_text.locale_out_of_sync?
    end

    test 'render_with_tracking renders hash variables' do
      admin = create(:admin)
      subject, body = @template_text.render_with_tracking({ 'name' => 'Alex' }, admin)

      assert_includes body, 'Alex'
      assert_includes subject, 'Text Subject'
    end
  end
end
