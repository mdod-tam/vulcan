# frozen_string_literal: true

module Admin
  class UsersController < BaseController
    include ParamCasting
    include UserServiceIntegration
    include PaperQuickCreatePortalMarkers

    DependentSummary = Struct.new(
      :id,
      :name,
      :date_of_birth,
      :city,
      :state,
      :last_app,
      :last_app_status,
      :last_app_date,
      :has_active_app,
      :eligible_date,
      :eligible_now,
      :relationship_types
    )

    VALID_USER_TYPES = {
      'Admin' => 'Users::Administrator',
      'Administrator' => 'Users::Administrator',
      'Evaluator' => 'Users::Evaluator',
      'Constituent' => 'Users::Constituent',
      'Vendor' => 'Users::Vendor',
      'Trainer' => 'Users::Trainer'
    }.freeze

    # The paper intake forms search for these two roles only. Each picks its candidates in SQL, so the limit counts
    # only eligible users. Any other role finds nothing.
    PAPER_SEARCH_CANDIDATES = { 'constituent' => :paper_applicant_candidates, 'guardian' => :paper_guardian_candidates }.freeze

    USER_RELATIONSHIP_PRELOADS = [
      { guardian_relationships_as_guardian: :dependent_user, guardian_relationships_as_dependent: :guardian_user }
    ].freeze

    def index
      if turbo_frame_request_for_search_results?
        handle_search_frame_request
        return
      end

      load_user_metrics
      load_access_review if params[:access_review].present? && request.format.html?

      filtered_scope = apply_user_filters(User.preload(*USER_RELATIONSHIP_PRELOADS))
      @pagy, @users = paginate_or_first_page(filtered_scope)
      preload_dependent_contact_guardians(@users)
      ActiveRecord::Associations::Preloader.new(
        records: @users.select { |user| user.grantable_capabilities.any? }, associations: :role_capabilities
      ).call

      respond_to do |format|
        format.html
        format.json { render json: @users.as_json(only: %i[id first_name last_name email]) }
      end
    end

    def show
      @user = User.preload(*USER_RELATIONSHIP_PRELOADS).find(params.expect(:id))
      preload_dependent_contact_guardians([@user], include_phone: true)
      ActiveRecord::Associations::Preloader.new(
        records: [@user, *@user.guardian_relationships_as_guardian.map(&:dependent_user)], associations: :applications
      ).call
      load_application_summaries
      @contact_delivery_attention = EmailDelivery::Visibility.contact_attention(@user)
      @access_events = @user.audit_events.where(action: %w[capability_granted capability_removed
                                                           admin_user_mfa_tokens_blocked admin_user_mfa_tokens_deleted])
                            .includes(:user).order(created_at: :desc, id: :desc).limit(25)
    end

    def load_application_summaries
      users = [@user, *@user.guardian_relationships_as_guardian.map(&:dependent_user)]
      @application_lists = users.to_h do |user|
        [user.id, user.applications.sort_by { |application| [application.application_date || Date.new(1), application.id] }.reverse]
      end
      @active_applications = @application_lists.transform_values { |applications| applications.find(&:workflow_active?) }
      approved_ids = @application_lists.values.flatten.select(&:status_approved?).map(&:id)
      @approval_changes = ApplicationStatusChange.where(application_id: approved_ids, to_status: 'approved')
                                                 .order(:changed_at, :id).index_by(&:application_id)
      @latest_vouchers = Voucher.where(application_id: approved_ids).order(:issued_at, :id).index_by(&:application_id)
    end
    private :load_application_summaries

    def edit
      @user = User.find(params[:id])
      @contact_verification = {}
      @pending_contact_change = ContactChangeRequest.unresolved.where(user_id: @user.id).order(created_at: :desc).take
    end

    def create
      response.headers['Cache-Control'] = 'no-store'
      service = Applications::PaperGuardianQuickCreateService.new(
        attrs: user_create_params.to_h,
        request_params: params,
        admin: current_user,
        submitted_token: params[:identity_review_receipt],
        selected_candidate_id: params[:selected_candidate_id]
      )
      result = Current.set(paper_context: true) { service.call }

      if result.success?
        user = result.data.fetch(:user)
        store_quick_created_portal_user_marker!(user) if result.data[:created]
        return render json: guardian_quick_create_success_payload(user, result.data[:state])
      end

      render partial: 'admin/paper_applications/guardian_review', formats: [:html], content_type: 'text/html',
             locals: { review: service.review, message: result.message, submitted: params },
             status: :unprocessable_content
    end

    def search
      prepare_paper_search(frame_id: params[:frame_id].presence || "#{params[:role]}_search_results")
      render 'admin/users/search'
    end

    # Access changes answer with Turbo Streams: a confirmation dialog when removing access would strand open
    # work, otherwise the refreshed row and flash. Refusals and stale impact answer 422 so the dialog stays open.
    def update_role
      role_class = role_class_for(params[:role])
      return render_access_refusal("Invalid role specified: '#{params[:role]}'. Please select a valid role.") unless role_class

      change_access(Users::CapabilityWriter::Intent.change_role(role_class))
    end

    def update_capabilities
      capability = params[:capability].to_s
      intent = to_boolean(params[:enabled]) ? Users::CapabilityWriter::Intent.grant(capability) : Users::CapabilityWriter::Intent.revoke(capability)
      change_access(intent)
    end

    # Share User locks with merge. If merge commits first, reject the retired profile.
    # If this edit locks first, merge waits for the updated contact values.
    def update
      @user = User.find(params[:id])
      @contact_verification = contact_verification_params.to_h
      contact_changes = []
      changed_contact = false

      ActiveRecord::Base.transaction do
        locked_users = User.lock_for_merge_integrity!(@user, current_user)
        locked_user = locked_users.fetch(@user.id)
        locked_actor = locked_users.fetch(current_user.id)

        unless locked_actor.admin? && locked_actor.public_login_active?
          redirect_to admin_user_path(locked_user), alert: 'Your admin session is no longer eligible for this action.'
          raise ActiveRecord::Rollback
        end

        if locked_user.merged?
          redirect_to admin_user_path(locked_user), alert: 'This record is no longer an eligible active record.'
          raise ActiveRecord::Rollback
        end

        @user = locked_user
        attributes = admin_user_params.to_h.stringify_keys
        changed_contact = Users::ContactChange.primary_attributes_changed?(@user, attributes)
        if changed_contact
          contact_changes = Users::ContactChange.new(user: @user, actor: locked_actor, session: current_session,
                                                     token: presented_session_token)
                                                .staff_update!(attributes, verification: contact_verification_params)
          @user.reload
        end
        if changed_contact || @user.update(admin_user_params)
          AuditEventService.log(
            action: 'user_updated',
            actor: locked_actor,
            auditable: @user,
            metadata: {
              admin_id: locked_actor.id,
              admin_name: locked_actor.full_name
            }
          )
        else
          render :edit, status: :unprocessable_content
          raise ActiveRecord::Rollback
        end
      end
      return if performed?

      redirect_after_user_update(contact_changes, changed_contact: changed_contact)
    rescue Session::AuthenticationRequired
      redirect_to new_reauthentication_path(return_to: edit_admin_user_path(@user)),
                  alert: 'Confirm your identity before changing account contact information.', status: :see_other
    rescue ContactChangeRequest::Refused
      render_contact_refusal
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
      render_contact_refusal('The contact change could not be saved. Check the contact and verification details. No changes were saved.')
    end

    def destroy_mfa_tokens
      @user = User.find(params[:id])

      if @user.system_audit_account?
        AuditEventService.log(
          action: 'admin_user_mfa_tokens_blocked',
          actor: current_user,
          auditable: @user,
          metadata: user_audit_metadata(@user).merge(
            admin_id: current_user.id,
            admin_name: current_user.full_name,
            reason: 'system_user'
          )
        )
        redirect_to admin_user_path(@user), alert: 'You cannot delete MFA tokens for the system user.'
        return
      end

      credential_counts = nil
      sessions_count = nil

      User.transaction do
        users = User.lock_for_merge_integrity!(@user, current_user)
        @user = users.fetch(@user.id)
        actor = users.fetch(current_user.id)
        current_session.require_recent_authentication!(token: presented_session_token, user: actor)
        raise Session::AuthenticationRequired unless actor.admin?

        if @user.admin?
          AuditEventService.log(action: 'admin_user_mfa_tokens_blocked', actor: actor, auditable: @user,
                                metadata: { reason: 'admin_target', operation_id: SecureRandom.uuid })
          redirect_to admin_user_path(@user), alert: 'Use the supervised recovery process for administrator accounts.'
          next
        end

        credential_counts = mfa_credential_counts(@user)
        sessions_count = @user.sessions.count
        @user.advance_security_version!
        ContactChangeRequest.unresolved.where(user_id: @user.id).find_each { |change| change.update!(canceled_at: Time.current) }
        @user.webauthn_credentials.find_each(&:destroy!)
        @user.totp_credentials.find_each(&:destroy!)
        @user.sms_credentials.find_each(&:destroy!)
        @user.sessions.find_each(&:destroy!)

        AuditEventService.log(
          action: 'admin_user_mfa_tokens_deleted',
          actor: current_user,
          auditable: @user,
          metadata: user_audit_metadata(@user).merge(
            admin_id: current_user.id,
            admin_name: current_user.full_name,
            deleted_mfa_credentials: credential_counts,
            deleted_sessions_count: sessions_count
          )
        )
      end

      return if performed?

      if credential_counts.values.sum.positive?
        redirect_to admin_user_path(@user), notice: "Deleted MFA tokens for #{@user.full_name}."
      else
        redirect_to admin_user_path(@user), notice: "No MFA tokens were found for #{@user.full_name}."
      end
    rescue Session::AuthenticationRequired
      redirect_to new_reauthentication_path(return_to: admin_user_path(@user)),
                  alert: 'Confirm your identity before deleting MFA tokens.'
    end

    def deactivate
      change_login_status(:deactivate!)
    end

    def reactivate
      change_login_status(:reactivate!)
    end

    def constituents
      @q = params[:q]
      scope = Users::Constituent.joins(:applications)
                                .where(applications: { status: [Application.statuses[:rejected], Application.statuses[:archived]] })
                                .group('users.id')

      if @q.present?
        scope = scope.where("first_name ILIKE :q OR last_name ILIKE :q OR (first_name || ' ' || last_name) ILIKE :q",
                            q: "%#{@q}%")
      end

      @users = scope.order(:last_name)
    end

    def history
      @user = User.find(params[:id])
      @applications = @user.applications.order(application_date: :desc)
    end

    def dependents
      @guardian = User.preload(:guardian_relationships_as_guardian, dependents: :applications).find(params.expect(:id))
      waiting_period_years = Policy.waiting_period_years
      @dependents = build_dependent_summaries(@guardian, waiting_period_years)

      respond_to do |format|
        format.html { render 'admin/users/dependents' }
        format.json { render json: dependents_json_response(@guardian, waiting_period_years) }
      end
    rescue ActiveRecord::RecordNotFound
      @guardian = nil
      @dependents = []
      respond_to do |format|
        format.html { render 'admin/users/dependents', status: :ok }
        format.json { render json: { guardian_id: nil, dependents: [] }, status: :ok }
      end
    end

    # The latest application can belong to this user or a dependent.
    def last_application_values
      user = User.find(params[:id])

      candidate_apps = Application.where(user_id: [user.id] + user.dependents.pluck(:id))
                                  .order(application_date: :desc)
      last_app = candidate_apps.first

      if last_app
        render json: {
          success: true,
          application_id: last_app.id,
          application_date: last_app.application_date,
          applicant_name: last_app.user&.full_name,
          household_size: last_app.household_size,
          annual_income: last_app.annual_income,
          maryland_resident: last_app.maryland_resident,
          certifying_professional_name: last_app.certifying_professional_name,
          certifying_professional_phone: last_app.certifying_professional_phone,
          certifying_professional_fax: last_app.certifying_professional_fax,
          certifying_professional_email: last_app.certifying_professional_email
        }
      else
        render json: { success: true, application_id: nil }
      end
    end

    # Adult prefill uses only the applicant's own applications.
    def adult_application_context
      user = User.find_by(id: params[:id])
      return render json: { success: false, error: 'Not found' }, status: :not_found unless user&.paper_applicant_candidate?

      last_app = user.applications.max_by { |application| application.application_date || Date.new(1) }
      eligibility = adult_eligibility_context(user)
      product_names = last_app&.purchased_products&.map(&:name) || []

      render json: {
        success: true,
        user: adult_user_attributes(user),
        last_application_date: last_app&.application_date,
        product_names: product_names,
        **eligibility,
        household_size: last_app&.household_size,
        annual_income: last_app&.annual_income,
        certifying_professional_name: last_app&.certifying_professional_name,
        certifying_professional_phone: last_app&.certifying_professional_phone,
        certifying_professional_fax: last_app&.certifying_professional_fax,
        certifying_professional_email: last_app&.certifying_professional_email
      }
    end

    private

    def render_contact_refusal(message = nil)
      @user.reload
      if @user.admin?
        message = 'Administrators must update their own contact details.'
      elsif @user.synthetic_dependent_account?
        message = 'Use Correct dependent correspondence to change delivery details.'
      else
        @user.assign_attributes(admin_user_params)
      end
      @user.errors.add(:base, message || 'Verify identity and contact ownership and include a verification method and case reference.')
      render :edit, status: :unprocessable_content
    end

    def redirect_after_user_update(changes, changed_contact:)
      if enqueue_contact_change_notices(changes)
        redirect_to admin_user_path(@user), notice: t('.user_update_pass'), status: changed_contact ? :see_other : :found
      else
        redirect_to admin_user_path(@user),
                    alert: 'User was saved, but contact security notices could not be confirmed as queued. Review delivery status before retrying.',
                    status: :see_other
      end
    end

    def enqueue_contact_change_notices(changes)
      changes.map do |change|
        change.enqueue_deliveries!
        change.reload.completion_notices_queued?
      rescue StandardError => e
        Rails.logger.warn("Saved staff contact notice enqueue could not be confirmed: #{e.class.name}")
        false
      end.all?
    end

    def load_user_metrics
      @user_counts_by_role = User.group(:type).count
      @needs_review_count = User.where(needs_duplicate_review: true).count
      @guardian_count = GuardianRelationship.select(:guardian_id).distinct.count
      @dependent_count = GuardianRelationship.select(:dependent_id).distinct.count
      @total_users_count = User.count
    end

    # The service logs a failed filter. The results frame shows the warning, because the filter form updates only
    # that frame, and the list is unfiltered and in the default order.
    def apply_user_filters(scope)
      result = Users::FilterService.new(scope, params).apply_filters
      return result.data if result.success?

      @filter_failed = true
      scope.order(:type, :last_name, :first_name)
    end

    def handle_search_frame_request
      prepare_paper_search(frame_id: params[:turbo_frame_id])
      render partial: 'admin/users/user_search_results_list', locals: { users: @users, role: @role_filter }
    end

    def prepare_paper_search(frame_id:)
      @q = params[:q]
      @role_filter = params[:role]
      @frame_id = frame_id
      @users = @q.present? ? users_for_paper_search(@q, @role_filter, limit: 10) : []
    end

    def turbo_frame_request_for_search_results?
      turbo_frame_request_id&.end_with?('_search_results') || params[:turbo_frame_id]&.end_with?('_search_results')
    end

    def change_login_status(action)
      @user = User.find(params.expect(:id))
      @user.public_send(action, actor: current_user)
      notice = if action == :deactivate!
                 'User deactivated. History was preserved and sessions were revoked.'
               else
                 'User reactivated. The user can sign in again.'
               end
      redirect_to admin_user_path(@user), notice: notice
    rescue ActiveRecord::RecordInvalid => e
      alert = if e.record.is_a?(User) && e.record.id == @user.id
                e.record.errors.full_messages.to_sentence
              else
                'The account status could not be changed. No changes were saved.'
              end
      redirect_to admin_user_path(@user), alert: alert
    end

    def mfa_credential_counts(user)
      {
        webauthn_credentials: user.webauthn_credentials.count,
        totp_credentials: user.totp_credentials.count,
        sms_credentials: user.sms_credentials.count
      }
    end

    def user_audit_metadata(user)
      {
        target_user_id: user.id,
        target_user_name: user.full_name,
        target_user_email: user.email,
        target_user_type: user.type
      }
    end

    def adult_eligibility_context(user)
      result = Applications::AdmissionEligibility.call(user)
      {
        eligible_now: result.eligible?,
        ineligibility_reason: result.reason == :blocking_application ? 'active_application' : result.reason&.to_s,
        eligible_after: result.eligible_after&.to_date
      }
    end

    def adult_user_attributes(user)
      {
        first_name: user.first_name,
        middle_initial: user.try(:middle_initial),
        last_name: user.last_name,
        email: prefill_contact_email(user),
        phone: prefill_contact_phone(user),
        date_of_birth: user.date_of_birth,
        physical_address_1: user.physical_address_1,
        physical_address_2: user.physical_address_2,
        city: user.city,
        state: user.state,
        zip_code: user.zip_code,
        phone_type: user.phone_type,
        communication_preference: user.communication_preference,
        large_print_letters: user.large_print_letters?,
        preferred_means_of_communication: user.preferred_means_of_communication,
        locale: user.locale,
        referral_source: user.try(:referral_source)
      }
    end

    def prefill_contact_email(user)
      email = user.email
      return nil if email.blank? || User.system_generated_email?(email)

      email
    end

    def prefill_contact_phone(user)
      phone = user.phone
      return nil if phone.blank? || PhoneNumber.synthetic?(phone)

      phone
    end

    def guardian_quick_create_success_payload(user, state)
      {
        success: true,
        state: state,
        user: user.as_json(only: %i[id first_name last_name email phone
                                    physical_address_1 physical_address_2 city state zip_code])
      }
    end

    def build_dependent_summaries(guardian, waiting_period_years)
      guardian.dependents.map do |dep|
        last_app = dep.applications.max_by { |application| application.application_date || Date.new(1) }
        eligibility = Applications::AdmissionEligibility.call(dep, waiting_period_years: waiting_period_years)
        relationship_types = guardian.guardian_relationships_as_guardian.select { |relationship| relationship.dependent_id == dep.id }.map(&:relationship_type)

        DependentSummary.new(
          id: dep.id, name: dep.full_name, date_of_birth: dep.date_of_birth,
          city: dep.city, state: dep.state, last_app: last_app,
          last_app_status: last_app&.status, last_app_date: last_app&.application_date,
          has_active_app: eligibility.reason == :blocking_application, eligible_date: eligibility.eligible_after,
          eligible_now: eligibility.eligible?, relationship_types: relationship_types
        )
      end
    end

    def dependents_json_response(guardian, waiting_period_years)
      {
        guardian_id: guardian.id,
        waiting_period_years: waiting_period_years,
        dependents: @dependents.map(&:to_h)
      }
    end

    def users_for_paper_search(query, role_filter, limit: 10)
      candidate_scope = PAPER_SEARCH_CANDIDATES[role_filter]
      return [] unless candidate_scope

      result = Users::FilterService.new(User.public_send(candidate_scope), q: query).apply_filters
      return [] unless result.success?

      users = result.data.limit(limit).to_a
      associations = role_filter == 'constituent' ? [*USER_RELATIONSHIP_PRELOADS, { applications: :purchased_products }] : USER_RELATIONSHIP_PRELOADS
      ActiveRecord::Associations::Preloader.new(records: users, associations: associations).call
      preload_dependent_contact_guardians(users, include_phone: true)
      users
    end

    # The through association is read when a dependent's stored contact must be compared with their guardians.
    def preload_dependent_contact_guardians(users, include_phone: false)
      dependents = users.select do |user|
        user.dependent? && (User.real_email_address?(user.dependent_email) || (include_phone && PhoneNumber.real?(user.dependent_phone)))
      end
      ActiveRecord::Associations::Preloader.new(records: dependents, associations: :guardians).call
    end

    def role_class_for(raw_role)
      name = raw_role.to_s.include?('::') ? VALID_USER_TYPES.values.find { |value| value == raw_role } : VALID_USER_TYPES[raw_role.to_s.classify]
      name&.safe_constantize
    end

    def change_access(intent)
      user = User.find(params[:id])
      operation_id = params[:operation_id].presence || SecureRandom.uuid
      return render_access_refusal('Select the access change again.', user: user) unless operation_id.is_a?(String) && operation_id.bytesize <= 128

      result = Users::CapabilityWriter.call(
        actor: current_user, user: user, intent: intent,
        operation_id: operation_id, confirmation: params[:confirmation],
        session_record: current_session, token: presented_session_token
      )
      render_access_result(result, intent)
    rescue Session::AuthenticationRequired
      request_access_reauthentication(user, intent, operation_id)
    rescue ActiveRecord::RecordNotFound
      raise
    rescue StandardError => e
      Rails.logger.error "Admin::UsersController access change failed: #{e.class.name}"
      render_access_refusal('The change could not be saved and nothing was changed. Try again.', user: user)
    end

    # Reauthentication resets the Rails session. Keep only the proposed change,
    # never its confirmation, and bind it to the same administrator and session row.
    def request_access_reauthentication(user, intent, operation_id)
      key = SecureRandom.hex(12)
      cookies.encrypted[:pending_staff_access] = {
        value: intent.normalized.merge('key' => key, 'user_id' => user.id, 'actor_id' => current_user.id,
                                       'session_id' => current_session.id, 'operation_id' => operation_id),
        expires: 15.minutes.from_now, httponly: true, same_site: :lax, secure: request.ssl?
      }
      redirect_to new_reauthentication_path(return_to: admin_users_path(access_review: key)), status: :see_other
    end

    def load_access_review
      response.headers['Cache-Control'] = 'no-store'
      pending = cookies.encrypted[:pending_staff_access]
      unless pending && pending['key'] == params[:access_review] && pending['actor_id'] == current_user.id &&
             pending['session_id'] == current_session.id && current_session.freshly_authenticated?(user: current_user)
        flash.now[:alert] = 'This access request expired. Select the change again.'
        return
      end

      cookies.delete(:pending_staff_access)
      @access_user = User.find_by(id: pending['user_id'])
      @access_review = pending if @access_user
    end

    def render_access_result(result, intent)
      case result.status
      when :confirmation_required then render_access_dialog(result, intent, status: :ok)
      when :stale then render_access_dialog(result, intent, status: :unprocessable_content)
      when :refused then render_access_refusal(result.message, user: result.user)
      else render_access_row(result.user, result.message, :notice, status: :ok)
      end
    end

    def render_access_dialog(result, intent, status:)
      render turbo_stream: turbo_stream.update(
        'staff_access_dialog',
        partial: 'admin/users/staff_access_dialog',
        locals: { result: result, intent: intent, operation_id: params[:operation_id].presence }
      ), status: status
    end

    # A refusal from the open dialog stays in the dialog. Otherwise the row returns to its stored state.
    def render_access_refusal(message, user: nil)
      return render(turbo_stream: turbo_stream.update('staff_access_error', message), status: :unprocessable_content) if params[:confirmation].present?
      return render_access_row(user, message, :alert, status: :unprocessable_content) if user

      flash.now[:alert] = message
      render turbo_stream: turbo_stream.update('flash', partial: 'shared/flash'), status: :unprocessable_content
    end

    def render_access_row(user, message, type, status:)
      user = User.preload(:role_capabilities).find(user.id)
      flash.now[type] = message
      render turbo_stream: [
        turbo_stream.update('flash', partial: 'shared/flash'),
        turbo_stream.replace(helpers.access_dom_id(user, :badges), partial: 'admin/users/access_badges', locals: { user: user }),
        turbo_stream.replace(helpers.access_dom_id(user, :access), partial: 'admin/users/access_cell', locals: { user: user }),
        turbo_stream.update('staff_access_dialog', '')
      ], status: status
    end

    def admin_user_params
      params.expect(
        user: %i[first_name last_name email phone phone_type
                 physical_address_1 physical_address_2 city state zip_code
                 communication_preference large_print_letters newsletter_signup date_of_birth]
      )
    end

    def contact_verification_params
      params.fetch(:contact_verification, ActionController::Parameters.new).permit(*Users::ContactChange::STAFF_PROOF_FIELDS)
    end

    def user_create_params
      # Accept :user-wrapped fields and direct fields for paper guardian creation.
      if params.key?(:user)
        params.expect(
          user: %i[first_name last_name email phone phone_type
                   physical_address_1 physical_address_2
                   city state zip_code date_of_birth
                   communication_preference large_print_letters locale]
        )
      else
        params.permit(
          :first_name, :last_name, :email, :phone, :phone_type,
          :physical_address_1, :physical_address_2,
          :city, :state, :zip_code, :date_of_birth,
          :communication_preference, :large_print_letters, :locale
        )
      end
    end
  end
end
