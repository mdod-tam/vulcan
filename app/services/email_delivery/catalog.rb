# frozen_string_literal: true

module EmailDelivery
  # Classifies mail, provider delivery, and notification actions.
  # Delivery policy blocks uncataloged actions. The coverage test reports missing mailer actions.
  #
  # Routing:
  #   :email_only  allows only email and supports policy refusal before enqueue
  #   :preference  allows email or a letter, with controls for each channel
  #   :email       records email without the email_only route reason
  module Catalog
    CATEGORIES = %w[
      proof registration voucher vendor certification training evaluation account_security application
    ].freeze

    MailAction = Data.define(:key, :category, :routing, :template, :owner, :essential) do
      def email_only? = routing == :email_only
    end

    # NotificationService uses adapter to select arguments for each mailer action.
    # An audit_only action records a notification without delivery.
    NotificationAction = Data.define(:action, :mail_action, :adapter, :routing, :owner) do
      def audit_only? = mail_action.nil?
    end

    ESSENTIAL_ACTIONS = {
      'UserMailer#password_reset' => :recovery,
      'ApplicationNotificationsMailer#security_key_recovery_approved' => :recovery,
      'SmsService#account_access' => :recovery,
      'TwoFactor#sms_login' => :sms_only_login
    }.freeze

    def self.required_account_access?(action) = mail_action(action)&.essential.present?

    PROOF_REVIEW_OWNER = 'Applications::RequestProofResubmission'
    W9_REQUEST_OWNER = 'Vendors::RequestW9Resubmission'

    # [category, routing, template, owner]
    MAIL_ACTIONS = {
      'AdminTestMailer#test_email' => [:from_test_template, :email_only, nil, 'Admin::EmailTemplatesController'],
      'ApplicationNotificationsMailer#account_created' => [:registration, :preference, 'application_notifications_account_created'],
      'ApplicationNotificationsMailer#application_submitted' => [:application, :preference, 'application_notifications_application_submitted'],
      'ApplicationNotificationsMailer#income_threshold_exceeded' => [:application, :preference, 'application_notifications_income_threshold_exceeded'],
      'ApplicationNotificationsMailer#max_rejections_reached' => [:proof, :preference, 'application_notifications_max_rejections_reached'],
      'ApplicationNotificationsMailer#disability_certification_not_provided' => [:certification, :preference,
                                                                                 'application_notifications_disability_certification_not_provided'],
      'ApplicationNotificationsMailer#proof_approved' => [:proof, :preference, 'application_notifications_proof_approved'],
      'ApplicationNotificationsMailer#proof_needs_review_reminder' => [:proof, :email_only, 'application_notifications_proof_needs_review_reminder'],
      'ApplicationNotificationsMailer#proof_received' => [:proof, :preference, 'application_notifications_proof_received'],
      'ApplicationNotificationsMailer#proof_rejected' => [:proof, :preference, 'application_notifications_proof_rejected', PROOF_REVIEW_OWNER],
      'ApplicationNotificationsMailer#proof_requested' => [:proof, :preference, 'application_notifications_proof_requested', PROOF_REVIEW_OWNER],
      'ApplicationNotificationsMailer#provider_info_requested' => [:certification, :preference, 'application_notifications_provider_info_requested',
                                                                   'Applications::RequestProviderInfo'],
      'ApplicationNotificationsMailer#registration_confirmation' => [:registration, :preference, 'application_notifications_registration_confirmation'],
      'ApplicationNotificationsMailer#security_key_recovery_approved' => [:account_security, :email_only,
                                                                          'application_notifications_security_key_recovery_approved'],
      'ApplicationNotificationsMailer#training_requested' => [:training, :preference, 'application_notifications_training_requested'],
      'EvaluatorMailer#evaluation_submission_confirmation' => [:evaluation, :preference, 'evaluator_mailer_evaluation_submission_confirmation'],
      'EquipmentShipmentMailer#shipped' => [:application, :email_only, nil, 'Equipment::ShipmentNotice'],
      'EquipmentShipmentMailer#pickup_ready' => [:application, :email_only, nil, 'Equipment::OfficeHandoff'],
      'EvaluatorMailer#new_evaluation_assigned' => [:evaluation, :email_only, 'evaluator_mailer_new_evaluation_assigned'],
      'CertifyingProfessionalMailer#approved' => [:certification, :email_only, 'certifying_professional_certification_approved'],
      'CertifyingProfessionalMailer#certification_approved' => [:certification, :email_only, 'certifying_professional_certification_approved'],
      'CertifyingProfessionalMailer#certification_rejected' => [:certification, :email_only, 'certifying_professional_certification_rejected'],
      'CertifyingProfessionalMailer#request_certification' => [:certification, :email_only, 'certifying_professional_request_certification'],
      'CertifyingProfessionalMailer#requested' => [:certification, :email_only, 'certifying_professional_request_certification'],
      'TrainingSessionNotificationsMailer#no_show_notification' => [:training, :preference, 'training_session_notifications_training_no_show'],
      'TrainingSessionNotificationsMailer#trainer_assigned' => [:training, :email_only, 'training_session_notifications_trainer_assigned'],
      'TrainingSessionNotificationsMailer#trainer_reassigned' => [:training, :email_only, 'training_session_notifications_trainer_reassigned'],
      'TrainingSessionNotificationsMailer#trainer_changed' => [:training, :preference, 'training_session_notifications_trainer_changed'],
      'TrainingSessionNotificationsMailer#training_completed' => [:training, :preference, 'training_session_notifications_training_completed'],
      'TrainingSessionNotificationsMailer#training_cancelled' => [:training, :preference, 'training_session_notifications_training_cancelled'],
      'TrainingSessionNotificationsMailer#training_rescheduled' => [:training, :preference, 'training_session_notifications_training_rescheduled'],
      'TrainingSessionNotificationsMailer#training_scheduled' => [:training, :preference, 'training_session_notifications_training_scheduled'],
      'UserMailer#password_reset' => [:account_security, :email_only, 'user_mailer_password_reset'],
      'RegistrationMailer#email_verification' => [:account_security, :email_only, 'registration_email_verification', 'RegistrationVerification'],
      'ContactChangeMailer#verification' => [:account_security, :email_only, 'contact_change_verification', 'Users::ContactChange'],
      'ContactChangeMailer#security_notice' => [:account_security, :email_only, 'contact_change_notice', 'Users::ContactChange'],
      'VendorNotificationsMailer#invoice_generated' => [:vendor, :email_only, 'vendor_notifications_invoice_generated'],
      'VendorNotificationsMailer#payment_issued' => [:vendor, :email_only, 'vendor_notifications_payment_issued'],
      'VendorNotificationsMailer#w9_approved' => [:vendor, :email_only, 'vendor_notifications_w9_approved'],
      'VendorNotificationsMailer#w9_expired' => [:vendor, :email_only, 'vendor_notifications_w9_expired'],
      'VendorNotificationsMailer#w9_expiring_soon' => [:vendor, :email_only, 'vendor_notifications_w9_expiring_soon'],
      'VendorNotificationsMailer#w9_rejected' => [:vendor, :email_only, 'vendor_notifications_w9_rejected', W9_REQUEST_OWNER],
      'VendorNotificationsMailer#w9_upload_requested' => [:vendor, :email_only, nil, W9_REQUEST_OWNER],
      'VendorNotificationsMailer#equipment_order' => [:vendor, :email_only, nil, 'Equipment::VendorOrder'],
      'VoucherNotificationsMailer#voucher_assigned' => [:voucher, :preference, 'voucher_notifications_voucher_assigned'],
      'VoucherNotificationsMailer#voucher_expired' => [:voucher, :preference, 'voucher_notifications_voucher_expired'],
      'VoucherNotificationsMailer#voucher_expiring_soon' => [:voucher, :preference, 'voucher_notifications_voucher_expiring_soon'],
      'VoucherNotificationsMailer#voucher_redeemed' => [:voucher, :preference, 'voucher_notifications_voucher_redeemed'],
      # DocuSeal sends this request. DocumentSigning::SubmissionService applies the delivery policy.
      'DocuSeal#signing_request' => [:certification, :email_only, nil, 'DocumentSigning::SubmissionService']
    }.to_h do |key, (category, routing, template, owner)|
      [key, MailAction.new(key: key, category: category.to_s, routing: routing, template: template, owner: owner, essential: ESSENTIAL_ACTIONS[key])]
    end.freeze

    # Provider and letter entrypoints share the delivery policy with mailers.
    PROVIDER_ACTIONS = {
      'SmsService#account_access' => [:account_security, :sms, nil, 'PasswordsController'],
      'SmsService#proof_resubmission' => [:proof, :sms, nil, PROOF_REVIEW_OWNER],
      'SmsService#provider_info' => [:certification, :sms, nil, 'Applications::RequestProviderInfo'],
      'TwoFactor#sms_login' => [:account_security, :sms, nil, 'TwoFactor::SmsLoginChallenge'],
      'TwoFactor#sms_setup' => [:account_security, :sms, nil, 'TwoFactor::PendingSmsSetupChallenge'],
      'TwoFactor#sms_reauthentication' => [:account_security, :sms, nil, 'Users::Reauthentication'],
      'ContactChange#sms_verification' => [:account_security, :sms, nil, 'Users::ContactChange'],
      'Letters#disability_certification_form' => [:certification, :letter, nil, 'Applications::DisabilityCertificationPdfService']
    }.to_h do |key, (category, routing, template, owner)|
      [key, MailAction.new(key: key, category: category.to_s, routing: routing, template: template, owner: owner, essential: ESSENTIAL_ACTIONS[key])]
    end.freeze

    PROOF_ATTACHED = ['ApplicationNotificationsMailer#proof_received', :proof_attached, :preference].freeze
    AUDIT_ONLY = [nil, nil, nil].freeze

    # [mail_action, adapter, routing, owner]
    NOTIFICATION_ACTIONS = {
      'account_created' => ['ApplicationNotificationsMailer#account_created', :recipient, :preference],
      'equipment_shipment_notice' => ['EquipmentShipmentMailer#shipped', :notifiable_and_notification, :email_only, 'Equipment::ShipmentNotice'],
      'equipment_pickup_ready' => ['EquipmentShipmentMailer#pickup_ready', :notifiable_and_notification, :email_only, 'Equipment::OfficeHandoff'],
      'id_proof_attached' => PROOF_ATTACHED,
      'income_proof_attached' => PROOF_ATTACHED,
      'residency_proof_attached' => PROOF_ATTACHED,
      'w9_approved' => ['VendorNotificationsMailer#w9_approved', :vendor_params, :email],
      'voucher_expired' => ['VoucherNotificationsMailer#voucher_expired', :voucher_params, :preference],
      'training_requested' => ['ApplicationNotificationsMailer#training_requested', :notifiable_and_notification, :preference],
      'trainer_assigned' => ['TrainingSessionNotificationsMailer#trainer_assigned', :assignment, :email_only],
      'trainer_reassigned' => ['TrainingSessionNotificationsMailer#trainer_reassigned', :assignment, :email_only],
      'training_trainer_changed' => ['TrainingSessionNotificationsMailer#trainer_changed', :assignment, :preference],
      'training_scheduled' => ['TrainingSessionNotificationsMailer#training_scheduled', :notifiable_and_notification, :preference],
      'training_rescheduled' => ['TrainingSessionNotificationsMailer#training_rescheduled', :notifiable_and_notification, :preference],
      'training_cancelled' => ['TrainingSessionNotificationsMailer#training_cancelled', :notifiable_and_notification, :preference],
      'training_completed' => ['TrainingSessionNotificationsMailer#training_completed', :notifiable_and_notification, :preference],
      'training_missed' => ['TrainingSessionNotificationsMailer#no_show_notification', :notifiable_and_notification, :preference],
      'security_key_recovery_approved' => ['ApplicationNotificationsMailer#security_key_recovery_approved', :notifiable_and_notification,
                                           :email_only],
      'disability_certification_requested' => ['CertifyingProfessionalMailer#requested', :notifiable_and_notification, :email],
      'disability_certification_not_provided' => ['ApplicationNotificationsMailer#disability_certification_not_provided',
                                                  :notifiable_and_notification, :preference],
      'max_rejections_reached' => ['ApplicationNotificationsMailer#max_rejections_reached', :notifiable, :preference],
      'max_rejections_warning' => AUDIT_ONLY,
      'initial_voucher_issuance_attention' => AUDIT_ONLY,
      'vendor_max_w9_rejections_warning' => AUDIT_ONLY,
      'disability_certification_received' => AUDIT_ONLY,
      'documents_requested' => AUDIT_ONLY,
      'proof_approved' => AUDIT_ONLY,
      'disability_certification_approved' => AUDIT_ONLY,
      # Vendors::RequestW9Resubmission owns the secure link and rejection email.
      'w9_rejected' => AUDIT_ONLY
    }.to_h do |action, (mail_action, adapter, routing, owner)|
      [action, NotificationAction.new(action: action, mail_action: mail_action, adapter: adapter, routing: routing, owner: owner)]
    end.freeze

    # Exclude helper methods that Action Mailer lists as actions.
    HELPER_MODULES = %w[
      SecureErrorSanitizer
      ActionView::Helpers::NumberHelper
      ConstituentCommunicationLabelsHelper
      Mailers::ApplicationNotificationsHelper
    ].freeze

    # Mailers that are not application senders.
    NON_SENDING_MAILERS = %w[ApplicationMailer PostmarkRails::TemplatedMailer].freeze

    module_function

    def mail_action(key)
      MAIL_ACTIONS[key.to_s] || PROVIDER_ACTIONS[key.to_s]
    end

    def channels_for(key)
      entry = mail_action(key)
      return [] unless entry
      return %w[email letter] if entry.routing == :preference
      return [entry.routing.to_s] if %i[sms letter].include?(entry.routing)

      ['email']
    end

    def letter_action_for(template_name)
      MAIL_ACTIONS.values.find { |entry| entry.routing == :preference && entry.template == template_name }&.key
    end

    def notification_action(action)
      NOTIFICATION_ACTIONS[action.to_s]
    end

    def category_for(key, params: {})
      entry = mail_action(key)
      return if entry.nil?
      return entry.category unless entry.category == 'from_test_template'

      template_name = params[:template_name] || params['template_name']
      template_entry = MAIL_ACTIONS.values.find { |candidate| candidate.template.present? && candidate.template == template_name }
      template_entry&.category
    end

    def template_categories
      MAIL_ACTIONS.values.each_with_object({}) do |entry, categories|
        categories[entry.template] ||= entry.category if entry.template.present?
      end
    end

    def notification_template_aliases
      NOTIFICATION_ACTIONS.values.each_with_object({}) do |entry, aliases|
        template = entry.mail_action && mail_action(entry.mail_action)&.template
        aliases[entry.action] = template if template
      end
    end
  end
end
