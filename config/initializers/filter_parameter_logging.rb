# frozen_string_literal: true

require_relative '../../lib/webhooks/email_events_parameter_filter'
require_relative '../../lib/security/csp_report_filter'

# After you modify this file, restart the server.

# Parameter filters limit sensitive data in logs. String and symbol filters match partial parameter names.
# See ActiveSupport::ParameterFilter for supported notations and behavior.
Rails.application.config.filter_parameters += [
  # Password-related fields
  :password, :password_confirmation, :current_password, :password_digest,

  # Contact, identity, and address data
  :email, :phone, :contact, :details, :email_hint, :ssn_last4, :business_tax_id, :date_of_birth,
  :proposed_value, :verification_reference, :credential, :reauthentication_challenge, :factor_enrollment_authority,
  :physical_address_1, :physical_address_2, :city, :state, :zip_code,

  # Identity review and paper intake submit names with birth dates and addresses.
  :first_name, :middle_initial, :last_name,

  # The paper identity receipt binds a creation decision to reviewed facts. Keep it and the rationale out of logs.
  # Legacy token filters do not match these parameter names.
  :identity_decision, :identity_review_receipt, :identity_rationale, /_signed_id\z/,

  # Autosave wraps income, disability, and provider details in a generic value parameter.
  :autosave_context, :field_value,

  # Cleared upload receipts use the original file field names.
  /\A(?:file|income_proof|residency_proof|id_proof|disability_certification|w9_form|document)\z/,

  # DocuSeal completion URLs can grant access to private signed documents.
  'data.documents', 'data.audit_log_url',

  # Application note text appears as a content parameter and SQL bind.
  /\Acontent\z/,

  # Evaluation free text may contain personal information.
  :notes, :post_completion_notes, :working_notes, :recommendation_notes, :reschedule_reason, :attendees,
  :serial_number, :imei, :tracking_number, :reason, :impact_token,

  # The staff access dialog posts its signed impact token as `confirmation`. Anchored, so other fields that
  # merely contain the word stay visible.
  /\Aconfirmation\z/,

  # Training report and outcome text is private request content. Anchor exact keys.
  /\Ainternal_notes\z/, /\Aconstituent_summary\z/, /\Acancellation_reason\z/, /\Ano_show_notes\z/, /\Areschedule_reason\z/,

  # SMS contact
  :phone_number,

  # Certifying professional PII fields
  :certifying_professional_name, :certifying_professional_phone, :certifying_professional_email, :certifying_professional_fax,

  # Encrypted columns and IVs (regex patterns)
  /_encrypted\z/, /_encrypted_iv\z/,

  # Authentication credential secrets
  :secret, :two_factor_sign_in_token, :session_token_digest, /\Acode\z/, /\A(?:HTTP_)?Authorization\z/i,
  # The legacy /_key\z/ filter also matches public_key.

  # Legacy filters also match names outside the explicit lists.
  /passw/, /\btoken\z/, /_key\z/, /crypt/, /salt/, /certificate/, /\botp\z/, /\bssn\z/, /cvv/, /cvc/
]

# Redact Postmark parameters before request logging, including rejected callbacks.
Rails.application.config.middleware.insert_before Rails::Rack::Logger, Webhooks::EmailEventsParameterFilter
Rails.application.config.middleware.insert_before Rails::Rack::Logger, Security::CspReportFilter

Rails.application.config.filter_parameters += %i[shipping_care_of shipping_address_1 shipping_address_2 shipping_city
                                                 shipping_state shipping_zip_code shipping_instructions]

Rails.application.config.filter_parameters += %i[financial_document vendor_invoice_number
                                                 annual_income household_size hourly_rate mileage mileage_rate billable_hours labor_rate fixed_visit_fee
                                                 trip_origin trip_destination finance.origin finance.destination
                                                 unit_cost shipping_cost tax_cost other_cost invoice_total amount
                                                 correction_reason correction_reference external_reference]

# SQL bind names have no request namespace. Mask serialized metadata as a whole in logs.
Rails.application.config.filter_parameters += [/\A(?:origin|destination|travel_hours|trip_hours|metadata)\z/]

Rails.application.config.filter_parameters += [:search]

Rails.application.config.filter_parameters += %i[program_disability_groups disability_setup_group supplier_setup_group]
