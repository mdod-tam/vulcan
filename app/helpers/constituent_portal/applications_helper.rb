# frozen_string_literal: true

module ConstituentPortal
  module ApplicationsHelper
    APPLICATION_ERROR_TARGETS = {
      annual_income: 'application_annual_income',
      household_size: 'application_household_size',
      physical_address_1: 'application_physical_address_1',
      city: 'application_city',
      state: 'application_state',
      zip_code: 'application_zip_code',
      alternate_contact_phone: 'application_alternate_contact_phone',
      alternate_contact_email: 'application_alternate_contact_email',
      income_proof: 'application_income_proof',
      residency_proof: 'application_residency_proof',
      id_proof: 'application_id_proof',
      self_certify_disability: 'application_self_certify_disability',
      disability_information_release_authorized: 'application_disability_information_release_authorized',
      certifying_professional_name: 'application_certifying_professional_attributes_name',
      certifying_professional_phone: 'application_certifying_professional_attributes_phone',
      certifying_professional_email: 'application_certifying_professional_attributes_email',
      certifying_professional_fax: 'application_certifying_professional_attributes_fax',
      terms_accepted: 'terms_accepted',
      information_verified: 'information_verified',
      maryland_resident: 'application_maryland_resident'
    }.freeze

    def application_error_target(error)
      return 'application_hearing_disability' if error.type == :missing_disability_type

      APPLICATION_ERROR_TARGETS[error.attribute]
    end

    def application_error_entry(error)
      message = application_error_message(error)
      target = application_error_target(error)
      target ? link_to(message, "##{target}", class: 'underline', data: { action: 'error-summary#focus' }) : message
    end

    private

    def application_error_message(error)
      return error.message if %i[missing_professional_details refused_upload].include?(error.type)

      error.full_message
    end
  end
end
