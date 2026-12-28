# frozen_string_literal: true

module Evaluations
  class SubmissionService < BaseService
    REPORT_PARAMETERS = [
      :provider_choice, :provider_id, :appointment_completed_at, :location, :notes, :attendees_field,
      :recommendation_outcome, :recommendation_notes, :shipping_destination, :shipping_confirmed,
      :shipping_care_of, :shipping_address_1, :shipping_address_2, :shipping_city, :shipping_state, :shipping_zip_code,
      { program_disability_groups: [].freeze, recommended_product_ids: [].freeze, products_tried_inputs: [%i[selected].freeze].freeze }.freeze
    ].freeze
    REPORT_FIELDS = REPORT_PARAMETERS.flat_map { |parameter| parameter.is_a?(Hash) ? parameter.keys : parameter }.freeze

    def self.report_params(params)
      attributes = params.expect(evaluation: REPORT_PARAMETERS)
      raise ActionController::BadRequest, 'Product trials must be keyed by catalog product ID.' if attributes[:products_tried_inputs].is_a?(Array)

      attributes[:products_tried_inputs] = {} unless attributes[:products_tried_inputs].respond_to?(:each_pair)
      attributes
    end

    def initialize(evaluation, params, actor: nil)
      super()
      @evaluation = evaluation
      @params = params
      @actor = actor || evaluation.evaluator
    end

    def call
      attributes = self.class.report_params(@params)
      choice = attributes.delete(:provider_choice)
      provider_id = attributes.delete(:provider_id)
      provider = other_evaluator(provider_id) if choice == 'other'
      @evaluation.with_actor_and_application_lock(@actor, provider:) do |locked_provider|
        assign_provider!(choice, locked_provider)
        validate_status!
        prepare_evaluation(attributes)
        save_evaluation!
        EquipmentNeeds::Writer.initialize_from!(@evaluation, actor: @actor)
        create_event!
      end

      # The submission is committed; a confirmation that cannot be queued does not undo it.
      notification = notify_constituent

      success(I18n.t('evaluators.evaluations.forms.submitted'), { evaluation: @evaluation, notification: notification })
    rescue ActiveRecord::RecordInvalid => e
      Rails.logger.error "Evaluation submission failed for ID #{@evaluation&.id}: #{e.class.name}"
      failure(e.message)
    rescue ArgumentError => e
      Rails.logger.warn("Evaluations::SubmissionService validation failed: #{e.class.name}")
      failure(e.message)
    rescue Equipment::Conflict => e
      failure(e.message)
    end

    private

    def prepare_evaluation(attributes)
      @evaluation.errors.clear
      validate_recommendation_outcome!(attributes)
      @evaluation.appointment_completed_at = attributes[:appointment_completed_at]
      shipping_errors = save_equipment_profile!(attributes)
      @evaluation.assign_attributes(attributes)
      @evaluation.status = :completed
      @evaluation.report_submitted_at = Time.current
      Icanconnect::ServiceFunding.snapshot!(@evaluation, service_date: @evaluation.appointment_completed_at) if @evaluation.appointment_completed_at
      return if shipping_errors.empty?

      @evaluation.valid?
      shipping_errors.each { |field, message| @evaluation.errors.add(field, message) }
      raise ActiveRecord::RecordInvalid, @evaluation
    end

    def save_equipment_profile!(attributes)
      application = @evaluation.application
      profile = {}
      profile[:program_disability_groups] = Array(attributes.delete(:program_disability_groups)).compact_blank.uniq if attributes.key?(:program_disability_groups)
      shipping = attributes.extract!(*EquipmentDestination::FIELDS, :shipping_confirmed, *EquipmentShipping::FIELDS).to_h
      shipping_errors = {}
      confirmed = false

      if attributes[:recommendation_outcome] == 'catalog_products'
        confirmed = prepare_shipping(shipping, shipping_errors)
        profile.merge!(shipping) if shipping_errors.empty? && application.equipment_procurement_eligible? && application.equipment_needs_initialized_at.nil?
      end

      if profile.any?
        application.update_equipment_profile!(
          profile, actor: @actor, shipping_confirmed: confirmed && profile.key?('shipping_destination'), evaluation_id: @evaluation.id
        )
      end
      shipping_errors
    end

    def prepare_shipping(shipping, errors)
      destination = shipping['shipping_destination']
      unless Evaluation.shipping_destinations.key?(destination)
        errors[:shipping_destination] = :blank
        return false
      end
      @evaluation.shipping_destination = destination
      confirmed = destination != 'constituent' || ActiveModel::Type::Boolean.new.cast(shipping.delete('shipping_confirmed')) == true
      address = shipping_address(shipping, confirmed: confirmed, errors: errors)
      shipping.replace({ 'shipping_destination' => destination }.merge(address))
      confirmed
    end

    def shipping_address(shipping, confirmed:, errors:)
      return ProgramContact.office_shipping_snapshot if @evaluation.ship_to_mat_office?
      return EquipmentShipping::FIELDS.index_with(nil) unless confirmed

      address = shipping.slice(*EquipmentShipping::FIELDS)
      EquipmentShipping::REQUIRED_FIELDS.each do |field|
        errors[field] = I18n.t('errors.messages.blank') if address[field].blank?
      end
      address
    end

    def other_evaluator(id)
      return unless @actor.admin? && id.to_s.match?(/\A[1-9]\d*\z/)

      User.assignable_for(:can_evaluate).where.not(id: @actor.id).find_by(id:)
    end

    def assign_provider!(choice, provider)
      can_select = @evaluation.can_report_for_another?(@actor)
      if choice == 'other'
        raise ArgumentError, 'Only the assigned administrator can submit for someone else.' unless can_select

        invalid_provider!(:provider_id, :choose_provider) unless provider
      elsif can_select && @evaluation.status_requested?
        invalid_provider!(:provider_id, :choose_provider)
      elsif choice != 'self' && (can_select || choice.present?)
        invalid_provider!(:provider_choice, :choose_person)
      end

      @evaluation.provider = provider || @actor
    end

    def validate_status!
      @evaluation.require_approved_application!
      return if @evaluation.can_complete? || (@evaluation.status_requested? && @evaluation.performed_by_someone_else?)

      raise ArgumentError, 'Only scheduled or confirmed evaluations can be completed.'
    end

    def invalid_provider!(field, key)
      @evaluation.errors.add(field, I18n.t("evaluators.evaluations.forms.#{key}"))
      raise ActiveRecord::RecordInvalid, @evaluation
    end

    def save_evaluation!
      @evaluation.save!
    end

    def create_event!
      AuditEventService.log(
        action: 'evaluation_completed',
        actor: @actor,
        auditable: @evaluation,
        metadata: {
          evaluation_id: @evaluation.id,
          application_id: @evaluation.application_id,
          provider_id: @evaluation.provider_id,
          evaluation_date: @evaluation.evaluation_date&.iso8601,
          appointment_completed_at: @evaluation.appointment_completed_at&.iso8601,
          report_submitted_at: @evaluation.report_submitted_at&.iso8601,
          products_tried_count: @evaluation.products_tried.size,
          recommended_products_count: @evaluation.recommended_product_ids.size,
          recommended_product_ids: @evaluation.recommended_product_ids,
          recommended_product_names: @evaluation.recommended_products.map(&:name),
          recommendation_outcome: @evaluation.recommendation_outcome,
          shipping_destination: @evaluation.shipping_destination,
          timestamp: Time.current.iso8601
        }
      )
    end

    def validate_recommendation_outcome!(attributes)
      attributes[:recommended_product_ids] = Array(attributes[:recommended_product_ids]).compact_blank
      outcome = attributes[:recommendation_outcome]
      unless Evaluation.recommendation_outcomes.key?(outcome)
        @evaluation.errors.add(:recommendation_outcome, I18n.t('evaluators.evaluations.forms.select'))
        raise ActiveRecord::RecordInvalid, @evaluation
      end
      if outcome == 'catalog_products' && attributes[:recommended_product_ids].empty?
        @evaluation.errors.add(:recommended_products, I18n.t('evaluators.evaluations.forms.select'))
        raise ActiveRecord::RecordInvalid, @evaluation
      end
      return if outcome == 'catalog_products' || attributes[:recommended_product_ids].empty?

      @evaluation.errors.add(:recommendation_outcome, I18n.t('evaluators.evaluations.forms.incompatible'))
      raise ActiveRecord::RecordInvalid, @evaluation
    end

    def notify_constituent
      outcome = EmailDelivery.deliver_later(EvaluatorMailer.with(evaluation: @evaluation).evaluation_submission_confirmation)
      record_confirmation_enqueue_failure('ActiveJob::EnqueueError') if outcome == :enqueue_failed
      outcome
    rescue StandardError => e
      record_confirmation_enqueue_failure(e.class.name)
      :enqueue_failed
    end

    def record_confirmation_enqueue_failure(error_class)
      Rails.logger.error("Evaluation submission confirmation not queued for evaluation #{@evaluation.id}: #{error_class}")
      AuditEventService.log(
        action: 'evaluation_submission_confirmation_enqueue_failed',
        actor: @actor,
        auditable: @evaluation,
        metadata: { error_class: error_class }
      )
    end
  end
end
