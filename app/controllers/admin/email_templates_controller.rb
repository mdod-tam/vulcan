# frozen_string_literal: true

module Admin
  class EmailTemplatesController < Admin::BaseController
    TEST_MAIL_ACTION = 'AdminTestMailer#test_email'
    TEMPLATE_HISTORY_ACTIONS = ['email_template_updated', EmailDelivery::ControlWriter::TEMPLATE_AUDIT_ACTION].freeze

    before_action :set_template,
                  only: %i[show edit update new_test_email send_test toggle_disabled mark_synced create_counterpart
                           preview preview_document preview_postal]
    before_action :load_locale_templates, only: %i[show edit update preview]
    prepend_before_action :protect_preview_document, only: %i[preview preview_document preview_postal]

    # GET /admin/email_templates
    # Email controls, then template pairs grouped by category, then shared components.
    def index
      @control_panel = EmailDelivery::ControlPanel.new
      @history_pagy, @template_history = paginate_or_first_page(
        Event.where(action: TEMPLATE_HISTORY_ACTIONS, auditable_type: EmailTemplate.polymorphic_name)
             .includes(:user, :auditable).order(created_at: :desc, id: :desc),
        page_param: :audit_page, fragment: '#email-template-audit-history', limit: 20
      )
      @template_history.load
      @show_print_queue_link = flash[:show_print_queue_link]
      flash.delete(:show_print_queue_link)
    end

    # GET /admin/email_templates/:id
    def show
      @en_sample_data = EmailTemplates::SampleData.for_template_name(
        @email_template.name,
        locale: 'en',
        subject: @en_template&.subject,
        format: @email_template.format
      )
      @es_sample_data = EmailTemplates::SampleData.for_template_name(
        @email_template.name,
        locale: 'es',
        subject: @es_template&.subject,
        format: @email_template.format
      )

      if @en_template
        begin
          @en_rendered_subject, @en_rendered_body = template_preview(@en_template, @en_sample_data)
        rescue StandardError => e
          friendly_error = helpers.template_render_error_message(e)
          @en_rendered_subject = 'Preview unavailable'
          @en_rendered_body = friendly_error
        end
      end

      if @es_template
        begin
          @es_rendered_subject, @es_rendered_body = template_preview(@es_template, @es_sample_data)
        rescue StandardError => e
          friendly_error = helpers.template_render_error_message(e)
          @es_rendered_subject = 'Preview unavailable'
          @es_rendered_body = friendly_error
        end
      end

      log_audit_event('email_template_viewed')
    end

    # GET /admin/email_templates/:id/new_test_email
    def new_test_email
      sample_data = EmailTemplates::SampleData.for_template_name(
        @email_template.name,
        locale: @email_template.locale,
        subject: @email_template.subject,
        format: @email_template.format
      )
      @rendered_subject, @rendered_body = template_preview(@email_template, sample_data)

      @test_email_form = ::Admin::TestEmailForm.new(
        email: current_user.email,
        template_id: @email_template.id
      )
    rescue StandardError => e
      Rails.logger.error("Failed to render template preview: #{e.class.name}")
      friendly_error = helpers.template_render_error_message(e)
      @rendered_subject = 'Preview unavailable'
      @rendered_body = friendly_error
      @test_email_form = ::Admin::TestEmailForm.new(
        email: current_user.email,
        template_id: @email_template.id
      )
    end

    # GET /admin/email_templates/:id/edit
    def edit
      @counterpart_template = counterpart_template
      prepare_draft_preview_locals
    end

    # GET /admin/email_templates/:id/preview_document
    def preview_document
      return head :not_found unless @email_template.html?

      render_preview_document(**draft_preview_locals_for(@email_template).except(:frame_id))
    end

    # GET /admin/email_templates/:id/preview_postal
    def preview_postal
      return head :not_found unless Letters::PostalBody.available_for?(@email_template)

      pdf = Letters::PostalPreview.generate(@email_template)
      return head :not_found unless pdf

      send_data pdf.read, filename: "sample-postal-letter-#{@email_template.locale}.pdf", type: 'application/pdf', disposition: 'attachment'
    rescue ArgumentError, EmailDelivery::ConfigurationError
      render plain: 'The sample postal letter could not be generated. Review the saved subject and try again.', status: :unprocessable_content
    ensure
      pdf&.close!
    end

    # PATCH/PUT /admin/email_templates/:id
    def update
      target_template = template_for_locale(params[:locale].presence || @email_template.locale)
      target_locale = target_template&.locale&.upcase || params[:locale].to_s.upcase

      unless target_template
        redirect_to edit_admin_email_template_path(@email_template),
                    alert: "Could not find #{target_locale} template for this template pair."
        return
      end

      mark_synced = boolean_param(:mark_synced) && target_template.locale_needs_sync?
      if update_template(target_template, mark_synced: mark_synced)
        notice = if mark_synced
                   "#{target_locale} template updated and marked as synced."
                 else
                   "#{target_locale} template updated."
                 end
        redirect_to edit_admin_email_template_path(target_template), notice: notice
      else
        render_update_failure(target_template, target_locale)
      end
    rescue ArgumentError => e
      raise unless invalid_syntax_argument?(e)

      target_template ||= @email_template
      target_locale ||= target_template.locale.to_s.upcase
      target_template.errors.add(:syntax, 'Choose a valid placeholder style.')
      render_update_failure(target_template, target_locale)
    end

    # PATCH /admin/email_templates/:id/preview
    def preview
      target_template = template_for_locale(params[:locale].presence || @email_template.locale)

      unless target_template
        render_draft_preview(**draft_preview_error_locals_for(
          @email_template,
          error_message: 'Could not find this locale template for preview.'
        ))
        return
      end

      target_template.assign_attributes(email_template_params)

      if target_template.valid?
        render_draft_preview(**draft_preview_locals_for(target_template))
      else
        render_draft_preview(**draft_preview_error_locals_for(
          target_template,
          error_message: helpers.template_render_error_message(target_template.errors.full_messages)
        ))
      end
    rescue ArgumentError => e
      raise unless invalid_syntax_argument?(e)

      target_template ||= @email_template
      target_template.errors.add(:syntax, 'Choose a valid placeholder style.')
      render_draft_preview(**draft_preview_error_locals_for(
        target_template,
        error_message: helpers.template_validation_error_messages(target_template.errors.full_messages).join(', ')
      ))
    rescue StandardError => e
      Rails.logger.error("Failed to render draft template preview: #{e.class.name}")
      render_draft_preview(**draft_preview_error_locals_for(
        target_template || @email_template,
        error_message: helpers.template_render_error_message(e)
      ))
    end

    # POST /admin/email_templates/:id/send_test
    def send_test
      @test_email_form = ::Admin::TestEmailForm.new(test_email_params)

      return handle_invalid_form unless @test_email_form.valid?

      # The test uses this template's category and pair controls, plus the email channel control.
      denial = EmailDelivery.issuance_denial(TEST_MAIL_ACTION, params: test_mail_params)
      return redirect_to admin_email_template_path(@email_template), alert: test_send_suppressed_message(denial.reason) if denial

      case EmailDelivery.deliver_later(test_mail_delivery)
      when :queued
        log_audit_event('email_template_test_sent', test_email_metadata)
        redirect_to admin_email_template_path(@email_template),
                    notice: t('admin.email_delivery.test_send.queued', email: @test_email_form.email, locale: :en)
      when :configuration_error
        EmailDelivery::Current.denial_decision.raise_if_configuration_error!
      when :suppressed
        # Delivery controls can change after the issuance check.
        redirect_to admin_email_template_path(@email_template),
                    alert: test_send_suppressed_message(EmailDelivery::Current.denial_reason)
      else
        redirect_to admin_email_template_path(@email_template), alert: t('admin.email_delivery.test_send.failed', locale: :en)
      end
    rescue EmailDelivery::ConfigurationError
      redirect_to admin_email_template_path(@email_template), alert: t('email_delivery.configuration_error', locale: :en)
    rescue StandardError => e
      handle_test_email_error(e)
    end

    # PATCH /admin/email_templates/:id/toggle_disabled
    # Turns the EN and ES versions of this template on or off together.
    def toggle_disabled
      pair = { name: @email_template.name, format: @email_template.format }
      enabled = params.key?(:enabled) ? boolean_param(:enabled) : !EmailTemplate.where(pair).all?(&:enabled)
      result = EmailDelivery::ControlWriter.set_template_pair(
        **pair, enabled: enabled, actor: current_user,
                operation_id: params[:operation_id].presence || SecureRandom.uuid,
                expected_enabled: params.key?(:expected_enabled) ? boolean_param(:expected_enabled) : nil,
                expected_version: params[:expected_version].presence
      )
      redirect_to admin_email_templates_path(anchor: helpers.email_template_pair_anchor(pair)),
                  **helpers.email_control_flash(result, label: t('admin.email_delivery.pair_label', name: @email_template.name, locale: :en))
    rescue ArgumentError => e
      redirect_to admin_email_templates_path, alert: e.message
    end

    # PATCH /admin/email_templates/:id/mark_synced
    def mark_synced
      @email_template.update!(locale_needs_sync: false)
      log_audit_event('email_template_marked_synced')
      redirect_to admin_email_template_path(@email_template),
                  notice: 'Template marked as synced.'
    end

    # POST /admin/email_templates/:id/create_counterpart
    def create_counterpart
      target_locale = counterpart_locale_for(@email_template.locale)
      existing_template = counterpart_template

      if existing_template
        redirect_to edit_admin_email_template_path(@email_template),
                    notice: "#{target_locale.upcase} template already exists."
        return
      end

      created_template = EmailTemplate.new(
        name: @email_template.name,
        format: @email_template.format,
        locale: target_locale,
        subject: @email_template.subject,
        body: @email_template.body,
        description: @email_template.description,
        syntax: @email_template.render_syntax,
        variables: @email_template.variables,
        enabled: @email_template.enabled,
        updated_by: current_user
      )

      if created_template.save
        redirect_to edit_admin_email_template_path(@email_template),
                    notice: "Created #{target_locale.upcase} template from #{@email_template.locale.upcase}."
      else
        redirect_to edit_admin_email_template_path(@email_template),
                    alert: "Failed to create #{target_locale.upcase} template: #{created_template.errors.full_messages.join(', ')}"
      end
    end

    # PATCH /admin/email_templates/bulk_disable
    def bulk_disable
      update_all_templates(enabled: false)
    end

    # PATCH /admin/email_templates/bulk_enable
    def bulk_enable
      update_all_templates(enabled: true)
    end

    private

    def protect_preview_document
      request.content_security_policy = ActionDispatch::ContentSecurityPolicy.new do |policy|
        policy.default_src :none
        policy.script_src :none
        policy.script_src_attr :none
        policy.style_src :unsafe_inline
        policy.img_src :data
        policy.base_uri :none
        policy.form_action :none
        policy.frame_ancestors :self
        policy.sandbox
      end
      request.content_security_policy_nonce_directives = []
      response.headers['Cache-Control'] = 'private, no-store, max-age=0'
      response.headers['Pragma'] = 'no-cache'
      response.headers['Referrer-Policy'] = 'no-referrer'
      response.headers['X-Content-Type-Options'] = 'nosniff'
    end

    def capture_original_values(template)
      {
        subject: template.subject,
        body: template.body,
        description: template.description,
        syntax: template.render_syntax
      }
    end

    def update_template(template, mark_synced: false)
      was_out_of_sync = false
      template.with_lock do
        @original_values = capture_original_values(template)
        was_out_of_sync = template.locale_needs_sync?
        attributes = email_template_params.merge(updated_by: current_user)
        attributes[:locale_needs_sync] = false if mark_synced
        template.update!(attributes)
        @email_template = template
        log_template_update_event
        log_audit_event('email_template_marked_synced') if mark_synced && was_out_of_sync
      end
      true
    rescue ActiveRecord::RecordInvalid => e
      raise unless e.record.equal?(template)

      template.locale_needs_sync = true if mark_synced && was_out_of_sync
      false
    rescue ArgumentError
      template.locale_needs_sync = true if mark_synced && was_out_of_sync
      raise
    end

    # A resubmitted form that changes nothing is not a new edit.
    def log_template_update_event
      changes = template_changes
      return if changes.empty?

      log_audit_event('email_template_updated', changes: changes, operation_id: SecureRandom.uuid)
    end

    def template_changes
      changes = {
        subject: { from: @original_values[:subject], to: @email_template.subject },
        body: { from: @original_values[:body], to: @email_template.body },
        description: { from: @original_values[:description], to: @email_template.description },
        syntax: { from: @original_values[:syntax], to: @email_template.render_syntax }
      }
      changes.reject { |_key, change| change[:from] == change[:to] }
    end

    def render_draft_preview(frame_id:, template:, rendered_subject: nil, rendered_body: nil, error_message: nil)
      if template.html?
        return render_preview_document(template: template, rendered_subject: rendered_subject,
                                       rendered_body: rendered_body, error_message: error_message, announce_result: true)
      end

      render partial: 'admin/email_templates/draft_preview',
             locals: {
               frame_id: frame_id,
               template: template,
               rendered_subject: rendered_subject,
               rendered_body: rendered_body,
               error_message: error_message
             },
             status: error_message.present? ? :unprocessable_content : :ok
    end

    def render_preview_document(template:, rendered_subject: nil, rendered_body: nil, error_message: nil, announce_result: false)
      if announce_result
        # Draft results notify the parent without granting scripts in editable HTML.
        request.content_security_policy.script_src "'nonce-#{request.content_security_policy_nonce}'"
        request.content_security_policy.sandbox 'allow-scripts'
      end

      render partial: 'admin/email_templates/preview_document',
             locals: { template: template, rendered_subject: rendered_subject, rendered_body: rendered_body,
                       error_message: error_message, announce_result: announce_result },
             status: error_message.present? ? :unprocessable_content : :ok
    end

    def template_preview(template, sample_data)
      subject, text, html = template.render_email(**sample_data)
      [subject, html || text]
    end

    def prepare_draft_preview_locals
      @draft_preview_locals_by_locale = {}

      [@en_template, @es_template].compact.each do |template|
        @draft_preview_locals_by_locale[template.locale.to_s] = draft_preview_locals_for(template)
      end
    end

    def draft_preview_locals_for(template)
      sample_data = EmailTemplates::SampleData.for_template(template, locale: template.locale, subject: template.subject)
      rendered_subject, rendered_body = template_preview(template, sample_data)

      {
        frame_id: draft_preview_frame_id(template),
        template: template,
        rendered_subject: rendered_subject,
        rendered_body: rendered_body,
        error_message: nil
      }
    rescue StandardError => e
      draft_preview_error_locals_for(template, error_message: helpers.template_render_error_message(e))
    end

    def draft_preview_error_locals_for(template, error_message:)
      {
        frame_id: draft_preview_frame_id(template),
        template: template,
        rendered_subject: nil,
        rendered_body: nil,
        error_message: error_message
      }
    end

    def draft_preview_frame_id(template)
      "template-preview-#{template.locale.to_s.downcase}"
    end

    def render_update_failure(target_template, target_locale)
      if target_template.locale == 'en'
        @en_template = target_template
      else
        @es_template = target_template
      end

      @counterpart_template = counterpart_template
      prepare_draft_preview_locals
      friendly_errors = helpers.template_validation_error_messages(target_template.errors.full_messages)
      flash.now[:alert] = "Failed to update #{target_locale} template: #{friendly_errors.join(', ')}"
      render :edit, status: :unprocessable_content
    end

    def invalid_syntax_argument?(error)
      error.message.match?(/is not a valid syntax/)
    end

    def update_all_templates(enabled:)
      result = EmailDelivery::ControlWriter.set_all_template_pairs(
        enabled: enabled, actor: current_user, operation_id: params[:operation_id].presence || SecureRandom.uuid,
        expected_version: params[:expected_version]
      )
      flash[:show_print_queue_link] = true if result.letters_affected
      redirect_to admin_email_templates_path, **helpers.email_bulk_template_flash(result, enabled: enabled)
    rescue ActiveRecord::ActiveRecordError => e
      Rails.logger.error("Template bulk change failed: #{e.class}")
      redirect_to admin_email_templates_path, alert: t('admin.email_delivery.bulk_failed', locale: :en)
    end

    def boolean_param(key)
      ActiveModel::Type::Boolean.new.cast(params[key])
    end

    def test_mail_params
      { template_name: @email_template.name, format: @email_template.format }
    end

    def test_send_suppressed_message(reason)
      category = EmailDelivery::Catalog.category_for(TEST_MAIL_ACTION, params: test_mail_params)
      reason_text = EmailDelivery::ControlPanel.reason_text(reason || 'configuration_error', category: category)
      t('admin.email_delivery.test_send.suppressed', reason: reason_text, locale: :en)
    end

    def set_template
      @email_template = EmailTemplate.find(params[:id])
    rescue ActiveRecord::RecordNotFound
      redirect_to admin_email_templates_path, alert: t('alerts.e_template_not_found')
    end

    def email_template_params
      params.expect(email_template: %i[subject body description])
    end

    def test_email_params
      params.expect(admin_test_email_form: %i[email template_id])
    end

    def log_audit_event(action, additional_metadata = {})
      base_metadata = {
        email_template_id: @email_template.id,
        email_template_name: @email_template.name,
        email_template_format: @email_template.format,
        email_template_locale: @email_template.locale,
        email_template_version: @email_template.version,
        email_template_syntax: @email_template.render_syntax,
        timestamp: Time.current.iso8601
      }

      AuditEventService.log(
        actor: current_user,
        action: action,
        auditable: @email_template,
        metadata: base_metadata.merge(additional_metadata)
      )
    end

    def test_mail_delivery
      sample_data = EmailTemplates::SampleData.for_template_name(
        @email_template.name,
        locale: @email_template.locale,
        subject: @email_template.subject,
        format: @email_template.format
      )
      rendered_subject, rendered_body, html = @email_template.render_email(**sample_data)

      AdminTestMailer.with(
        user: current_user,
        recipient_email: @test_email_form.email,
        template_name: @email_template.name,
        subject: rendered_subject,
        body: rendered_body,
        locale: @email_template.locale,
        html: html,
        format: @email_template.format
      ).test_email
    end

    def test_email_metadata
      { recipient_email: @test_email_form.email }
    end

    def handle_invalid_form
      flash.now[:alert] = "Invalid email address: #{@test_email_form.errors.full_messages.join(', ')}"
      render :new_test_email, status: :unprocessable_content
    end

    def handle_test_email_error(error)
      Rails.logger.error("Failed to send test email for template #{@email_template.id}: #{error.class.name}")

      @test_email_form = ::Admin::TestEmailForm.new(
        email: params.dig(:admin_test_email_form, :email) || current_user.email,
        template_id: @email_template.id
      )
      friendly_error = helpers.template_render_error_message(error)
      @rendered_subject = 'Preview unavailable'
      @rendered_body = friendly_error

      flash.now[:alert] = "Failed to send test email: #{friendly_error}"
      render :new_test_email, status: :unprocessable_content
    end

    def counterpart_template
      target_locale = counterpart_locale_for(@email_template.locale)
      EmailTemplate.find_by(
        name: @email_template.name,
        format: @email_template.format,
        locale: target_locale
      )
    end

    def load_locale_templates
      templates_by_locale = EmailTemplate.where(name: @email_template.name, format: @email_template.format, locale: %w[en es])
                                         .index_by(&:locale)
      @en_template = templates_by_locale['en']
      @es_template = templates_by_locale['es']
    end

    def template_for_locale(locale)
      locale.to_s == 'es' ? @es_template : @en_template
    end

    def counterpart_locale_for(locale)
      locale.to_s == 'en' ? 'es' : 'en'
    end
  end
end
