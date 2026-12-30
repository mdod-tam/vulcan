# frozen_string_literal: true

module Applications
  class SubmitProviderInfo < BaseService
    include SecureFormSubmission

    MESSAGE_SCOPE = 'applications.provider_info.messages'
    PROVIDER_FIELDS = %i[
      certifying_professional_name
      certifying_professional_email
      certifying_professional_phone
      certifying_professional_fax
    ].freeze
    PHONE_NUMBER_PATTERN = /\A(?:\d{10}|\d{3}-\d{3}-\d{4})\z/
    PHONE_NUMBER_FIELDS = %i[certifying_professional_phone certifying_professional_fax].freeze

    attr_reader :application, :secure_request_form, :params

    def self.model_name
      ActiveModel::Name.new(self, nil, 'ProviderInfo')
    end

    def initialize(application:, secure_request_form:, params:)
      super()
      @application = application
      @secure_request_form = secure_request_form
      @params = params.to_h.symbolize_keys.slice(*PROVIDER_FIELDS)
    end

    def call
      return invalid_request_failure unless provider_info_request_form?
      return invalid_request_failure unless secure_request_form.application_id == application.id
      return inactive_request_failure unless secure_request_form.active_for_public_use?
      return validation_failure unless provider_params_valid?

      submit_under_lock(application) do
        next invalid_request_failure unless provider_info_request_form?

        previous_presence = field_presence(application.attributes.symbolize_keys)

        if replacing_provider_details?
          form_errors.add(:base, message(:contact_staff))
          next validation_failure
        end

        application.certifying_professional_change_source = change_source
        application.update!(normalized_provider_params)
        complete_submission { log_submission(previous_presence) }
      end
    ensure
      application.certifying_professional_change_source = nil
    end

    def read_attribute_for_validation(attribute)
      params[attribute]
    end

    private

    def provider_info_request_form?
      secure_request_form&.kind_provider_info_request?
    end

    def request_form = secure_request_form

    def provider_params_valid?
      @form_errors = ActiveModel::Errors.new(self)
      validate_presence(:certifying_professional_name)
      validate_presence(:certifying_professional_phone)
      validate_presence(:certifying_professional_email)
      validate_email
      validate_phone_number(:certifying_professional_phone)
      validate_phone_number(:certifying_professional_fax)
      form_errors.blank?
    end

    def validate_presence(attribute)
      form_errors.add(attribute, :blank, message: message(:"#{attribute}_blank")) if params[attribute].blank?
    end

    def validate_email
      return if params[:certifying_professional_email].blank?
      return if params[:certifying_professional_email].match?(URI::MailTo::EMAIL_REGEXP)

      form_errors.add(:certifying_professional_email, :invalid, message: message(:certifying_professional_email_invalid))
    end

    def validate_phone_number(attribute)
      value = params[attribute]
      return if value.blank?
      return if value.match?(PHONE_NUMBER_PATTERN)

      form_errors.add(attribute, :invalid, message: message(:"#{attribute}_invalid"))
    end

    def replacing_provider_details?
      normalized_provider_params.any? do |field, value|
        current = application.public_send(field)
        next false if current.blank?

        if PHONE_NUMBER_FIELDS.include?(field)
          value.blank? || PhoneNumber.normalize(current) != value
        else
          !current.strip.casecmp?(value.to_s.strip)
        end
      end
    end

    def normalized_provider_params
      params.compact_blank.merge(
        params.slice(*PHONE_NUMBER_FIELDS).compact_blank.transform_values { |value| PhoneNumber.normalize(value) }
      )
    end

    def log_submission(previous_presence)
      PublicAuditActor.log_audit(
        action: 'certifying_professional_info_submitted',
        auditable: application,
        metadata: {
          submitted_via: 'secure_request_form',
          secure_request_form_id: secure_request_form.id,
          recipient_user_id: secure_request_form.recipient_id,
          recipient_role: secure_request_form.recipient_role,
          recipient_relationship_type: secure_request_form.recipient_relationship_type,
          delivery_owner_id: secure_request_form.delivery_owner_id,
          delivery_source: secure_request_form.delivery_source,
          recipient_channel: secure_request_form.recipient_channel,
          request_batch_id: secure_request_form.request_batch_id,
          changed_fields: changed_provider_fields,
          previous_presence: previous_presence,
          submitted_presence: field_presence(params)
        }
      )
    end

    def change_source
      {
        submitted_via: 'secure_request_form',
        secure_request_form_id: secure_request_form.id,
        request_batch_id: secure_request_form.request_batch_id,
        form_sent_at: secure_request_form.sent_at&.iso8601
      }
    end

    def changed_provider_fields
      PROVIDER_FIELDS.select { |field| application.saved_change_to_attribute?(field) }.map(&:to_s)
    end

    def field_presence(values)
      PROVIDER_FIELDS.index_with { |field| values[field].present? }
    end

    def message(key)
      I18n.t("#{MESSAGE_SCOPE}.#{key}", locale: secure_request_form.delivery_locale)
    end
  end
end
