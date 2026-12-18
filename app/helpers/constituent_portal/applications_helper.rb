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

    def portal_proof_cards(application, rejections:, show_documents: false)
      cards = ProofManageable::REVIEW_PROOF_TYPES.filter_map do |type|
        next if type == 'income' && !application.income_proof_review_applicable?

        proof = t("applications.proof_card.types.#{type}")
        document = application.document_attachment_for(type)
        status = application.public_send("#{type}_proof_status")
        status = 'missing' if status == 'not_reviewed' && !document.attached?
        upload_path = new_proof_constituent_portal_application_path(application, proof_type: type) if application.proof_resubmittable_via_portal?(type)

        render 'constituent_portal/applications/proof_status_card',
               heading: t('applications.proof_card.heading', proof: proof), status: status,
               review: rejections[[application.id, type]], document: (document if show_documents),
               income_update: type == 'income' && application.income_proof_update_offered?,
               upload_path: upload_path, upload_label: t('applications.proof_card.upload', proof: proof)
      end
      safe_join(cards)
    end

    private

    def application_error_message(error)
      return error.message if %i[missing_professional_details refused_upload].include?(error.type)

      error.full_message
    end
  end
end
