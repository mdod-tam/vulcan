# frozen_string_literal: true

module Admin
  class ApplicationsController < BaseController
    include RedirectHelper
    include TurboStreamResponseHandling
    include ApplicationDataLoading
    include Admin::ProviderInfoRequestLoading
    include RequestMetadataHelper
    include LoadsApplication

    # Declared again after the include so that it replaces the concern's all-actions callback with this member list.
    before_action :set_application, only: %i[
      show edit update
      review_proof update_proof_status
      update_certification_status upload_disability_certification
    ]

    def index
      @applications_view = applications_view
      @review_summaries = Applications::ReviewQueueSummary.new.call if @applications_view == 'review'
      @training_summary = Applications::TrainingQueueSummary.new.call if @applications_view == 'pipeline'
      @application_view_counts = { review: Application.staff_review_queue.count, pipeline: Application.status_approved.count }
      filtered_status = params[:filter].presence&.to_sym || params[:status].presence&.to_sym
      scoped = application_list_scope
      if @applications_view == 'pipeline'
        prepare_approved_pipeline(scoped)
      else
        prepare_application_list(scoped, filtered_status)
      end

      @recent_notifications = recent_admin_notifications
    end

    def show
      prepare_application_show
    end

    def edit; end

    def update
      if update_application_and_close_paper_requests
        if @application.saved_changes.except('updated_at').any?
          AuditEventService.log(
            action: 'application_updated',
            actor: current_user,
            auditable: @application,
            metadata: {
              admin_id: current_user.id,
              admin_name: current_user.full_name
            }
          )
        end
        # A successful response lets the modal close.
        if params[:modal] == 'true'
          head :no_content
        else
          redirect_to admin_application_path(@application), notice: t('.updated')
        end
      else
        render :edit, status: :unprocessable_content
      end
    end

    def batch_approve
      result = Application.batch_update_status(params[:ids], :approved, actor: current_user)
      if result[:success]
        redirect_to admin_applications_path, notice: t('.b_approved'), alert: result[:warning]
      else
        render json: { error: 'Unable to approve applications', details: result[:errors], commit_state: result[:commit_state] },
               status: :unprocessable_content
      end
    end

    def batch_reject
      result = Application.batch_update_status(params[:ids], :rejected, actor: current_user)
      if result[:success]
        redirect_to admin_applications_path, notice: t('.b_rejected'), alert: result[:warning]
      else
        render json: { error: 'Unable to reject applications', details: result[:errors], commit_state: result[:commit_state] },
               status: :unprocessable_content
      end
    end

    def review_proof
      respond_to(&:js)
    end

    def update_proof_status
      # Admin::BaseController#require_admin! has already refused any user who is not an administrator.
      result = ProofReviewService.new(@application, current_user, params).call

      if result.success?
        handle_successful_review(result)
      elsif result.data&.dig(:commit_state) == :unknown
        redirect_to admin_application_path(@application), alert: result.message, status: :see_other
      else
        prepare_application_show if request.format.html?
        handle_error_response(
          error_message: result.message,
          html_render_action: :show,
          turbo_error_target: params[:status] == 'rejected' ? 'proof-rejection-errors' : nil
        )
      end
    end

    def update_certification_status
      status = @application.normalize_certification_status(params[:status])
      # This status action does not accept a new certification file.
      if status == :rejected
        process_certification_rejection
      else
        update_existing_certification_status(status)
      end
    end

    # Charts show the fiscal-year cohort by current status.
    def charts
      service_result = Applications::ReportingService.new.generate_index_chart_data
      available = service_result.is_a?(BaseService::Result) && service_result.success?
      @metrics = service_result.data if available

      render partial: 'charts_section', layout: false
    end

    def upload_disability_certification
      status = params[:disability_certification_status]

      if status.blank?
        redirect_to admin_application_path(@application),
                    alert: t('.m_blank')
        return
      end

      if status == 'approved'
        process_accepted_certification
      elsif status == 'rejected'
        if params[:disability_certification_rejection_reason].blank? && params[:rejection_reason_code].blank?
          redirect_to admin_application_path(@application), alert: t('.m_rejection_reason')
          return
        end
        process_certification_rejection
      end
    end

    private

    def update_application_and_close_paper_requests
      @application.with_lock do
        awaiting_provider_info = @application.missing_required_provider_info?
        updated = @application.update(application_params)
        if updated && awaiting_provider_info && !@application.missing_required_provider_info?
          Applications::PostalRequestClosure.fulfill!(application: @application, kind: :provider_info_request, actor: current_user)
        end
        updated
      end
    end

    def applications_view
      return params[:view] if %w[review pipeline all].include?(params[:view])

      params[:status].present? || params[:filter].present? ? 'all' : 'review'
    end

    def application_list_scope
      if @applications_view == 'pipeline'
        filtered_scope(Application.status_approved, params.except(:status, :filter, :proof_status, :date_range))
      else
        scope = build_application_base_scope(exclude_statuses: [])
        scope = scope.merge(Application.staff_review_queue) if @applications_view == 'review'
        filtered_scope(scope)
      end
    end

    def prepare_application_list(scoped, filtered_status)
      queue_view = %i[training_requests evaluation_requests].include?(filtered_status)
      scoped = scoped.except(:includes) if queue_view
      scoped = if filtered_status == :training_requests
                 scoped.includes(:user, :training_sessions)
               elsif filtered_status == :evaluation_requests
                 scoped.includes(:user)
               else
                 scoped.includes(:user, :managing_guardian)
               end
      @pagy, page_of_apps = paginate_or_first_page(scoped)
      applications = page_of_apps.to_a
      @pending_income_review_ids = Application.status_approved.awaiting_income_proof_review.where(id: applications.map(&:id)).ids.to_set
      review_ids = applications.filter_map { |row| row.id if row.next_action == Applications::FilterService::NEXT_ACTION_LABELS.fetch(:review_proof) }
      @proof_receipt_dates = Applications::ReviewQueueSummary.new.proof_receipt_dates(Application.where(id: review_ids)) if review_ids.any?
      preload_dependent_guardians(applications) unless queue_view
      attachments_index = preload_attachments_for_applications(applications)
      @delivery_attention = EmailDelivery::Visibility.application_attention(applications)
      @provider_info_request_summaries = provider_info_request_summaries_for(applications)
      @applications = decorate_applications_with_storage(applications, attachments_index)
    end

    def prepare_approved_pipeline(scoped)
      cutoff = approved_pipeline_cutoff
      scoped = scoped.where(current_status_entered_at: cutoff..Time.current) if cutoff
      @pipeline = Applications::ApprovedPipeline.new(scoped.to_a)
      @pipeline_group = params[:group].to_s.to_sym
      @pipeline_group = @pipeline.groups.find { |_group, rows| rows.any? }&.first || :equipment unless @pipeline.groups.key?(@pipeline_group)
      rows = filter_pipeline_rows(@pipeline.groups.fetch(@pipeline_group))
      @pipeline_matching_count = rows.length
      @pagy, @pipeline_rows = paginate_or_first_page(rows)
      preload_pipeline_display
    end

    def filter_pipeline_rows(rows)
      requested_stage = params.permit(:stage)[:stage]
      if ::Icanconnect::Setting.active?
        @income_follow_up = ::Icanconnect::IncomeFollowUp.requests_by_application(rows.map { |row| row.application.id })
        if requested_stage == ::Icanconnect::IncomeFollowUp::STAGE
          @pipeline_stage = requested_stage
          return income_follow_up_rows(rows)
        end
      end

      stages = Applications::ApprovedPipeline.stage_filters(@pipeline_group)
      @pipeline_stage = requested_stage.presence_in(stages.keys) || 'all'
      rows = rows.select { |row| stages.fetch(@pipeline_stage).include?(row.stage) } unless @pipeline_stage == 'all'
      Applications::ApprovedPipeline.sort_rows(rows)
    end

    def income_follow_up_rows(rows)
      rows.select { |row| @income_follow_up.key?(row.application.id) }.sort_by do |row|
        requested_at = @income_follow_up.fetch(row.application.id).requested_at
        since = requested_at || row.application.current_status_entered_at
        [requested_at ? 1 : 0, since&.to_f || Float::INFINITY, row.application.id]
      end
    end

    def preload_pipeline_display
      page_applications = @pipeline_rows.map(&:application)
      oldest_applications = @pipeline.summaries(@pipeline_group).filter_map { |summary| summary.oldest&.application }
      ActiveRecord::Associations::Preloader.new(records: (page_applications + oldest_applications).uniq, associations: :user).call
      ActiveRecord::Associations::Preloader.new(records: page_applications, associations: :managing_guardian).call
      fulfillment_row = @pipeline.summaries(@pipeline_group).find { |summary| summary.stage == :needs_fulfillment }&.oldest
      return unless fulfillment_row

      requests = Equipment::FulfillmentStage.new(fulfillment_row.application).requests_to_fulfill
      ActiveRecord::Associations::Preloader.new(records: requests, associations: :product).call
    end

    def approved_pipeline_cutoff
      days = { 'last_30' => 30, 'last_60' => 60, 'last_90' => 90, 'last_120' => 120 }[params[:date_range]]
      return days.days.ago.beginning_of_day if days

      12.months.ago.beginning_of_day if params[:date_range] == 'last_12_months'
    end

    # Approval can reconcile application or certification status, so it requires a full Turbo redirect.
    def handle_successful_review(result)
      message = "#{params[:proof_type].capitalize} proof #{params[:status]} successfully."
      alert_message = [result.data&.dig(:warning), proof_resubmission_delivery_alert(result)].compact_blank.join(' ')
      @application.reload

      if params[:status] == 'approved'
        return handle_successful_review_with_alert(message, alert_message, redirect: true) if alert_message.present?

        handle_success_response(
          html_redirect_path: admin_application_path(@application),
          html_message: message,
          turbo_redirect_path: admin_application_path(@application),
          turbo_message: message
        )
      elsif alert_message.present?
        handle_successful_review_with_alert(message, alert_message)
      else
        handle_success_response(
          html_redirect_path: admin_application_path(@application),
          html_message: message,
          turbo_updates: proof_review_turbo_updates
        )
      end
    end

    def handle_successful_review_with_alert(message, alert_message, redirect: false)
      respond_to do |format|
        format.html do
          redirect_to admin_application_path(@application),
                      flash: { notice: message, alert: alert_message }
        end

        format.turbo_stream do
          if redirect
            redirect_to admin_application_path(@application),
                        flash: { notice: message, alert: alert_message }, status: :see_other
          else
            flash.now[:alert] = alert_message
            handle_turbo_stream_success(message: message, updates: proof_review_turbo_updates)
          end
        end
      end
    end

    def proof_review_turbo_updates
      {
        'attachments-section' => 'attachments',
        'audit-logs' => 'audit_logs',
        'modals' => 'modals'
      }
    end

    def proof_resubmission_delivery_alert(result)
      return unless proof_resubmission_delivery_failed?(result)
      return t('admin.proof_reviews.create.resubmission_suppressed', locale: :en) if result.data[:resubmission_suppressed]

      Applications::RequestProofResubmission.delivery_warning(result.data[:resubmission_failure_code])
    end

    def proof_resubmission_delivery_failed?(result)
      return false unless params[:status].to_s == 'rejected'
      return false unless result.data.is_a?(Hash)

      result.data[:resubmission_delivered] == false
    end

    # Accepts modal params (rejection_reason, rejection_reason_code) and
    # upload form params (disability_certification_rejection_reason).
    def process_certification_rejection
      rejection_reason_code = params[:rejection_reason_code].presence
      rejection_reason = params[:disability_certification_rejection_reason].presence ||
                         params[:rejection_reason]

      reviewer = Applications::DisabilityCertificationReviewer.new(@application, current_user)
      result = reviewer.reject(
        decision_key: params[:decision_key],
        reviewed_blob_id: params.fetch(:reviewed_blob_id, 'missing'),
        rejection_reason: rejection_reason,
        submission_method: action_name == 'upload_disability_certification' ? extract_submission_method : :admin_review,
        notes: certification_notes,
        rejection_reason_code: rejection_reason_code
      )

      if result.success?
        handle_successful_certification_update(result.message)
      elsif result.data&.dig(:commit_state) == :unknown
        redirect_to admin_application_path(@application), alert: result.message, status: :see_other
      else
        handle_error_response(
          error_message: "Failed to reject certification: #{result.message}",
          html_redirect_path: admin_application_path(@application),
          turbo_error_target: action_name == 'upload_disability_certification' ? 'mailed-certification-errors' : 'certification-rejection-errors'
        )
      end
    end

    # Preserves the existing certification file.
    # @param status [Symbol] The normalized certification status
    def update_existing_certification_status(status)
      result = DisabilityCertificationAttachmentService.update_certification_status(
        application: @application,
        status: status,
        decision_key: params[:decision_key],
        reviewed_blob_id: params.fetch(:reviewed_blob_id, 'missing'),
        admin: current_user,
        submission_method: 'admin_review',
        metadata: { via_ui: true }
      )

      if result[:success]
        handle_successful_status_update(status, warning: result[:warning], replayed: result[:recorded] == false)
      elsif result[:commit_state] == :unknown
        redirect_to admin_application_path(@application), alert: result[:error].message, status: :see_other
      else
        handle_error_response(
          error_message: "Failed to update certification status: #{result[:error]&.message}",
          html_redirect_path: admin_application_path(@application)
        )
      end
    end

    def handle_successful_status_update(_status, warning: nil, replayed: false)
      @application.reload
      message = if replayed
                  'This disability certification approval was already recorded.'
                elsif @application.status_approved?
                  'Disability certification status updated and application auto-approved.'
                else
                  'Disability certification status updated.'
                end
      message = [message, warning].compact.join(' ')
      handle_successful_certification_update(message)
    end

    # Use a full Turbo redirect because certification changes can also auto-approve the application.
    def handle_successful_certification_update(message)
      @application.reload
      handle_success_response(
        html_redirect_path: admin_application_path(@application),
        html_message: message,
        turbo_redirect_path: admin_application_path(@application),
        turbo_message: message
      )
    end

    def process_accepted_certification
      if params[:disability_certification].blank?
        message = t('.c_file_select')
        return respond_to do |format|
          format.html { redirect_to admin_application_path(@application), alert: message }
          format.turbo_stream do
            render turbo_stream: turbo_stream.update('disability_certification_status', message), status: :unprocessable_content
          end
        end
      end

      result = attach_certification_with_status(:approved)

      result[:status] = 'approved' if result[:success] && result[:status].blank?

      if result[:success] && result[:status] == 'approved'
        flash[:notice] = t('.c_upload_pass')
        redirect_to admin_application_path(@application)
        return
      end

      handle_certification_result(result)
    rescue UploadedDocument::Refused => e
      redirect_to admin_application_path(@application), alert: e.user_message_for('Disability certification')
    rescue DisabilityCertificationAttachmentService::StaffUploadNotAllowed
      redirect_to admin_application_path(@application), alert: t('.m_not_allowed')
    end

    def certification_notes
      params.permit(:certification_notes)[:certification_notes].presence
    end

    def extract_submission_method
      method = params.permit(:submission_method)[:submission_method]
      method.in?(%w[mail fax email portal other]) ? method : 'admin_upload'
    end

    def attach_certification_with_status(status)
      DisabilityCertificationAttachmentService.attach_certification(
        application: @application,
        blob_or_file: params[:disability_certification],
        status: status,
        admin: current_user,
        submission_method: extract_submission_method,
        notes: certification_notes,
        metadata: basic_request_metadata
      )
    end

    def handle_certification_result(result)
      if result[:success]
        status_text = result[:status] || 'processed'
        redirect_to admin_application_path(@application),
                    notice: "Disability certification successfully uploaded and #{status_text}."
      else
        Rails.logger.error "Disability certification operation failed: #{result[:error]&.class&.name}"
        redirect_to admin_application_path(@application),
                    alert: "Failed to process disability certification: #{result[:error]&.message}"
      end
    end

    def prepare_application_show
      # The notes list reads each note's author and assignee.
      @application_notes = @application.application_notes.includes(:admin, :assigned_to).recent_first.to_a
      @new_application_note = ApplicationNote.new
      # Both the new-note form and the Assign menu on each unassigned note list the same admins.
      @assignable_admins = ApplicationNote.assignable_admins.to_a
      @guardian_relationship_type = @application.guardian_relationship_type
      load_audit_logs_with_service
      Application.preload_equipment_fulfillment([@application])
      @return_context = Equipment::RequestParameters.return_context(params)
      @equipment_items = @application.equipment_items.sort_by(&:id)
      ActiveRecord::Associations::Preloader.new(records: @equipment_items, associations: { events: :user }).call
      @equipment_audit_records = Equipment::AuditRecords.for(@audit_logs + @equipment_items.flat_map { |item| item.events.to_a })
      load_attachment_data
      load_evaluation_assignment

      @training_history = @application.training_sessions.includes(:trainer, :product_trained_on).order(:created_at, :id)
      @training_balances = TrainingSessions::Capacity.new(@application).balances_for(@application)
      load_provider_info_request_data(@application)
      load_certification_delivery_data
      load_certification_status_changes
    end

    def load_evaluation_assignment
      return unless @application.status_approved?

      @current_evaluation = @application.open_evaluation || @application.latest_evaluation
      @assignable_evaluators = User.assignable_for(:can_evaluate).order(:last_name, :first_name, :id)
      @evaluation_assignment_block = if !@application.service_window_active?
                                       t('evaluator_workflow.dashboard.assignment_window_ended')
                                     elsif @application.evaluations.completed_sessions.exists?
                                       'A completed evaluation is already on file.'
                                     end
    end

    # The table shows a dependent's contact through their guardians; other applicants never read them.
    def preload_dependent_guardians(applications)
      dependents = applications.filter_map(&:user).select(&:dependent?)
      ActiveRecord::Associations::Preloader.new(records: dependents, associations: :guardians).call
    end

    def load_certification_status_changes
      @certification_form_downloaded_at = PrintQueueItem.where(application: @application, letter_type: :disability_certification_form).maximum(:released_at)
      @certification_status_changes = @application.status_changes.disability_certification
                                                  .includes(:user).order(created_at: :desc, id: :desc).to_a
    end

    def load_attachment_data
      @application.proof_reviews.load
      load_secure_request_recipient_data(@application)
    end

    def prepare_turbo_stream_data
      # Turbo stream updates read a fresh application instance.
      @application = Application.find(@application.id)
      load_certification_delivery_data
      load_certification_status_changes
      load_attachment_data
      audit_log_builder = Applications::AuditLogBuilder.new(@application)
      @audit_logs = audit_log_builder.build_audit_logs
      @secure_request_delivery_owners_by_id = audit_log_builder.delivery_owners_by_id
      @equipment_audit_records = Equipment::AuditRecords.for(@audit_logs)
    end

    def load_audit_logs_with_service
      return unless @application

      audit_log_builder = Applications::AuditLogBuilder.new(@application)
      @audit_logs = audit_log_builder.build_deduplicated_audit_logs
      @secure_request_delivery_owners_by_id = audit_log_builder.delivery_owners_by_id
    end

    # Status is not editable here: it changes only through workflow actions, which go through
    # Application#transition_status! and record history and audit events.
    def application_params
      permitted = %i[application_type
                     submission_method
                     certifying_professional_name
                     certifying_professional_phone
                     certifying_professional_fax
                     certifying_professional_email
                     alternate_contact_name
                     alternate_contact_phone
                     alternate_contact_email
                     alternate_contact_relationship_type]

      permitted.push(:household_size, :annual_income) if @application.income_proof_required?

      params.expect(application: permitted)
    end

    # The service logs a failed filter and returns the original scope. The results frame shows the warning, because
    # the filter form updates only that frame.
    def filtered_scope(scope, filters = params)
      result = Applications::FilterService.new(scope, filters).apply_filters
      return result.data if result.success?

      @filter_failed = true
      Applications::FilterService.with_list_details(scope, filters)
    end
  end
end
