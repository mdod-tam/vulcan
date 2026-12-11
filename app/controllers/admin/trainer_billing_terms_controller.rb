# frozen_string_literal: true

module Admin
  class TrainerBillingTermsController < BaseController
    before_action :set_trainer
    before_action :no_store
    before_action :require_another_admin, only: %i[create update]

    def index
      load_terms
      @term = trainer_terms.new
    end

    def create
      @term = trainer_terms.new(term_params.except(:lock_version))
      save_term
    end

    def update
      @term = trainer_terms.find(params.expect(:id))
      attributes = term_params
      raise ActiveRecord::StaleObjectError.new(@term, 'update') if attributes[:lock_version].to_s != @term.lock_version.to_s

      @term.assign_attributes(attributes.except(:lock_version))
      save_term
    rescue ActiveRecord::StaleObjectError
      @term.reload
      render_terms('These terms changed while you were editing. Review the saved values before trying again.')
    end

    private

    def set_trainer
      @trainer = User.find(params.expect(:user_id))
      return if @trainer.can_train? || trainer_terms.exists?

      raise ActiveRecord::RecordNotFound
    end

    def require_another_admin
      head :forbidden if @trainer == current_user
    end

    def trainer_terms
      TrainerBillingTerm.where(trainer: @trainer)
    end

    def load_terms
      @terms = trainer_terms.order(effective_on: :desc).to_a
    end

    def term_params
      params.expect(trainer_billing_term: %i[effective_on billing_method labor_rate travel_hourly_rate staff_mileage lock_version])
    end

    def save_term
      @trainer.with_lock do
        @term.save!
        if @term.saved_changes.except('updated_at', 'lock_version').any?
          AuditEventService.log(action: 'trainer_billing_terms_saved', actor: current_user, auditable: @term,
                                metadata: { operation_id: SecureRandom.uuid, trainer_id: @trainer.id, effective_on: @term.effective_on.iso8601,
                                            billing_method: @term.billing_method })
        end
      end
      redirect_to admin_user_trainer_billing_terms_path(@trainer), notice: 'Billing terms saved.', status: :see_other
    rescue ActiveRecord::RecordInvalid => e
      raise unless e.record == @term

      render_terms(e.record.errors.full_messages.to_sentence)
    end

    def render_terms(message)
      load_terms
      @terms.map! { |term| term == @term ? @term : term } if @term.persisted?
      @error = message
      render :index, status: :unprocessable_content
    end
  end
end
