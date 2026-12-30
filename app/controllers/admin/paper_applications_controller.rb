# frozen_string_literal: true

module Admin
  class PaperApplicationsController < Admin::BaseController
    include ParamCasting
    include TurboStreamResponseHandling
    include PaperQuickCreatePortalMarkers
    include FplClientData

    before_action :cast_complex_boolean_params, only: %i[create]

    USER_BASE_FIELDS = %i[
      first_name middle_initial last_name email phone phone_type
      physical_address_1 physical_address_2 city state zip_code
      communication_preference large_print_letters locale date_of_birth
      preferred_means_of_communication referral_source newsletter_signup
    ].freeze

    USER_DISABILITY_FIELDS = [:self_certify_disability, *Users::Constituent::DISABILITY_FLAGS].freeze

    DEPENDENT_BASE_FIELDS = %i[
      first_name last_name date_of_birth
      physical_address_1 physical_address_2 city state zip_code
      dependent_email dependent_phone phone_type locale
      preferred_means_of_communication referral_source
    ].freeze

    # The controller owns the allowlist for proof inputs restored to staff.
    # Disability certification uses approved where other proof groups use accept.
    PROOF_FILE_GROUPS = {
      income_proof_action: 'Income proof',
      residency_proof_action: 'Residency proof',
      id_proof_action: 'Identity proof',
      disability_certification_action: 'Disability certification'
    }.freeze
    ACTIONS_NEEDING_A_FILE = %w[accept approved upload_only].freeze
    # Each group's document field; its action, reasons, and retained upload share this prefix.
    DOCUMENT_KEYS = PROOF_FILE_GROUPS.keys.map { |action| action.to_s.delete_suffix('_action') }.freeze

    PROOF_WORKFLOW_FIELDS = %i[
      income_proof_action residency_proof_action id_proof_action disability_certification_action
      income_proof_rejection_reason income_proof_custom_rejection_reason
      residency_proof_rejection_reason residency_proof_custom_rejection_reason
      id_proof_rejection_reason id_proof_custom_rejection_reason
      disability_certification_rejection_reason disability_certification_custom_rejection_reason
    ].freeze

    APPLICATION_FIELDS = %i[
      household_size annual_income maryland_resident self_certify_disability
      certifying_professional_name certifying_professional_phone certifying_professional_fax
      certifying_professional_email terms_accepted information_verified
      disability_information_release_authorized
      alternate_contact_name alternate_contact_phone alternate_contact_email alternate_contact_relationship_type
    ].freeze

    def new
      @paper_application = {
        application: Application.new,
        guardian_attributes: Users::Constituent.new,
        applicant_attributes: {},
        constituent: Users::Constituent.new,
        show_create_new_adult: false
      }

      @show_create_guardian_form = params[:show_create_guardian_form].present?
      @applicant_type = params[:applicant_type].presence || (@show_create_guardian_form ? 'dependent' : 'self')
      @restored_from_submission = false
      @selected_guardian = nil
      @selected_dependent = nil
    end

    def create
      log_file_and_form_params
      service_params = paper_application_processing_params

      # The service owns identity review and applicant creation.
      service = Applications::PaperApplicationService.new(
        params: service_params,
        admin: current_user,
        quick_created_portal_user_ids: quick_created_portal_user_ids
      )

      service_result = service.create

      if service_result
        # Confirm the commit before generate_success_message queries proof_reviews.
        # Another database error must not replace the warning with a 500 response.
        return handle_unconfirmed_commit_response(service.warning_message) unless service.commit_confirmed?

        # Retain quick-create markers until commit is confirmed.
        # Unconfirmed writes skip the notices and access warnings that consume these markers.
        clear_quick_created_portal_user_markers!

        success_message = generate_success_message(service.application)
        # Surface callback and follow-up warnings as well as reconciliation failures.
        if service.warning_message.present?
          handle_reconciliation_warning_response(
            application: service.application,
            success_message: success_message,
            warning_message: service.warning_message,
            commit_confirmed: true
          )
        else
          handle_success_response(
            html_redirect_path: admin_application_path(service.application),
            html_message: success_message,
            turbo_message: success_message,
            turbo_redirect_path: admin_application_path(service.application)
          )
        end
      else
        Rails.logger.info "[PaperApplicationsController] Handling service failure, request format: #{request.format}"

        # The service owns commit classification. A false result restores the form with the error.
        # Do not infer commit state from service.application.persisted?.
        handle_service_failure(service)
      end
    end

    def dependent_form
      if params[:dependent_id].present?
        @dependent = User.find_by(id: params[:dependent_id])
        @mode = :edit
      else
        @dependent = nil
        @mode = :new
      end

      # Update the frame contents so later dependent selections can reuse the same Turbo Frame.
      render turbo_stream: turbo_stream.update(
        'dependent_info_form',
        partial: 'admin/paper_applications/dependent_form',
        locals: { dependent: @dependent, mode: @mode }
      )
    end

    def recipient_preference
      recipient = resolve_notification_recipient_for_lookup(
        recipient_id: params[:id],
        email: params[:email]
      )

      render json: {
        found: recipient.present?,
        recipient_id: recipient&.id,
        communication_preference: recipient&.effective_communication_preference&.to_s
      }
    end

    # Income rejection sends a notice without creating an application.
    def send_rejection_notification
      unless FeatureFlag.income_proof_required?
        redirect_to admin_applications_path, alert: 'Income rejection is not available when income collection is disabled.'
        return
      end

      constituent_params = build_constituent_params_for_notification
      notification_params = build_notification_params
      recipient = resolve_constituent_notification_recipient(constituent_params)

      unless recipient && params[:recipient_confirmed] == '1'
        return render_rejection_error('Confirm the applicant and recipient against the paper application before sending.')
      end

      delivery_method = notification_params[:communication_preference]
      return render_rejection_error('Choose Email or Printed Letter before sending.') unless %w[email letter].include?(delivery_method)

      if delivery_method == 'letter'
        return render_rejection_error('Cannot queue a mailed letter without an existing constituent account.') unless recipient.is_a?(User)

        unless EmailDelivery::Routing.postal_recipient(recipient).complete_mailing_address?
          return render_rejection_error(EmailDelivery::ControlPanel.reason_text(:incomplete_mailing_address))
        end
      end

      # No application exists to own this audit event. It comes first so no notice goes out unrecorded.
      rejection = log_income_threshold_rejection(constituent_params, notification_params)
      if delivery_method == 'letter'
        receipt = queue_rejection_letter(recipient, notification_params, rejection)
        return redirect_to admin_paper_rejection_letter_path(receipt), status: :see_other
      end

      ApplicationNotificationsMailer.income_threshold_exceeded(
        recipient,
        notification_params
      ).deliver_later

      success_message = 'Rejection notification has been sent'

      handle_success_response(
        html_redirect_path: admin_applications_path,
        html_message: success_message,
        turbo_message: success_message,
        turbo_redirect_path: admin_applications_path
      )
    end

    private

    # Avoid record reads after failed commit verification.
    # Route to the list with a warning because application creation remains unconfirmed.
    def handle_unconfirmed_commit_response(warning_message)
      alert = warning_message.presence ||
              'The application may have been created, but that could not be confirmed. Check the ' \
              'applications list before entering it again -- submitting again could create a duplicate.'

      respond_to do |format|
        format.html { redirect_to admin_applications_path, flash: { alert: alert } }
        format.turbo_stream do
          redirect_to admin_applications_path, status: :see_other, flash: { alert: alert }
        end
      end
    end

    def handle_reconciliation_warning_response(application:, success_message:, warning_message:, commit_confirmed: true)
      # Keep the guard for callers that supply an unconfirmed commit.
      return handle_unconfirmed_commit_response(warning_message) unless commit_confirmed

      respond_to do |format|
        format.html do
          redirect_to admin_application_path(application),
                      flash: { notice: success_message, alert: warning_message }
        end

        format.turbo_stream do
          redirect_to admin_application_path(application),
                      status: :see_other,
                      flash: { notice: success_message, alert: warning_message }
        end
      end
    end

    def calculate_income_threshold(household_size)
      threshold_result = IncomeThresholdCalculationService.new(household_size).call
      threshold_result.success? ? threshold_result.data[:threshold] : 0
    end

    def calculate_income_threshold_from_params(notification_params)
      household_size = notification_params['household_size'] || notification_params[:household_size]
      calculate_income_threshold(household_size)
    end

    def log_audit_event(application)
      AuditEventService.log(
        action: 'application_rejected_income_threshold',
        actor: Current.user,
        auditable: application,
        metadata: audit_metadata(application)
      )
    end

    def log_income_threshold_rejection(constituent_params, notification_params)
      AuditEventService.log(
        action: 'income_threshold_rejection_no_application',
        actor: Current.user,
        auditable: nil,
        metadata: {
          constituent_name: "#{constituent_params['first_name']} #{constituent_params['last_name']}",
          constituent_email: constituent_params['email'],
          income: notification_params['annual_income'],
          household_size: notification_params['household_size'],
          threshold: calculate_income_threshold_from_params(notification_params)
        }
      )
    end

    def audit_metadata(application)
      {
        income: application.annual_income,
        household_size: application.household_size,
        threshold: calculate_income_threshold(application.household_size)
      }
    end

    def handle_service_failure(service, existing_application = nil)
      error_msg = if service.errors.any?
                    service.errors.join('; ')
                  else
                    'An unexpected error occurred.'
                  end
      Rails.logger.error "[ADMIN_OPERATION] Paper application operation failed: #{service.class.name}"

      repopulate_form_data(service, existing_application)

      handle_error_response(
        html_render_action: (existing_application ? :edit : :new),
        error_message: error_msg
      )
    end

    def repopulate_form_data(service, existing_application)
      submitted_params = build_submitted_params
      @identity_review = service.identity_review
      @uploaded_proofs = retained_uploads(existing_application)

      constituent = rebuilt_constituent(service, existing_application, submitted_params)
      application = rebuilt_application(service, existing_application, submitted_params)

      restore_applicant_branch_state(submitted_params)

      @paper_application = {
        application: application,
        constituent: constituent,
        guardian_user_for_app: service.guardian_user_for_app,
        applicant_attributes: submitted_params[:applicant_attributes] || {},
        guardian_attributes: rebuilt_guardian_attributes(submitted_params),
        submitted_params: submitted_params,
        show_create_new_adult: show_create_new_adult_from?(submitted_params)
      }
    end

    # fields_for requires model readers. Rebuild a Constituent instead of passing the submitted hash.
    def rebuilt_guardian_attributes(submitted_params)
      submitted = submitted_params[:guardian_attributes]
      return Users::Constituent.new if submitted.blank?

      Users::Constituent.new.tap { |guardian| guardian.assign_attributes(submitted) }
    end

    def rebuilt_constituent(service, existing_application, submitted_params)
      constituent = service.constituent || existing_application&.user || Users::Constituent.new
      # Submitted values take precedence over persisted values on a retry.
      constituent.assign_attributes(submitted_params[:constituent]) if submitted_params[:constituent].present?
      # The form submits disability flags under applicant_attributes, but the user owns these columns.
      # Exclude self_certify_disability, which belongs to Application.
      constituent.assign_attributes(user_owned_disability_attributes(submitted_params))
      constituent
    end

    def rebuilt_application(service, existing_application, submitted_params)
      application = service.application || existing_application || Application.new
      application.assign_attributes(submitted_params[:application]) if submitted_params[:application].present?
      # The form submits self_certify_disability under applicant_attributes, but Application owns the column.
      # Restore it from the submission even when constituent processing fails before an application exists.
      certification = submitted_self_certification(submitted_params)
      application.self_certify_disability = certification unless certification.nil?
      application
    end

    # Restore the branch before its guardian and dependent controls render.
    def restore_applicant_branch_state(submitted_params)
      # Locked radios are omitted from retry submissions. Infer the branch from the guardian selection, as the writer
      # does.
      @applicant_type = submitted_params[:applicant_type].presence ||
                        (inferred_dependent_application_from(submitted_params) ? 'dependent' : 'self')
      @show_create_guardian_form = submitted_params[:show_create_guardian_form].present? ||
                                   creating_guardian_inline?(submitted_params)
      # Prevent the adult picker from overwriting submitted corrections with on-file values.
      @restored_from_submission = true
      # The guardian picker populates this display only on selection. Supply the on-file record for retry rendering.
      @selected_guardian = User.find_by(id: submitted_params[:guardian_id])
      # The identity banner must name the existing dependent that the next POST will reuse.
      @selected_dependent = User.find_by(id: submitted_params[:dependent_id])
      @proofs_needing_reattachment = proof_groups_needing_reattachment(submitted_params)
    end

    # Keep usable uploads across validation and identity review. Errors report a refused file.
    def retained_uploads(existing_application)
      DOCUMENT_KEYS.index_with do |key|
        UploadedDocument.retained(params, record: existing_application || Application, field: key, scan_owner: current_user)
      end.compact
    end

    def proof_groups_needing_reattachment(submitted_params)
      PROOF_FILE_GROUPS.filter_map do |field, label|
        key = field.to_s.delete_suffix('_action')
        label if ACTIONS_NEEDING_A_FILE.include?(submitted_params[field]) && !@uploaded_proofs.key?(key)
      end
    end

    def creating_guardian_inline?(submitted_params)
      @applicant_type == 'dependent' &&
        submitted_params[:guardian_attributes].present? &&
        submitted_params[:guardian_id].blank?
    end

    # Absent input returns nil so a fresh form keeps its existing self-certification value.
    def submitted_self_certification(submitted_params)
      submitted = submitted_params[:applicant_attributes]
      return nil if submitted.blank?

      value = submitted.to_h.symbolize_keys[:self_certify_disability]
      value.nil? ? nil : ActiveModel::Type::Boolean.new.cast(value)
    end

    def user_owned_disability_attributes(submitted_params)
      submitted = submitted_params[:applicant_attributes]
      return {} if submitted.blank?

      submitted.to_h.symbolize_keys.slice(*(USER_DISABILITY_FIELDS & Users::Constituent.column_names.map(&:to_sym)))
    end

    def build_submitted_params
      params.permit(
        :applicant_type, :relationship_type, :guardian_id, :dependent_id,
        :existing_constituent_id, :identity_review_receipt, :identity_candidate_id, :identity_determination,
        :identity_rationale, :contact_info_mode, :contact_info_verified,
        :no_email_address, :no_phone_number,
        :guardian_no_email_address, :guardian_no_phone_number,
        :email_strategy, :phone_strategy, :address_strategy,
        :use_guardian_email, :use_guardian_phone, :use_guardian_address,
        # Proof decisions are workflow inputs, not model attributes. Restore each action with its rejection reason and
        # custom text.
        *PROOF_WORKFLOW_FIELDS,
        # Restore these flags to keep provider and income requirements suppressed on retry.
        :no_certifying_professional_information, :no_income_information, :show_create_guardian_form,
        application: APPLICATION_FIELDS,
        applicant_attributes: USER_DISABILITY_FIELDS,
        constituent: (USER_BASE_FIELDS + DEPENDENT_BASE_FIELDS + USER_DISABILITY_FIELDS),
        guardian_attributes: (USER_BASE_FIELDS + USER_DISABILITY_FIELDS)
      ).to_h.with_indifferent_access
    end

    def show_create_new_adult_from?(submitted_params)
      submitted_params[:applicant_type] == 'self' &&
        submitted_params[:existing_constituent_id].blank? &&
        submitted_params[:constituent].present?
    end

    def log_file_and_form_params
      Rails.logger.debug { "income_proof present: #{params[:income_proof].present?}" }
      Rails.logger.debug { "residency_proof present: #{params[:residency_proof].present?}" }
      nil unless params[:income_proof].present? && params[:income_proof].respond_to?(:original_filename)
    end

    def generate_success_message(application)
      if application.proof_reviews.where(status: :rejected).any?
        rejected_proofs = []
        rejected_proofs << 'income' if application.income_proof_status_rejected?
        rejected_proofs << 'residency' if application.residency_proof_status_rejected?
        rejected_proofs << 'ID' if application.id_proof_status_rejected?

        if rejected_proofs.any?
          message = "Paper application successfully submitted with #{rejected_proofs.length} rejected "
          message += rejected_proofs.length == 1 ? 'proof' : 'proofs'
          message += ": #{rejected_proofs.to_sentence(locale: :en)}."
          return message
        end
      end
      'Paper application successfully submitted.'
    end

    def paper_application_processing_params
      permitted = permitted_paper_params

      service_params = base_params_from(permitted)
      apply_strategies!(service_params, permitted)
      disability_attrs = merge_application_and_disabilities!(service_params, permitted)
      merge_user_params!(service_params, permitted, disability_attrs)
      add_proof_params_from!(service_params, permitted)

      service_params
    end

    def inferred_dependent_application_from(permitted)
      return false if permitted[:guardian_id].blank? && permitted[:guardian_attributes].blank?

      # Existing-dependent forms omit identity fields. dependent_id can identify this branch without a submitted name.
      permitted[:dependent_id].present? || permitted.dig(:constituent, :first_name).present?
    end

    def permitted_paper_params
      params.permit(
        :relationship_type, :guardian_id, :dependent_id, :applicant_type, :existing_constituent_id,
        :identity_review_receipt, :identity_candidate_id, :identity_determination, :identity_rationale, :contact_info_mode, :contact_info_verified,
        :email_strategy, :phone_strategy, :address_strategy,
        :use_guardian_email, :use_guardian_phone, :use_guardian_address,
        :no_email_address,
        :no_phone_number,
        :guardian_no_email_address,
        :guardian_no_phone_number,
        :income_proof_action, :income_proof, :income_proof_signed_id,
        :no_income_information,
        :income_proof_rejection_reason, :income_proof_custom_rejection_reason,
        :residency_proof_action, :residency_proof, :residency_proof_signed_id,
        :residency_proof_rejection_reason, :residency_proof_custom_rejection_reason,
        :id_proof_action, :id_proof, :id_proof_signed_id,
        :id_proof_rejection_reason, :id_proof_custom_rejection_reason,
        :disability_certification_action, :disability_certification, :disability_certification_signed_id,
        :disability_certification_rejection_reason, :disability_certification_custom_rejection_reason,
        :no_certifying_professional_information,
        application: APPLICATION_FIELDS,
        applicant_attributes: USER_DISABILITY_FIELDS,
        constituent: (USER_BASE_FIELDS + DEPENDENT_BASE_FIELDS + USER_DISABILITY_FIELDS),
        guardian_attributes: (USER_BASE_FIELDS + USER_DISABILITY_FIELDS)
      ).to_h.with_indifferent_access
    end

    def base_params_from(permitted)
      base = permitted.slice(
        :relationship_type, :guardian_id, :dependent_id, :no_certifying_professional_information, :no_income_information,
        :existing_constituent_id, :identity_review_receipt, :identity_candidate_id, :identity_determination,
        :identity_rationale, :contact_info_mode, :contact_info_verified,
        :no_email_address, :no_phone_number,
        :guardian_no_email_address, :guardian_no_phone_number
      )
      base[:applicant_type] = compute_applicant_type(permitted)
      # Quick-create owns new guardians. Preserve a marker so the final writer can explain an unsaved-guardian refusal.
      base[:unsaved_guardian_present] = submitted_guardian_attributes_present?(permitted)
      base
    end

    def compute_applicant_type(permitted)
      return 'dependent' if inferred_dependent_application_from(permitted)

      raw = permitted[:applicant_type].presence
      # Locked dependent radios are omitted from submission. Unsaved guardian fields imply dependent only when no
      # applicant type is explicit.
      raw = 'dependent' if raw.blank? && submitted_guardian_attributes_present?(permitted)
      raw ||= 'self'

      # An applicant type of 'guardian' with no guardian or dependent ID means self.
      return 'self' if raw == 'guardian' && permitted[:guardian_id].blank? && permitted[:dependent_id].blank?

      raw
    end

    def submitted_guardian_attributes_present?(permitted)
      attributes = permitted[:guardian_attributes]
      attributes.present? && attributes.to_h.values.any?(&:present?)
    end

    def apply_strategies!(service_params, permitted)
      dependent = service_params[:applicant_type] == 'dependent'

      service_params[:email_strategy] = determine_strategy(permitted, :email_strategy, :use_guardian_email, dependent)
      service_params[:phone_strategy] = determine_strategy(permitted, :phone_strategy, :use_guardian_phone, dependent)
      service_params[:address_strategy] = determine_strategy(permitted, :address_strategy, :use_guardian_address, dependent)
    end

    def determine_strategy(permitted, strategy_key, checkbox_key, dependent)
      return permitted[strategy_key] if permitted[strategy_key].present?
      return 'dependent' unless dependent

      to_boolean(permitted[checkbox_key]) ? 'guardian' : 'dependent'
    end

    def merge_application_and_disabilities!(service_params, permitted)
      app = (permitted[:application] || {}).dup
      disability_attrs = (permitted[:applicant_attributes] || {}).dup
      app[:self_certify_disability] = disability_attrs.delete(:self_certify_disability) if disability_attrs.key?(:self_certify_disability)
      service_params[:application] = app
      disability_attrs
    end

    def merge_user_params!(service_params, permitted, disability_attrs)
      constituent_attrs = (permitted[:constituent] || {}).dup
      service_params[:constituent] = constituent_attrs.deep_merge(disability_attrs)
    end

    def add_proof_params_from!(service_params, permitted)
      DOCUMENT_KEYS.each do |key|
        %W[#{key}_action #{key}_rejection_reason #{key}_custom_rejection_reason].each do |name|
          service_params[name] = permitted[name]
        end
        %W[#{key} #{key}_signed_id].each do |name|
          service_params[name] = permitted[name] if permitted[name].present?
        end
      end
    end

    # The page behind the open dialog is inert. Keep the error with the form it describes.
    def render_rejection_error(message)
      respond_to do |format|
        format.html { redirect_to admin_applications_path, alert: message }
        format.turbo_stream do
          error = turbo_stream.update('paper-rejection-errors', partial: 'shared/inline_error', locals: { message: message })
          render turbo_stream: error, status: :unprocessable_content
        end
      end
    end

    def build_constituent_params_for_notification
      constituent_params = params.permit(
        :id, :first_name, :last_name, :email, :dependent_email, :phone, :communication_preference
      ).to_h

      constituent_params['email'] = normalized_contact_email(constituent_params['email']) ||
                                    normalized_contact_email(constituent_params['dependent_email'])
      constituent_params['dependent_email'] = normalized_contact_email(constituent_params['dependent_email'])
      constituent_params
    end

    def build_notification_params
      params.permit(:household_size, :annual_income, :communication_preference, :additional_notes).to_h
    end

    def resolve_constituent_notification_recipient(details)
      email = details['email']
      return if details['dependent_email'].present? && details['dependent_email'] != email
      return if details.values_at('first_name', 'last_name').any?(&:blank?)

      recipient = resolve_notification_recipient_for_lookup(recipient_id: details['id'], email: email)
      if recipient
        return unless recipient_matches?(recipient, details, email)

        return recipient
      end

      # New paper applicants may not have an account. Refuse a failed selection
      # or conflicting stored contact instead of falling back to a typed address.
      return if details['id'].present? || !User.real_email_address?(email)
      return if User.find_by_email(email) || User.exists?(dependent_email: email)

      details
    end

    def recipient_matches?(recipient, details, email)
      return false unless recipient.first_name.squish.casecmp?(details['first_name'].squish)
      return false unless recipient.last_name.squish.casecmp?(details['last_name'].squish)
      return false if email.present? && normalized_contact_email(recipient.effective_email) != email

      requested_letter_delivery?(details) || User.real_email_address?(email)
    end

    def resolve_notification_recipient_for_lookup(recipient_id:, email:)
      candidates = Users::Constituent.in_standing
      return candidates.find_by(id: recipient_id) if recipient_id.present?

      normalized = normalized_contact_email(email)
      candidates.find_by(email: normalized) if User.real_email_address?(normalized)
    end

    def normalized_contact_email(value)
      User.normalize_email(value)
    end

    def requested_letter_delivery?(source_params)
      notification_delivery_preference(source_params) == 'letter'
    end

    def notification_delivery_preference(source_params)
      preference = source_params[:communication_preference] || source_params['communication_preference']
      preference.to_s.strip.downcase.presence
    end

    def queue_rejection_letter(recipient, notification_params, rejection)
      receipt = NotificationService.create_and_deliver!(
        type: Notification::PAPER_REJECTION_LETTER_ACTION, recipient: current_user, actor: current_user, notifiable: recipient,
        deliver: false, channel: :letter, metadata: { rejection_event_id: rejection.id }
      )
      denial, context = EmailDelivery.issuance('ApplicationNotificationsMailer#income_threshold_exceeded', channel: :letter, notification_id: receipt.id)
      return receipt if denial

      mail = ApplicationNotificationsMailer.income_threshold_exceeded(recipient, notification_params)
      outcome = EmailDelivery.deliver_later(mail, context: context.merge('channel' => 'letter'))
      receipt.mark_delivery_failed!(EmailDelivery::NotAccepted.new, channel: :letter) if outcome == :enqueue_failed
      receipt
    end
  end
end
