# frozen_string_literal: true

module Admin
  class DependentCorrespondencesController < BaseController
    def edit
      @user = User.find(params.expect(:user_id))
      raise ActiveRecord::RecordNotFound unless @user.correctable_dependent_contact?

      @correspondence = {}
      @contact_verification = {}
    end

    def update
      @user = User.find(params.expect(:user_id))
      @correspondence = params.expect(correspondence: %i[email phone version]).to_h
      @contact_verification = contact_verification_params.to_h
      writer = Users::ContactChange.new(user: @user, actor: current_user, session: current_session, token: presented_session_token)
      revoked = writer.staff_correct_correspondence!(email: @correspondence[:email], phone: @correspondence[:phone],
                                                     version: @correspondence[:version], verification: @contact_verification)
      notice = 'Dependent correspondence updated. Sign-in and recovery details are unchanged.'
      notice += ' Previous secure links were closed. Reissue any outstanding requests.' if revoked.positive?
      redirect_to admin_user_path(@user), notice: notice, status: :see_other
    rescue Session::AuthenticationRequired
      redirect_to new_reauthentication_path(return_to: edit_admin_user_dependent_correspondence_path(@user)),
                  alert: 'Confirm your identity before correcting correspondence.', status: :see_other
    rescue ContactChangeRequest::Refused, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
      @user.reload
      unless @user.correctable_dependent_contact? && @correspondence[:version] == @user.updated_at.utc.iso8601(6)
        return redirect_to admin_user_path(@user), alert: 'The profile changed. Review it before trying again.', status: :see_other
      end

      @contact_verification.except!('identity_verified', 'association_verified')
      @user.errors.add(:base, 'No changes were saved. Check the new contact, its ownership and the verification details.')
      render :edit, status: :unprocessable_content
    end

    private

    def contact_verification_params
      params.fetch(:contact_verification, ActionController::Parameters.new).permit(*Users::ContactChange::STAFF_PROOF_FIELDS)
    end
  end
end
