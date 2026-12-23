# frozen_string_literal: true

require 'test_helper'

module Admin
  class EmailTemplatesControllerTest < ActionDispatch::IntegrationTest
    setup do
      @admin = create(:admin)
      sign_in_for_integration_test(@admin, bypass_mfa_enrollment: true)
    end

    test 'update saves EN only and flags ES as needing sync' do
      en_template = create(:email_template, :text,
                           name: 'dual_locale_update_en_test',
                           locale: 'en',
                           subject: 'EN Subject',
                           body: 'English body {{ name }}',
                           description: 'English description',
                           locale_needs_sync: false)
      es_template = create(:email_template, :text,
                           name: en_template.name,
                           format: en_template.format,
                           locale: 'es',
                           subject: 'ES Subject',
                           body: 'Spanish body {{ name }}',
                           description: 'Spanish description',
                           locale_needs_sync: false)

      patch admin_email_template_path(en_template), headers: default_headers, params: {
        locale: 'en',
        email_template: {
          subject: 'Updated EN Subject',
          body: 'Updated EN body {{ name }}',
          description: 'Updated EN description'
        }
      }

      assert_redirected_to edit_admin_email_template_path(en_template)
      en_template.reload
      es_template.reload

      assert_equal 'Updated EN Subject', en_template.subject
      assert_equal 'ES Subject', es_template.subject
      assert es_template.locale_needs_sync?
    end

    test 'save and mark synced saves the template and clears its sync flag' do
      template = create(:email_template, :text,
                        name: "save_and_mark_synced_#{SecureRandom.hex(4)}",
                        locale: 'en',
                        subject: 'Original subject',
                        body: 'Original body {{ name }}',
                        description: 'Original description',
                        locale_needs_sync: true)

      get edit_admin_email_template_path(template), headers: default_headers

      assert_response :success
      assert_select 'button[name="mark_synced"][value="true"]', text: 'Save and Mark Synced'
      assert_select 'input[type="submit"][value="Save English"] + button[name="mark_synced"][value="true"]'
      assert_not_includes response.body, 'Another locale variant of this template was updated.'

      patch admin_email_template_path(template), headers: default_headers, params: {
        locale: template.locale,
        mark_synced: 'true',
        email_template: {
          subject: 'Updated subject',
          body: 'Updated body {{ name }}',
          description: 'Updated description'
        }
      }

      assert_redirected_to edit_admin_email_template_path(template)
      assert_match 'template updated and marked as synced', flash[:notice]
      template.reload
      assert_equal 'Updated subject', template.subject
      assert_equal 'Updated body {{ name }}', template.body
      assert_equal 'Updated description', template.description
      assert_not template.locale_needs_sync?
    end

    test 'save and mark synced works without content edits' do
      template = create(:email_template, :text,
                        name: "save_unchanged_and_mark_synced_#{SecureRandom.hex(4)}",
                        locale: 'en',
                        locale_needs_sync: true)

      patch admin_email_template_path(template), headers: default_headers, params: {
        locale: template.locale,
        mark_synced: 'true',
        email_template: {
          subject: template.subject,
          body: template.body,
          description: template.description
        }
      }

      assert_redirected_to edit_admin_email_template_path(template)
      assert_not template.reload.locale_needs_sync?
    end

    test 'a failed save and mark synced keeps the template out of sync' do
      template = create(:email_template, :text,
                        name: "invalid_save_and_mark_synced_#{SecureRandom.hex(4)}",
                        locale: 'en',
                        locale_needs_sync: true)

      patch admin_email_template_path(template), headers: default_headers, params: {
        locale: template.locale,
        mark_synced: 'true',
        email_template: { subject: '', body: '', description: '' }
      }

      assert_response :unprocessable_content
      assert template.reload.locale_needs_sync?
      assert_select 'button[name="mark_synced"][value="true"]', text: 'Save and Mark Synced'
    end

    test 'update saves ES only and flags EN as needing sync' do
      en_template = create(:email_template, :text,
                           name: 'dual_locale_update_es_test',
                           locale: 'en',
                           subject: 'EN Subject',
                           body: 'English body {{ name }}',
                           description: 'English description',
                           locale_needs_sync: false)
      es_template = create(:email_template, :text,
                           name: en_template.name,
                           format: en_template.format,
                           locale: 'es',
                           subject: 'ES Subject',
                           body: 'Spanish body {{ name }}',
                           description: 'Spanish description',
                           locale_needs_sync: false)

      patch admin_email_template_path(es_template), headers: default_headers, params: {
        locale: 'es',
        email_template: {
          subject: 'Updated ES Subject',
          body: 'Updated ES body {{ name }}',
          description: 'Updated ES description'
        }
      }

      assert_redirected_to edit_admin_email_template_path(es_template)
      en_template.reload
      es_template.reload

      assert_equal 'EN Subject', en_template.subject
      assert_equal 'Updated ES Subject', es_template.subject
      assert en_template.locale_needs_sync?
    end

    test 'create_counterpart creates missing ES template from EN' do
      en_template = create(:email_template, :text,
                           name: 'create_counterpart_test',
                           locale: 'en',
                           subject: 'EN Subject',
                           body: 'English body {{ name }}',
                           description: 'English description')

      assert_difference -> { EmailTemplate.where(name: en_template.name, format: en_template.format, locale: 'es').count }, +1 do
        post create_counterpart_admin_email_template_path(en_template), headers: default_headers
      end

      assert_redirected_to edit_admin_email_template_path(en_template)

      es_template = EmailTemplate.find_by(name: en_template.name, format: en_template.format, locale: 'es')
      assert_not_nil es_template
      assert_equal en_template.subject, es_template.subject
      assert_equal en_template.body, es_template.body
      assert_equal en_template.description, es_template.description
    end

    test 'create_counterpart copies syntax from source template' do
      en_template = create(:email_template, :text,
                           name: 'create_counterpart_syntax_test',
                           locale: 'en',
                           syntax: :liquid,
                           subject: 'EN {{ name }}',
                           body: 'English body {{ name }}',
                           description: 'English description')

      post create_counterpart_admin_email_template_path(en_template), headers: default_headers

      es_template = EmailTemplate.find_by(name: en_template.name, format: en_template.format, locale: 'es')
      assert_not_nil es_template
      assert_equal 'liquid', es_template.syntax
    end

    test 'create_counterpart returns already exists notice when counterpart exists' do
      en_template = create(:email_template, :text,
                           name: 'create_counterpart_exists_test',
                           locale: 'en',
                           subject: 'EN Subject',
                           body: 'English body {{ name }}')
      create(:email_template, :text,
             name: en_template.name,
             format: en_template.format,
             locale: 'es',
             subject: 'ES Subject',
             body: 'Spanish body {{ name }}')

      assert_no_difference -> { EmailTemplate.where(name: en_template.name, format: en_template.format, locale: 'es').count } do
        post create_counterpart_admin_email_template_path(en_template), headers: default_headers
      end

      assert_redirected_to edit_admin_email_template_path(en_template)
      assert_equal 'ES template already exists.', flash[:notice]
    end

    test 'mark_synced clears locale sync flag' do
      template = create(:email_template, :text,
                        name: "mark_synced_#{SecureRandom.hex(4)}",
                        locale_needs_sync: true)

      patch mark_synced_admin_email_template_path(template), headers: default_headers

      assert_redirected_to admin_email_template_path(template)
      template.reload
      assert_not template.locale_needs_sync?
    end

    test 'toggle_disabled changes enabled state without changing render version' do
      template = create(:email_template, :text, enabled: true)
      original_version = template.version

      patch toggle_disabled_admin_email_template_path(template), headers: default_headers

      assert_redirected_to admin_email_templates_path(anchor: "template-#{template.name}-text".parameterize)
      template.reload
      assert_not template.enabled
      assert_equal original_version, template.version
    end

    test 'toggle off, on, and off within seconds records three audit events' do
      template = create(:email_template, :text, enabled: true)

      3.times { patch toggle_disabled_admin_email_template_path(template), headers: default_headers }

      events = Event.where(action: EmailDelivery::ControlWriter::TEMPLATE_AUDIT_ACTION, auditable: template).order(:id)
      assert_equal([false, true, false], events.map { |event| event.metadata['new_value'] })
      assert_equal 3, events.map { |event| event.metadata['operation_id'] }.uniq.size
    end

    test 'turning a template off turns off English and Spanish together and cancels their pending mail' do
      en, es = template_pair('pair_toggle_test')

      patch toggle_disabled_admin_email_template_path(en), headers: default_headers,
                                                           params: { enabled: false, expected_enabled: true, operation_id: 'op-1' }

      [en, es].each(&:reload)
      assert_not en.enabled
      assert_not es.enabled
      assert_equal [1, 1], [en.delivery_generation, es.delivery_generation]
      assert_match 'pair_toggle_test (EN and ES) is now off', flash[:notice]
    end

    test 'a stale template form does not reverse a newer change' do
      en, es = template_pair('pair_stale_test')
      EmailDelivery::ControlWriter.set_template_pair(name: en.name, format: en.format, enabled: false, actor: @admin,
                                                     operation_id: 'op-1')

      patch toggle_disabled_admin_email_template_path(es), headers: default_headers,
                                                           params: { enabled: false, expected_enabled: true, operation_id: 'op-2' }

      assert_match 'changed', flash[:alert]
      assert_equal 1, en.reload.delivery_generation
    end

    test 'a resubmitted template toggle is applied once' do
      en, = template_pair('pair_retry_test')
      form = { enabled: false, expected_enabled: true, operation_id: 'op-1' }

      2.times { patch toggle_disabled_admin_email_template_path(en), headers: default_headers, params: form }

      assert_equal 1, en.reload.delivery_generation
      assert_equal 1, Event.where(action: EmailDelivery::ControlWriter::TEMPLATE_AUDIT_ACTION, auditable: en).count
    end

    test 'a shared header or footer has no on/off setting' do
      fragment = EmailTemplate.find_by(name: 'email_header_text', locale: 'en') ||
                 create(:email_template, :text, name: 'email_header_text', locale: 'en')

      patch toggle_disabled_admin_email_template_path(fragment), headers: default_headers

      assert_match 'fragment', flash[:alert]
      assert fragment.reload.enabled
    end

    test 'bulk off counts template pairs and skips shared components' do
      template_pair('bulk_pair_one')
      template_pair('bulk_pair_two')
      load_seeded_email_templates('email_header_text')
      fragment = EmailTemplate.find_by!(name: 'email_header_text', format: :text, locale: 'en')

      patch bulk_disable_admin_email_templates_path, headers: default_headers, params: bulk_template_params('bulk-1')

      assert EmailTemplate.deliverable.none?(&:enabled)
      assert fragment.reload.enabled?
      assert_match "Turned off #{EmailTemplate.deliverable.pluck(:name, :format).uniq.size} template groups", flash[:notice]
    end

    test 'all HTML preview surfaces use the same sandboxed document boundary' do
      template = create(:email_template, :html, subject: 'Preview', variables: { required: [], optional: [] },
                                                body: '<style>p { color: #123456; }</style><p id="styled-preview" style="background: #ffeedd;">Allowed text</p><script>window.previewScriptRan = true</script>')

      [admin_email_template_path(template), edit_admin_email_template_path(template),
       new_test_email_admin_email_template_path(template)].each do |path|
        get path, headers: default_headers
        assert_response :success
        assert_select 'iframe.email-preview[src=?]', preview_document_admin_email_template_path(template) do |frames|
          assert_equal path == edit_admin_email_template_path(template) ? 'allow-scripts' : '', frames.first['sandbox']
          assert_equal 'no-referrer', frames.first['referrerpolicy']
          assert frames.first['title'].present?
        end
        assert_select '#styled-preview', count: 0
        assert_not_includes response.headers.fetch('Content-Security-Policy'), "'unsafe-inline'"
      end

      get preview_document_admin_email_template_path(template), headers: default_headers

      assert_response :success
      assert_select '#styled-preview[style]', text: 'Allowed text'
      assert_select 'style', text: 'p { color: #123456; }'
      assert_select 'script', text: 'window.previewScriptRan = true'
      assert_private_preview_policy
      assert_select 'script[nonce]', count: 0
    end

    test 'HTML draft preview renders unsaved content in its document without changing the template' do
      template = create(:email_template, :html, subject: 'Saved', body: '<p>Saved body {{ name }}</p>')
      saved_body = template.body

      get edit_admin_email_template_path(template), headers: default_headers
      assert_select 'iframe#template-preview-en-document[name="template-preview-en-document"][sandbox]'
      assert_select 'input[type="submit"][value="Preview Draft"][formtarget="template-preview-en-document"]'

      assert_no_difference 'Event.count' do
        patch preview_admin_email_template_path(template), headers: default_headers, params: {
          locale: 'en', email_template: { subject: 'Unsaved', body: '<p style="color: #123456;">Draft {{ name }}</p><script>window.previewScriptRan = true</script>' }
        }
      end

      assert_response :success
      assert_select 'title', text: 'Unsaved'
      assert_select 'p', text: 'Subject Preview: Unsaved'
      assert_select 'p[style]', text: 'Draft Sample Name'
      assert_private_preview_policy(draft: true)
      first_nonce = response.headers.fetch('Content-Security-Policy')[/script-src 'nonce-([^']+)'/, 1]
      assert_select 'script[nonce=?]', first_nonce, count: 1
      assert_select 'script:not([nonce])', text: 'window.previewScriptRan = true'
      assert_equal saved_body, template.reload.body
      assert_equal 'Saved', template.subject

      patch preview_admin_email_template_path(template), headers: default_headers, params: {
        locale: 'en', email_template: { subject: 'Unsaved', body: '<p>{{ name }}</p>' }
      }
      assert_response :success
      assert_select 'p', text: 'Subject Preview: Unsaved'
      assert_private_preview_policy(draft: true)
      assert_not_equal first_nonce, response.headers.fetch('Content-Security-Policy')[/script-src 'nonce-([^']+)'/, 1]
      assert_equal saved_body, template.reload.body
    end

    test 'an initial HTML rendering error keeps the named draft frame available for retry' do
      template = create(:email_template, :html)
      EmailTemplate.any_instance.stubs(:render).raises(StandardError, 'Rendering failed')

      get edit_admin_email_template_path(template), headers: default_headers

      assert_response :success
      assert_select 'iframe#template-preview-en-document[name="template-preview-en-document"][sandbox][srcdoc]' do |frames|
        assert_includes frames.first['srcdoc'], 'role="alert"'
        assert_includes frames.first['srcdoc'], 'inserted variables'
      end
      assert_select '#template-preview-en [role="alert"][aria-atomic="true"]', text: /Preview unavailable.*correct the draft/
      assert_select 'input[value="Preview Draft"][formtarget="template-preview-en-document"]'
    end

    test 'preview documents require an administrator and all refusals are non-cacheable' do
      template = create(:email_template, :html)
      sign_out
      reset!
      get preview_document_admin_email_template_path(template)
      assert_redirected_to sign_in_path
      assert_includes response.headers.fetch('Cache-Control'), 'no-store'

      sign_in_for_integration_test(create(:constituent))
      get preview_document_admin_email_template_path(template)
      assert_redirected_to root_path
      assert_includes response.headers.fetch('Cache-Control'), 'no-store'

      sign_in_for_integration_test(@admin, bypass_mfa_enrollment: true)
      get preview_document_admin_email_template_path(create(:email_template, :text))
      assert_response :not_found
      assert_private_preview_policy
      get preview_document_admin_email_template_path(0)
      assert_redirected_to admin_email_templates_path
      assert_includes response.headers.fetch('Cache-Control'), 'no-store'
    end

    test 'certification editor keeps editable email content and downloads the fixed postal instructions' do
      name = Letters::PostalBody::CERTIFICATION_REMINDER
      load_seeded_email_templates(name)
      en = EmailTemplate.find_by!(name: name, format: :text, locale: 'en')
      es = EmailTemplate.find_by!(name: name, format: :text, locale: 'es')
      subject = 'Saved certification subject'
      body = "EDITED EMAIL BODY\n\n#{en.body}"

      patch admin_email_template_path(en), params: { locale: 'en', email_template: { subject: subject, body: body } }

      assert_redirected_to edit_admin_email_template_path(en)
      assert_equal body, en.reload.body
      get edit_admin_email_template_path(en)
      assert_select '#edit-form-title-en', text: /English/
      assert_select 'section[aria-labelledby=postal-letter-en]', text: /The editable body below is for email/
      assert_select 'a[download][href=?]', preview_postal_admin_email_template_path(en), text: 'Download sample postal PDF (EN)'
      assert_select 'a[download][href=?]', preview_postal_admin_email_template_path(es), text: 'Download sample postal PDF (ES)'
      assert_select '#template-preview-en h3', text: 'Draft Email Preview (EN)'
      assert_select '#template-preview-en .email-body', text: /EDITED EMAIL BODY/

      text = sample_postal_pdf_text(en)
      assert_includes text, subject
      assert_includes text, 'Sample Recipient'
      assert_includes text, 'Mail a copy of the completed form'
      assert_includes text, '12345'
      assert_not_includes text, 'EDITED EMAIL BODY'
    end

    test 'training postal preview uses the localized sample summary and print layout' do
      name = Letters::PostalBody::TRAINING_COMPLETION
      load_seeded_email_templates(name)
      template = EmailTemplate.find_by!(name: name, format: :text, locale: 'es')
      template.update!(subject: 'Resumen de capacitación', body: "EDITED TRAINING EMAIL BODY\n\n#{template.body}")

      get edit_admin_email_template_path(template)
      assert_select 'section[aria-labelledby=postal-letter-es]', text: /the trainer’s shared summary/

      text = sample_postal_pdf_text(template)
      assert_includes text, 'Resumen de capacitación'
      assert_includes text, 'Destinatario de ejemplo'
      assert_includes text, 'Resumen de la sesión'
      assert_includes text, 'Practicamos cómo ajustar la configuración del equipo'
      assert_not_includes text, 'EDITED TRAINING EMAIL BODY'
      assert_not_includes text, 'https://example.com'
    end

    test 'postal preview is private and rejects unrelated templates' do
      name = Letters::PostalBody::CERTIFICATION_REMINDER
      load_seeded_email_templates(name)
      template = EmailTemplate.find_by!(name: name, format: :text, locale: 'en')
      sign_out
      reset!

      get preview_postal_admin_email_template_path(template)
      assert_redirected_to sign_in_path
      assert_includes response.headers.fetch('Cache-Control'), 'no-store'

      sign_in_for_integration_test(create(:constituent))
      get preview_postal_admin_email_template_path(template)
      assert_redirected_to root_path
      assert_includes response.headers.fetch('Cache-Control'), 'no-store'

      sign_in_for_integration_test(@admin, bypass_mfa_enrollment: true)
      get preview_postal_admin_email_template_path(create(:email_template, :text))
      assert_response :not_found
      assert_private_preview_policy
    end

    [true, false].each do |enabled|
      test "bulk #{enabled ? 'enable' : 'disable'} rolls back every pair and audit when a later pair fails" do
        template_pair('atomic_bulk_first')
        last, = template_pair('atomic_bulk_last')
        EmailDelivery::ControlWriter.set_all_template_pairs(enabled: !enabled, actor: @admin, **bulk_template_params('bulk-prepare'))
        before_state = EmailTemplate.order(:id).pluck(:id, :enabled, :delivery_generation)
        callback = ->(row) { raise ActiveRecord::RecordInvalid, row if row.id == last.id }
        EmailTemplate.set_callback(:update, :after, callback)

        assert_no_difference('Event.count') do
          assert_no_enqueued_jobs(only: Letters::ReconcilePendingJob) do
            patch(enabled ? bulk_enable_admin_email_templates_path : bulk_disable_admin_email_templates_path,
                  headers: default_headers, params: bulk_template_params('bulk-failure'))
          end
        end

        assert_redirected_to admin_email_templates_path
        assert_equal I18n.t('admin.email_delivery.bulk_failed', locale: :en), flash[:alert]
        assert_equal before_state, EmailTemplate.order(:id).pluck(:id, :enabled, :delivery_generation)
      ensure
        EmailTemplate.skip_callback(:update, :after, callback) if callback
      end
    end

    test 'a retried bulk command cannot reverse a later bulk change' do
      template_pair('bulk_retry')
      first_request = bulk_template_params('bulk-off')
      patch bulk_disable_admin_email_templates_path, headers: default_headers, params: first_request
      patch bulk_enable_admin_email_templates_path, headers: default_headers, params: bulk_template_params('bulk-on')
      before_state = EmailTemplate.order(:id).pluck(:id, :enabled, :delivery_generation)

      assert_no_difference('Event.count') do
        patch bulk_disable_admin_email_templates_path, headers: default_headers, params: first_request
      end

      assert_equal before_state, EmailTemplate.order(:id).pluck(:id, :enabled, :delivery_generation)
      assert_equal 1, Event.where(action: 'email_templates_bulk_disabled').with_metadata(:operation_id, 'bulk-off').count
      assert_match 'That change was already applied', flash[:notice]
    end

    test 'a bulk command cannot override settings changed and then restored since the form loaded' do
      template_pair('bulk_stale')
      stale_request = bulk_template_params('bulk-stale')
      [false, true].each do |enabled|
        EmailDelivery::ControlWriter.set_template_pair(name: 'bulk_stale', format: 'text', enabled: enabled,
                                                       actor: @admin, operation_id: SecureRandom.uuid)
      end
      before_state = EmailTemplate.order(:id).pluck(:id, :enabled, :delivery_generation)

      assert_no_difference('Event.count') do
        assert_no_enqueued_jobs(only: Letters::ReconcilePendingJob) do
          patch bulk_disable_admin_email_templates_path, headers: default_headers, params: stale_request
        end
      end

      assert_equal before_state, EmailTemplate.order(:id).pluck(:id, :enabled, :delivery_generation)
      assert_match 'Template settings changed. Check the counts and try again.', flash[:alert]
    end

    test 'rapid distinct edits each record an audit event and an unchanged resubmit records none' do
      template = create(:email_template, :text, subject: 'Original', body: 'Body {{ name }}')
      edit = lambda do |subject|
        patch admin_email_template_path(template), headers: default_headers, params: {
          locale: template.locale,
          email_template: { subject: subject, body: 'Body {{ name }}', description: template.description }
        }
      end

      edit.call('First')
      edit.call('Second')
      edit.call('Second')

      events = Event.where(action: 'email_template_updated', auditable: template).order(:id)
      assert_equal(%w[First Second], events.map { |event| event.metadata.dig('changes', 'subject', 'to') })
    end

    test 'index shows edits and both template toggle directions in the audit history' do
      en, es = template_pair('template_history_test')

      get admin_email_templates_path
      assert_select '#email-template-audit-history', text: /No email template changes/

      patch admin_email_template_path(es), headers: default_headers, params: {
        locale: 'es', email_template: { subject: 'New subject that stays outside the audit view', body: es.body }
      }
      assert_redirected_to edit_admin_email_template_path(es)

      [false, true].each do |enabled|
        patch toggle_disabled_admin_email_template_path(en), headers: default_headers, params: { enabled: enabled }
        assert_redirected_to admin_email_templates_path(anchor: "template-#{en.name}-text".parameterize)
      end

      get admin_email_template_path(en), headers: default_headers
      get admin_email_templates_path

      assert_select 'a[href="#email-template-audit-history"]', text: 'View audit history'
      rows = css_select('#email-template-audit-history tbody tr')
      assert_equal(['Turned on', 'Turned off', 'Edited'], rows.map { |row| row.css('td')[3].text })
      assert(rows.all? { |row| row.text.include?(@admin.full_name) })
      assert(rows.all? { |row| row.text.include?(en.name) })
      assert_equal 'ES · v2 · Subject', rows.last.css('td').last.text
      assert_not_includes rows.last.text, 'New subject that stays outside the audit view'
    end

    test 'template history pages link back to the audit section' do
      template = create(:email_template, :text)
      21.times do
        AuditEventService.log(action: 'email_template_updated', actor: @admin, auditable: template,
                              metadata: { operation_id: SecureRandom.uuid })
      end

      get admin_email_templates_path

      assert_select '#email-template-audit-history tbody tr', count: 20
      next_page = css_select('#email-template-audit-history a[rel="next"]').sole['href']
      assert_includes next_page, 'audit_page=2#email-template-audit-history'
      get next_page.split('#', 2).first
      assert_select '#email-template-audit-history tbody tr', count: 1
    end

    test 'a failed edit audit rolls back the template and counterpart sync change' do
      en, es = template_pair('template_audit_rollback_test')
      original_subject = en.subject
      AuditEventService.expects(:log).raises(RuntimeError, 'Audit write failed')

      assert_raises(RuntimeError) do
        patch admin_email_template_path(en), headers: default_headers, params: {
          locale: 'en', email_template: { subject: 'Attempted edit', body: en.body }
        }
      end

      assert_equal original_subject, en.reload.subject
      assert_equal 1, en.version
      assert_not es.reload.locale_needs_sync?
    end

    test 'update stores previous content when resolving out-of-sync locale template' do
      en_template = create(:email_template, :text,
                           name: 'out_of_sync_previous_version_test',
                           locale: 'en',
                           subject: 'EN Subject',
                           body: 'English body {{ name }}',
                           description: 'English description',
                           locale_needs_sync: false)
      es_template = create(:email_template, :text,
                           name: en_template.name,
                           format: en_template.format,
                           locale: 'es',
                           subject: 'ES Subject',
                           body: 'Spanish body {{ name }}',
                           description: 'Spanish description',
                           locale_needs_sync: true)

      patch admin_email_template_path(es_template), headers: default_headers, params: {
        locale: 'es',
        email_template: {
          subject: 'Updated ES Subject',
          body: 'Updated ES body {{ name }}',
          description: 'Updated ES description'
        }
      }

      es_template.reload
      assert_equal 'ES Subject', es_template.previous_subject
      assert_equal 'Spanish body {{ name }}', es_template.previous_body
      assert_equal 'Updated ES Subject', es_template.subject
      assert_equal 'Updated ES body {{ name }}', es_template.body
      assert_not es_template.locale_needs_sync?
    end

    test 'show lists previous version without restore history' do
      template = create(:email_template, :text,
                        name: 'previous_version_show_test',
                        subject: 'Original subject',
                        body: 'Original body {{ name }}')
      template.update!(subject: 'Updated subject', body: 'Updated body {{ name }}')

      get admin_email_template_path(template), headers: default_headers

      assert_response :success
      assert_includes response.body, 'Previous Version'
      assert_includes response.body, 'Original subject'
      assert_includes response.body, 'Original body'
      assert_not_includes response.body, 'Restore'
    end

    test 'update ignores submitted syntax because templates are always Liquid' do
      template = create(:email_template, :text,
                        name: 'syntax_update_test',
                        locale: 'en',
                        subject: 'Legacy {{ name }}',
                        body: 'Legacy body {{ name }}',
                        description: 'Legacy description')

      patch admin_email_template_path(template), headers: default_headers, params: {
        locale: 'en',
        email_template: {
          subject: 'Updated {{ name }}',
          body: 'Updated body {{ name }}',
          description: 'Updated description',
          syntax: 'legacy_percent'
        }
      }

      assert_redirected_to edit_admin_email_template_path(template)
      assert_equal 'liquid', template.reload.syntax
    end

    test 'preview renders Liquid draft without persisting changes' do
      template = create(:email_template, :text,
                        name: 'draft_preview_liquid_test',
                        locale: 'en',
                        subject: 'Saved {{ name }}',
                        body: 'Saved body {{ name }}',
                        description: 'Saved description',
                        variables: { 'required' => ['name'], 'optional' => [] })

      assert_no_changes -> { template.reload.attributes.slice('subject', 'body', 'description', 'syntax') } do
        patch preview_admin_email_template_path(template), headers: default_headers.merge('Turbo-Frame' => 'template-preview-en'), params: {
          locale: 'en',
          email_template: {
            subject: 'Draft {{ name }}',
            body: 'Draft body {{ name }}',
            description: 'Draft description',
          }
        }
      end

      assert_response :success
      assert_select 'turbo-frame#template-preview-en'
      assert_select 'turbo-frame#template-preview-en[aria-live="polite"][aria-atomic="true"]'
      assert_select 'turbo-frame#template-preview-en [role="status"]'
      assert_includes response.body, 'Draft Sample Name'
      assert_includes response.body, 'Draft body Sample Name'
      assert_includes response.body, 'Preview uses sample data and does not save changes.'

      original = template.reload.attributes
      assert_no_difference ['EmailTemplate.count', 'Event.count'] do
        patch preview_admin_email_template_path(template), headers: default_headers.merge('Turbo-Frame' => 'template-preview-en'), params: {
          locale: 'es', email_template: { subject: 'Draft {{ name }}', body: 'Draft body {{ name }}' }
        }
        assert_response :unprocessable_content
        assert_select 'turbo-frame#template-preview-en [role="alert"]', text: 'Could not find this locale template for preview.'
        assert_equal original, template.reload.attributes

        sentinel = 'private diagnostic person@example.test token=secret'
        EmailTemplates::SampleData.expects(:for_template).once.raises(StandardError, sentinel)
        patch preview_admin_email_template_path(template), headers: default_headers.merge('Turbo-Frame' => 'template-preview-en'), params: {
          locale: 'en', email_template: { subject: 'Draft {{ name }}', body: 'Draft body {{ name }}' }
        }
        assert_response :unprocessable_content
        assert_select 'turbo-frame#template-preview-en [role="alert"]',
                      text: 'This template could not be previewed. Check the inserted variables and try again.'
        assert_not_includes response.body, sentinel
        assert_not_includes response.body, 'person@example.test'
        assert_equal original, template.reload.attributes
      end
    end

    test 'preview returns friendly placeholder error for invalid Liquid draft' do
      template = create(:email_template, :text,
                        name: 'draft_preview_invalid_liquid_test',
                        locale: 'en',
                        subject: 'Saved {{ name }}',
                        body: 'Saved body {{ name }}',
                        variables: { 'required' => ['name'], 'optional' => [] })

      assert_no_changes -> { template.reload.attributes.slice('subject', 'body', 'syntax') } do
        patch preview_admin_email_template_path(template), headers: default_headers.merge('Turbo-Frame' => 'template-preview-en'), params: {
          locale: 'en',
          email_template: {
            subject: 'Draft {{ name }}',
            body: 'Draft body {{ bad-path }}',
            description: template.description,
          }
        }
      end

      assert_response :unprocessable_content
      assert_select 'turbo-frame#template-preview-en'
      assert_select 'turbo-frame#template-preview-en[aria-live="polite"][aria-atomic="true"]'
      assert_select 'turbo-frame#template-preview-en [role="alert"]'
      assert_includes response.body, 'Use Insert a variable to add information'
      assert_equal 1, response.body.scan('Use Insert a variable to add information').size
      assert_no_match(/Invalid Liquid syntax|Liquid render failed/i, response.body)
    end

    test 'edit renders EN and ES draft previews from prepared locals' do
      template_name = "draft_preview_edit_#{SecureRandom.hex(4)}"
      en_template = create(:email_template, :text,
                           name: template_name,
                           locale: 'en',
                           syntax: :liquid,
                           subject: 'EN {{ name }}',
                           body: 'EN body {{ name }}',
                           variables: { 'required' => ['name'], 'optional' => [] })
      create(:email_template, :text,
             name: template_name,
             format: en_template.format,
             locale: 'es',
             syntax: :liquid,
             subject: 'ES {{ name }}',
             body: 'ES body {{ name }}',
             variables: { 'required' => ['name'], 'optional' => [] })

      get edit_admin_email_template_path(en_template), headers: default_headers

      assert_response :success
      assert_select 'turbo-frame#template-preview-en'
      assert_select 'turbo-frame#template-preview-en[aria-live="polite"][aria-atomic="true"]'
      assert_select 'turbo-frame#template-preview-en [role="status"]'
      assert_select 'turbo-frame#template-preview-es'
      assert_select 'turbo-frame#template-preview-es[aria-live="polite"][aria-atomic="true"]'
      assert_select 'turbo-frame#template-preview-es [role="status"]'
      assert_includes response.body, 'EN Sample Name'
      assert_includes response.body, 'EN body Sample Name'
      assert_includes response.body, 'ES Sample Name'
      assert_includes response.body, 'ES body Sample Name'
    end

    test 'update shows friendly validation error for malformed Liquid syntax' do
      template = create(:email_template, :text,
                        name: 'update_invalid_liquid_copy_test',
                        locale: 'en',
                        subject: 'Saved {{ name }}',
                        body: 'Saved body {{ name }}',
                        variables: { 'required' => ['name'], 'optional' => [] })

      patch admin_email_template_path(template), headers: default_headers, params: {
        locale: 'en',
        email_template: {
          subject: 'Draft {{ name }}',
          body: 'Draft body {{ unclosed',
          description: template.description,
        }
      }

      assert_response :unprocessable_content
      assert_equal 'liquid', template.reload.syntax
      assert_includes response.body, 'Check the inserted variables, then save again.'
      assert_no_match(/Invalid Liquid syntax|Liquid syntax error/i, response.body)
    end

    test 'update ignores invalid syntax params' do
      template = create(:email_template, :text,
                        name: 'update_invalid_syntax_param_test',
                        locale: 'en',
                        subject: 'Saved {{ name }}',
                        body: 'Saved body {{ name }}',
                        variables: { 'required' => ['name'], 'optional' => [] })

      patch admin_email_template_path(template), headers: default_headers, params: {
        locale: 'en',
        email_template: {
          subject: 'Draft {{ name }}',
          body: 'Draft body {{ name }}',
          description: template.description,
          syntax: 'made_up'
        }
      }

      assert_redirected_to edit_admin_email_template_path(template)
      assert_equal 'liquid', template.reload.syntax
      assert_equal 'Draft body {{ name }}', template.body
      assert_no_match(/made_up.*valid syntax|ArgumentError/i, response.body)
    end

    test 'syntax params cannot change the template format or flag its counterpart locale' do
      en_template = create(:email_template, :text,
                           name: 'syntax_only_update_test',
                           locale: 'en',
                           subject: 'Plain subject',
                           body: 'Plain body',
                           previous_subject: 'Earlier subject',
                           previous_body: 'Earlier body',
                           variables: { 'required' => [], 'optional' => [] },
                           locale_needs_sync: false)
      es_template = create(:email_template, :text,
                           name: en_template.name,
                           format: en_template.format,
                           locale: 'es',
                           subject: 'Plain ES subject',
                           body: 'Plain ES body',
                           variables: { 'required' => [], 'optional' => [] },
                           locale_needs_sync: false)
      original_version = en_template.version
      original_previous_subject = en_template.previous_subject
      original_previous_body = en_template.previous_body

      patch admin_email_template_path(en_template), headers: default_headers, params: {
        locale: 'en',
        email_template: {
          subject: en_template.subject,
          body: en_template.body,
          description: en_template.description,
          syntax: 'legacy_percent'
        }
      }

      assert_redirected_to edit_admin_email_template_path(en_template)
      assert_equal 'liquid', en_template.reload.syntax
      assert_equal original_version, en_template.version
      assert_equal original_previous_subject, en_template.previous_subject
      assert_equal original_previous_body, en_template.previous_body
      assert_not es_template.reload.locale_needs_sync?
    end

    test 'edit always uses Liquid placeholders and has no syntax selector' do
      template = create(:email_template, :text, name: "syntax_hidden_#{SecureRandom.hex(4)}")
      html_template = create(:email_template, :html, name: "syntax_html_hidden_#{SecureRandom.hex(4)}")

      [template, html_template].each do |email_template|
        get edit_admin_email_template_path(email_template), headers: default_headers

        assert_response :success
        assert_select 'select[name="email_template[syntax]"]', count: 0
        assert_select 'input[name="email_template[syntax]"]', count: 0
        assert_select 'option[data-variable-name="name"]' do |options|
          assert_equal '{{ name }}', options.first['value']
        end
        assert_select 'details summary', text: 'Advanced template settings', count: 0
      end
    end

    test 'edit renders locale-scoped fields and supports optional Liquid variables' do
      template_name = "dual_locale_ids_#{SecureRandom.hex(4)}"
      en_template = create(:email_template, :text,
                           name: template_name,
                           locale: 'en',
                           syntax: :liquid,
                           subject: 'Hello {{ name }}',
                           body: 'Body {{ name }}',
                           variables: { 'required' => ['name'], 'optional' => ['support_email'] })
      create(:email_template, :text,
             name: template_name,
             format: en_template.format,
             locale: 'es',
             syntax: :liquid,
             subject: 'Hola {{ name }}',
             body: 'Cuerpo {{ name }}',
             variables: { 'required' => ['name'], 'optional' => ['support_email'] })

      get edit_admin_email_template_path(en_template), headers: default_headers

      assert_response :success
      %w[email_template_subject email_template_body email_template_description email_template_syntax locale].each do |legacy_id|
        assert_select "##{legacy_id}", count: 0
      end

      assert_select 'main', count: 1
      %w[en es].each do |locale|
        assert_select "#email-template-subject-#{locale}[role=\"textbox\"][aria-labelledby=\"email-template-subject-#{locale}-label\"]", count: 1
        assert_select "#email-template-body-#{locale}", count: 1
        assert_select "#email-template-description-#{locale}", count: 1
        assert_select "#email-template-syntax-#{locale}", count: 0
        assert_select "#email-template-locale-#{locale}", count: 1
        assert_select "label[for=\"email-template-subject-#{locale}-value\"]", count: 1
        assert_select "label[for=\"email-template-description-#{locale}\"]", count: 1
        assert_select "#insert-detail-help-#{locale}", text: 'Choose a variable to fill in when the email is sent.'
        assert_select "#subject-variable-insert-#{locale} option[data-variable-name='name']", text: 'Name'
        assert_select "#variable-insert-#{locale} option[data-variable-name='name']", text: 'Name'
        assert_select "#variable-insert-#{locale} option[data-variable-name='support_email']" do |options|
          assert_equal '{{ support_email }}', options.first['value']
          assert_not options.first['disabled']
        end
      end
    end

    test 'edit explains the evaluation confirmation outcome contract in both locale panels' do
      en_template = template_pair('evaluator_mailer_evaluation_submission_confirmation').first

      get edit_admin_email_template_path(en_template), headers: default_headers

      assert_response :success
      %w[en es].each do |locale|
        assert_select "#confirmation-outcome-help-#{locale}",
                      text: /outside the catalog.*no suitable product.*Recommendation variables as written/m
        assert_select "#body-editor-#{locale}[aria-describedby~='variable-help-#{locale}']"
      end

      unrelated = template_pair('unrelated_confirmation_help_test').first
      get edit_admin_email_template_path(unrelated), headers: default_headers

      assert_response :success
      assert_select '[id^="confirmation-outcome-help-"]', count: 0
    end

    test 'edit and show headings expose break points for long template names' do
      long_name = "very_long_email_template_name_without_breaks_#{'segment' * 8}"
      template = create(:email_template, :text, name: long_name)

      get edit_admin_email_template_path(template), headers: default_headers

      assert_response :success
      assert_select '#edit-template-title.min-w-0.max-w-full.flex-1[class~="[overflow-wrap:anywhere]"]'
      assert_select '#edit-template-title span[class~="[overflow-wrap:anywhere]"][class~="[word-break:break-word]"]', text: long_name
      assert_select '#edit-template-title[style], #edit-template-title [style]', count: 0

      get admin_email_template_path(template), headers: default_headers

      assert_response :success
      assert_select '#template-title.min-w-0.max-w-full.flex-1[class~="[overflow-wrap:anywhere]"]'
      assert_select '#template-title span[class~="[overflow-wrap:anywhere]"][class~="[word-break:break-word]"]', text: long_name
      assert_select '#template-title[style], #template-title [style]', count: 0
    end

    test 'update saves Liquid templates in HTML format' do
      template = create(:email_template, :html,
                        name: 'syntax_update_html_test',
                        locale: 'en',
                        subject: 'Legacy {{ name }}',
                        body: '<p>Legacy body {{ name }}</p>',
                        description: 'Legacy description')

      patch admin_email_template_path(template), headers: default_headers, params: {
        locale: 'en',
        email_template: {
          subject: 'Updated {{ name }}',
          body: '<p>Updated body {{ name }}</p>',
          description: 'Updated description'
        }
      }

      assert_redirected_to edit_admin_email_template_path(template)
      assert_equal 'liquid', template.reload.syntax
      assert_equal '<p>Updated body {{ name }}</p>', template.body
    end

    test 'show labels layout placeholder lines and keeps normal placeholder lines visible' do
      template = create(:email_template, :text,
                        name: 'liquid_show_placeholder_lines_test',
                        syntax: :liquid,
                        subject: 'Hello {{ confirmation_url }}',
                        body: "{{ header_text }}\n{{ confirmation_url }}\nVisible content",
                        variables: { 'required' => %w[header_text confirmation_url], 'optional' => [] })

      get admin_email_template_path(template), headers: default_headers

      assert_response :success
      assert_select 'section[aria-labelledby="template-body-title"] pre', text: /Layout placeholder: \{\{ header_text \}\}/
      assert_select 'section[aria-labelledby="template-body-title"] pre', text: /\{\{ confirmation_url \}\}/
      assert_select 'section[aria-labelledby="template-body-title"] pre', text: /Visible content/
      assert_includes response.body, 'Liquid templates can use required and optional variables'
      assert_includes response.body, 'Optional variables render as blank when no value is provided'
    end

    test 'preview sample data covers Liquid paths in subject and body' do
      template = create(:email_template, :text,
                        name: 'liquid_preview_paths_test',
                        locale: 'en',
                        syntax: :liquid,
                        subject: 'Hello {{ constituent.first_name }}',
                        body: 'Application {{ application.id }} for {{ constituent.first_name }}',
                        variables: {
                          'required' => ['constituent.first_name', 'application.id'],
                          'optional' => []
                        })

      get new_test_email_admin_email_template_path(template), headers: default_headers

      assert_response :success
      assert_includes response.body, 'Hello Sample Constituent First Name'
      assert_includes response.body, 'Application Sample Application Id'
    end

    test 'preview supports optional variables in Liquid drafts' do
      template = create(:email_template, :text,
                        name: 'liquid_preview_optional_test',
                        locale: 'en',
                        subject: 'Saved {{ name }}',
                        body: 'Saved body {{ name }}',
                        variables: { 'required' => ['name'], 'optional' => ['optional_code'] })

      assert_no_changes -> { template.reload.attributes.slice('subject', 'body', 'syntax') } do
        patch preview_admin_email_template_path(template), headers: default_headers.merge('Turbo-Frame' => 'template-preview-en'), params: {
          locale: 'en',
          email_template: {
            subject: 'Draft {{ name }}',
            body: 'Draft body {{ optional_code }}',
            description: template.description
          }
        }
      end

      assert_response :success
      assert_includes response.body, 'Draft body'
      assert_not_includes response.body, 'Sample Optional Code'
    end

    test 'existing liquid template operational updates work' do
      template = create(:email_template, :text,
                        name: 'liquid_flag_off_operational_update_test',
                        locale: 'en',
                        locale_needs_sync: true,
                        enabled: true,
                        syntax: :liquid,
                        subject: 'Hello {{ name }}',
                        body: 'Body {{ name }}')

      patch mark_synced_admin_email_template_path(template), headers: default_headers

      assert_redirected_to admin_email_template_path(template)
      assert_not template.reload.locale_needs_sync?

      patch toggle_disabled_admin_email_template_path(template), headers: default_headers

      assert_redirected_to admin_email_templates_path(anchor: "template-#{template.name}-text".parameterize)
      assert_not template.reload.enabled?
    end

    test 'bulk_disable handles existing liquid templates' do
      template = create(:email_template, :text,
                        name: 'liquid_flag_off_bulk_disable_test',
                        locale: 'en',
                        enabled: true,
                        syntax: :liquid,
                        subject: 'Hello {{ name }}',
                        body: 'Body {{ name }}')

      patch bulk_disable_admin_email_templates_path, headers: default_headers, params: bulk_template_params

      assert_redirected_to admin_email_templates_path
      assert_not template.reload.enabled?
    end

    test 'bulk_disable changes enabled templates and skips already disabled templates' do
      enabled_template = create(:email_template, :text, name: "bulk_disable_#{SecureRandom.hex(4)}", enabled: true)
      disabled_template = create(:email_template, :text, name: "bulk_disable_skip_#{SecureRandom.hex(4)}", enabled: false)
      disabled_updated_at = disabled_template.updated_at

      patch bulk_disable_admin_email_templates_path, headers: default_headers, params: bulk_template_params

      assert_not enabled_template.reload.enabled
      assert_not disabled_template.reload.enabled
      assert_equal disabled_updated_at.to_i, disabled_template.updated_at.to_i
    end

    test 'bulk_disable succeeds when a changed template is locale_needs_sync' do
      out_of_sync_template = create(:email_template, :text,
                                    name: "bulk_disable_oos_#{SecureRandom.hex(4)}",
                                    enabled: true,
                                    locale_needs_sync: true)

      assert_nothing_raised do
        patch bulk_disable_admin_email_templates_path, headers: default_headers, params: bulk_template_params
      end

      assert_not out_of_sync_template.reload.enabled
    end

    test 'bulk_enable changes disabled templates and skips already enabled templates' do
      disabled_template = create(:email_template, :text, name: "bulk_enable_#{SecureRandom.hex(4)}", enabled: false)
      enabled_template = create(:email_template, :text, name: "bulk_enable_skip_#{SecureRandom.hex(4)}", enabled: true)
      enabled_updated_at = enabled_template.updated_at

      patch bulk_enable_admin_email_templates_path, headers: default_headers, params: bulk_template_params

      assert disabled_template.reload.enabled
      assert enabled_template.reload.enabled
      assert_equal enabled_updated_at.to_i, enabled_template.updated_at.to_i
    end

    test 'the index shows category controls, templates by category, and shared components' do
      en, es = template_pair('application_notifications_proof_approved')
      es.update_column(:version, en.version + 1)
      load_seeded_email_templates('email_header_text', 'email_footer_text')
      footer = EmailTemplate.find_by!(name: 'email_footer_text', format: :text, locale: 'en')

      get admin_email_templates_path, headers: default_headers

      assert_response :success
      assert_select '#email-delivery', count: 0
      assert_select '[data-email-control=?]', EmailDelivery::ALL_CONTROL, count: 0
      assert_not_includes response.body, 'historical fax callbacks'
      assert_select '#templates-proof-heading', text: 'Proof'
      assert_select "section[aria-labelledby='templates-proof-heading'] [data-email-control=?]",
                    EmailDelivery.category_control('proof')
      assert_select "##{'template-application_notifications_proof_approved-text'.parameterize}" do
        assert_select 'p', text: 'application_notifications_proof_approved; EN, ES'
        assert_select 'p', text: "EN v#{en.version} · ES v#{es.version}"
      end
      assert_select '#fragments-heading ~ ul > li', count: 2
      assert_select '#fragments-heading ~ ul li', text: /email_footer_text · EN - v1 · ES - v1/, count: 1 do
        assert_select 'a[href=?]', edit_admin_email_template_path(footer), text: 'Edit', count: 1
      end
    end

    test 'the index shows a template as suppressed while its category is off' do
      template_pair('application_notifications_proof_approved')
      EmailDelivery::ControlWriter.set(name: EmailDelivery.category_control('proof'), enabled: false, actor: @admin,
                                       operation_id: 'op-1')

      get admin_email_templates_path, headers: default_headers

      assert_match 'Blocked: proof communications are turned off', response.body
    end

    test 'a test send follows the template category and says why it was not sent' do
      ensure_system_audit_actor!
      en, = template_pair('voucher_notifications_voucher_assigned')
      EmailDelivery::ControlWriter.set(name: EmailDelivery.category_control('voucher'), enabled: false, actor: @admin,
                                       operation_id: 'op-1')

      assert_no_enqueued_jobs(only: EmailDelivery::MailDeliveryJob) do
        post send_test_admin_email_template_path(en), headers: default_headers,
                                                      params: { admin_test_email_form: { email: 'tester@example.com', template_id: en.id } }
      end

      assert_redirected_to admin_email_template_path(en)
      assert_equal 'Test email not sent: voucher communications are turned off.', flash[:alert]
    end

    test 'plain messages keep spacing and escape markup in the preview' do
      template = create(:email_template, :text, body: "Hello {{ name }}\n\nLine two <b>literal</b>")
      get admin_email_template_path(template), headers: default_headers
      assert_response :success
      assert_select 'pre.email-body[lang=en]' do |elements|
        assert_includes elements.first.text, "\n\nLine two <b>literal</b>"
        assert_select 'b', count: 0
      end
    end

    test 'a draft divider warns without saving the draft or blocking the preview' do
      name = 'application_notifications_proof_needs_review_reminder'
      load_seeded_email_templates(name)
      template = EmailTemplate.find_by!(name: name)
      original = template.body
      patch preview_admin_email_template_path(template), params: {
        locale: 'en', email_template: { body: "==========\n#{original}" }
      }
      assert_response :success
      assert_select '[role=status]', text: /Screen readers may read repeated punctuation/
      assert_select '.email-body h2', text: 'Pending applications (5)'
      assert_equal original, template.reload.body
    end

    test 'saved, draft and delivered test messages share escaped, localized proof links' do
      name = 'application_notifications_proof_requested'
      load_seeded_email_templates(name)
      template = EmailTemplate.find_by!(name: name, format: :text, locale: 'es')
      label = 'Cargue su comprobante de forma segura'
      url = 'https://example.com/upload?token=TOKEN'

      get admin_email_template_path(template)
      assert_select '.email-body[lang=es] a[href=?]', url, text: label
      get new_test_email_admin_email_template_path(template)
      assert_select '.email-body[lang=es] a[href=?]', url, text: label

      patch preview_admin_email_template_path(template), params: {
        locale: 'es', email_template: { body: "<b>Nota</b> #{template.body}" }
      }
      assert_select '.email-body b', count: 0
      assert_select '.email-body', text: %r{<b>Nota</b>}
      assert_select '.email-body[lang=es] a[href=?]', url, text: label

      perform_enqueued_jobs do
        post send_test_admin_email_template_path(template),
             params: { admin_test_email_form: { email: 'tester@example.com', template_id: template.id } }
      end
      mail = ActionMailer::Base.deliveries.last
      assert_includes mail.text_part.decoded, url
      assert_equal label, Nokogiri::HTML5(mail.html_part.decoded).at_css("a[href='#{url}']").text
    end

    test 'a queued test send says queued, not delivered' do
      load_seeded_email_templates('voucher_notifications_voucher_assigned')
      en = EmailTemplate.find_by!(name: 'voucher_notifications_voucher_assigned', format: :text, locale: 'en')

      post send_test_admin_email_template_path(en), headers: default_headers,
                                                    params: { admin_test_email_form: { email: 'tester@example.com', template_id: en.id } }

      assert_match 'Queued does not mean delivered', flash[:notice]
    end

    private

    def bulk_template_params(operation_id = SecureRandom.uuid)
      { operation_id: operation_id, expected_version: EmailDelivery::ControlWriter.bulk_version_for(EmailTemplate.deliverable.to_a) }
    end

    def sample_postal_pdf_text(template)
      assert_no_difference ['PrintQueueItem.count', 'Notification.count', 'ActiveStorage::Blob.count', 'User.count'] do
        assert_no_enqueued_jobs { get preview_postal_admin_email_template_path(template) }
      end
      assert_response :success
      assert_equal 'application/pdf', response.media_type
      assert_match(/attachment.*sample-postal-letter-#{template.locale}\.pdf/, response.headers.fetch('Content-Disposition'))
      assert_private_preview_policy
      PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join("\n")
    end

    def assert_private_preview_policy(draft: false)
      policy = response.headers.fetch('Content-Security-Policy')
      ["default-src 'none'", "script-src-attr 'none'", "style-src 'unsafe-inline'",
       "base-uri 'none'", "form-action 'none'", "frame-ancestors 'self'", draft ? 'sandbox allow-scripts' : 'sandbox'].each do |directive|
        assert_includes policy.split(';').map(&:strip), directive
      end
      if draft
        assert_match(/\Ascript-src 'nonce-[^']+'\z/, policy.split(';').map(&:strip).find { |directive| directive.start_with?('script-src ') })
      else
        assert_includes policy.split(';').map(&:strip), "script-src 'none'"
        assert_not_includes policy, 'nonce-'
      end
      assert_includes response.headers.fetch('Cache-Control'), 'private'
      assert_includes response.headers.fetch('Cache-Control'), 'no-store'
      assert_equal 'no-referrer', response.headers['Referrer-Policy']
      assert_equal 'nosniff', response.headers['X-Content-Type-Options']
    end

    def template_pair(name)
      %w[en es].map do |locale|
        EmailTemplate.find_by(name: name, format: :text, locale: locale) ||
          create(:email_template, :text, name: name, locale: locale, enabled: true)
      end
    end
  end
end
