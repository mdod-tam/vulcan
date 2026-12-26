# frozen_string_literal: true

require 'test_helper'
require 'action_dispatch/testing/test_process'

module Applications
  class PaperApplicationServiceTest < ActiveSupport::TestCase
    include PaperIdentityConfirmationHelper
    include IcanconnectTestSupport

    include ActionDispatch::TestProcess::FixtureFile

    self.use_transactional_tests = true

    def self.parallelize(*)
      # The parent test helper uses one worker. Keep calls to this subclass parallelize method inert.
    end

    setup do
      ensure_system_audit_actor!
      setup_active_storage_test

      setup_paper_application_context

      @admin = create(:admin)

      setup_fpl_policies

      @constituent_params = {
        first_name: 'Test',
        last_name: 'User',
        date_of_birth: '01/15/1980',
        email: generate(:email),
        phone: unique_paper_phone,
        physical_address_1: '123 Test St',
        city: 'Baltimore',
        state: 'MD',
        zip_code: '21201',
        hearing_disability: '1',
        vision_disability: '0',
        speech_disability: '0',
        mobility_disability: '0',
        cognition_disability: '0'
      }

      @application_params = {
        household_size: '2',
        annual_income: '15000',
        maryland_resident: '1',
        self_certify_disability: '1',
        certifying_professional_name: 'Dr. Smith',
        certifying_professional_phone: '2025559876',
        certifying_professional_email: 'drsmith@example.com'
      }
    end

    teardown do
      teardown_paper_application_context
    end

    def uploaded_pdf(filename = 'income_proof.pdf')
      file = fixture_file_upload(Rails.root.join('test/fixtures/files', filename), 'application/pdf')
      purpose = filename.start_with?('disability_certification') ? :certification : :proof
      slot = purpose == :certification ? 'disability_certification' : File.basename(filename, '.pdf')
      scanned_upload(file, user: @admin, purpose: purpose, slot: slot).signed_id
    ensure
      file&.tempfile&.close
    end

    def unique_paper_phone
      "240-#{format('%03d', SecureRandom.random_number(900) + 100)}-#{format('%04d', SecureRandom.random_number(9000) + 1000)}"
    end

    test 'creates application with accepted income proof' do
      pdf_file = uploaded_pdf
      service_email = generate(:email)
      service_phone = unique_paper_phone
      service_params = {
        constituent: @constituent_params.merge(email: service_email, phone: service_phone),
        application: @application_params,
        income_proof_action: 'accept',
        income_proof: pdf_file
      }

      ProofAttachmentService.expects(:attach_proof).with(
        has_entries(
          proof_type: :income,
          status: :approved
        )
      ).returns({ success: true })

      service = confirmed_paper_service(service_params)
      result = service.create
      assert result, "Service creation failed: #{service.errors.inspect}"

      constituent = Users::Constituent.find_by(email: service_email)
      assert_not_nil constituent, 'Constituent should be created'

      application = constituent.applications.last
      assert_not_nil application, 'Application should be created'

      assert_equal 'in_progress', application.status, 'Status should be in_progress'
      assert_equal 2, application.household_size, 'Household size should match'
    end

    test 'creates application with MM/DD/YYYY date of birth' do
      unique_email = generate(:email)

      service_params = {
        constituent: @constituent_params.merge(email: unique_email, phone: unique_paper_phone, date_of_birth: '01/15/1980'),
        application: @application_params
      }

      service = confirmed_paper_service(service_params, skip_proof_processing: true)
      assert service.create, "Service creation failed: #{service.errors.inspect}"

      assert_equal Date.new(1980, 1, 15), Users::Constituent.find_by!(email: unique_email).date_of_birth
    end

    test 'rejects malformed paper intake date of birth' do
      service_params = {
        constituent: @constituent_params.merge(email: generate(:email), phone: unique_paper_phone, date_of_birth: 'January 15 1980'),
        application: @application_params
      }

      service = confirmed_paper_service(service_params, skip_proof_processing: true)
      assert_not service.create
      assert service.errors.any? { |error| error.include?('Date of birth is not a valid date') },
             "Expected DOB format error, got: #{service.errors.inspect}"
    end

    test 'upload only attaches proofs for later review' do
      service_params = {
        constituent: @constituent_params.merge(email: generate(:email), phone: unique_paper_phone),
        application: @application_params,
        income_proof_action: 'upload_only',
        income_proof: uploaded_pdf('income_proof.pdf'),
        residency_proof_action: 'upload_only',
        residency_proof: uploaded_pdf('residency_proof.pdf'),
        id_proof_action: 'upload_only',
        id_proof: uploaded_pdf('id_proof.pdf'),
        disability_certification_action: 'upload_only',
        disability_certification: uploaded_pdf('disability_certification_valid.pdf')
      }

      expect_proofs_uploaded_for_review
      DisabilityCertificationAttachmentService.expects(:attach_certification).with(
        has_entries(
          status: :received,
          admin: @admin,
          submission_method: :paper
        )
      ).returns({ success: true })

      service = confirmed_paper_service(service_params)
      assert service.create, "Service creation failed: #{service.errors.inspect}"
      assert_predicate service.application, :persisted?
    end

    test 'upload only does not require income details before sending proof for review' do
      service_params = {
        constituent: @constituent_params.merge(email: generate(:email), phone: unique_paper_phone),
        application: @application_params.except(:household_size, :annual_income),
        income_proof_action: 'upload_only',
        income_proof: uploaded_pdf('income_proof.pdf'),
        residency_proof_action: 'upload_only',
        residency_proof: uploaded_pdf('residency_proof.pdf'),
        id_proof_action: 'upload_only',
        id_proof: uploaded_pdf('id_proof.pdf')
      }

      expect_proofs_uploaded_for_review

      service = confirmed_paper_service(service_params)
      assert service.create, "Service creation failed: #{service.errors.inspect}"
      assert_nil service.application.household_size
      assert_nil service.application.annual_income
    end

    test 'upload only requires an uploaded proof file' do
      service_params = {
        constituent: @constituent_params.merge(email: generate(:email), phone: unique_paper_phone),
        application: @application_params,
        income_proof_action: 'upload_only'
      }

      ProofAttachmentService.expects(:attach_proof).never

      service = confirmed_paper_service(service_params)
      assert_not service.create
      assert_includes service.errors, 'Please upload a file for income proof before sending it for review'
    end

    { 'approved' => 'approving', 'upload_only' => 'sending it for review' }.each do |action, purpose|
      test "#{action} requires a disability certification file" do
        service_params = {
          constituent: @constituent_params.merge(email: generate(:email), phone: unique_paper_phone),
          application: @application_params,
          disability_certification_action: action
        }

        DisabilityCertificationAttachmentService.expects(:attach_certification).never

        service = confirmed_paper_service(service_params)
        assert_no_difference ['User.count', 'Application.count'] do
          assert_not service.create
        end
        assert_includes service.errors, "Please upload a file for disability certification before #{purpose}"
      end
    end

    test 'paper intake cannot replace or clear existing account contacts using verified intake flags' do
      applicant, params = existing_contact_edit_params(:self)
      contacts = applicant.attributes.slice('email', 'phone', 'phone_type')
      [{ constituent: { email: 'replacement@example.test' } },
       { no_email_address: '1', constituent: { locale: 'es' } },
       { no_phone_number: '1', constituent: { locale: 'es' } }].each do |override|
        service = confirmed_paper_service(params.merge(override))
        assert_no_difference ['Application.count', 'ContactChangeRequest.count'] do
          assert_not service.create
        end
        assert_includes service.errors, PaperApplicantIntake::ACCOUNT_CONTACT_MESSAGE
        assert_equal contacts, applicant.reload.attributes.slice(*contacts.keys)
      end
    end

    test 'choosing a guardian cannot overwrite a dependent login identifier' do
      dependent, params = existing_contact_edit_params(:dependent)
      guardian = User.find(params[:guardian_id])
      original = dependent.attributes.slice('email', 'phone', 'phone_type', 'security_version')
      params.merge!(email_strategy: 'guardian', phone_strategy: 'guardian', constituent: { locale: 'es' })
      service = confirmed_paper_service(params, skip_proof_processing: true)
      assert service.create, service.errors.inspect
      assert_equal original, dependent.reload.attributes.slice(*original.keys)
      assert_equal [guardian.email, guardian.phone], [dependent.dependent_email, dependent.dependent_phone]
      assert_equal guardian, ContactContext.new(application: service.application.reload).phone_owner
      event = Event.where(action: 'constituent_contact_updated', auditable: dependent, user: @admin).sole
      assert_includes event.metadata.fetch('changes'), 'dependent_email'
      assert_not_includes event.metadata.to_json, guardian.email
      assert_not_includes event.metadata.to_json, guardian.phone
    end

    %i[self dependent].each do |scenario|
      test "paper #{scenario} refuses account edits without disturbing pending authority" do
        subject, service_params = existing_contact_edit_params(scenario)
        record, change, pending_mfa = pending_contact_authority(subject)
        original = subject.attributes.slice('email', 'phone', 'phone_type', 'security_version')
        [{ phone: unique_paper_phone }, { phone_type: subject.phone_type == 'text' ? 'voice' : 'text' },
         { email: 'replacement@example.test' }].each do |attributes|
          service_params[:constituent] = attributes
          service = PaperApplicationService.new(params: service_params, admin: @admin, skip_proof_processing: true)
          assert_not service.create
          assert_includes service.errors, PaperApplicantIntake::ACCOUNT_CONTACT_MESSAGE
          assert_equal original, subject.reload.attributes.slice(*original.keys)
          assert_nil change.reload.canceled_at
          assert_equal subject, User.find_by_token_for(:two_factor_sign_in, pending_mfa)
          assert record.reload.freshly_authenticated?(user: subject)
        end
      end

      test "paper #{scenario} equivalent contacts and ordinary data changes preserve pending authority" do
        subject, service_params = existing_contact_edit_params(scenario)
        record, change, pending_mfa = pending_contact_authority(subject)
        version = subject.security_version
        service_params[:constituent] = { email: subject.email.upcase, phone: PhoneNumber.national_digits(subject.phone),
                                         phone_type: subject.phone_type, locale: 'es' }
        service = PaperApplicationService.new(params: service_params, admin: @admin, skip_proof_processing: true)

        assert service.create, service.errors.inspect

        assert_equal version, subject.reload.security_version
        assert_nil change.reload.canceled_at
        assert_equal subject, User.find_by_token_for(:two_factor_sign_in, pending_mfa)
        assert record.reload.freshly_authenticated?(user: subject)
      end

      test "paper #{scenario} later validation failure rolls back allowed address edits" do
        subject, service_params = existing_contact_edit_params(scenario)
        record, change, pending_mfa = pending_contact_authority(subject)
        original_phone = subject.phone
        version = subject.security_version
        original_address = subject.physical_address_1
        service_params[:constituent] = { physical_address_1: '123 Allowed Change Street' }
        service_params[:application] = @application_params.merge(maryland_resident: false)
        service = PaperApplicationService.new(params: service_params, admin: @admin, skip_proof_processing: true)

        assert_not service.create
        assert service.errors.any? { |error| error.include?('You must be a Maryland resident to apply') }, service.errors.inspect

        assert_equal original_phone, subject.reload.phone
        assert_equal original_address, subject.physical_address_1
        assert_equal version, subject.security_version
        assert_nil change.reload.canceled_at
        assert_equal subject, User.find_by_token_for(:two_factor_sign_in, pending_mfa)
        assert record.reload.freshly_authenticated?(user: subject)
      end
    end

    test 'existing self applicant disability flags are saved before application validation' do
      applicant = create(
        :constituent,
        :without_disabilities,
        email: "existing-paper-self-#{Time.now.to_i}@example.com"
      )

      service_params = {
        applicant_type: 'self',
        existing_constituent_id: applicant.id,
        contact_info_mode: 'on_file',
        contact_info_verified: true,
        constituent: {
          hearing_disability: true,
          vision_disability: false,
          speech_disability: false,
          mobility_disability: false,
          cognition_disability: false
        },
        application: @application_params
      }

      service = confirmed_paper_service(service_params)
      result = service.create

      assert result, "Failed to create application for existing self applicant: #{service.errors.inspect}"
      assert_predicate applicant.reload, :hearing_disability
      assert_equal applicant, service.application.user
    end

    test 'existing dependent disability flags are saved before application validation' do
      guardian = create(:constituent, email: "existing-paper-guardian-#{Time.now.to_i}@example.com")
      dependent = create(
        :constituent,
        :without_disabilities,
        email: "existing-paper-dependent-#{Time.now.to_i}@example.com"
      )
      create(:guardian_relationship, guardian_user: guardian, dependent_user: dependent, relationship_type: 'Parent')

      service_params = {
        applicant_type: 'dependent',
        guardian_id: guardian.id,
        dependent_id: dependent.id,
        relationship_type: 'Parent',
        constituent: {
          hearing_disability: true,
          vision_disability: false,
          speech_disability: false,
          mobility_disability: false,
          cognition_disability: false
        },
        application: @application_params
      }

      service = confirmed_paper_service(service_params)
      result = service.create

      assert result, "Failed to create application for existing dependent: #{service.errors.inspect}"
      assert_predicate dependent.reload, :hearing_disability
      assert_equal dependent, service.application.user
      assert_equal guardian, service.application.managing_guardian
    end

    test 'existing dependent with a blocking application is refused before writes' do
      { in_progress: 8.years.ago, approved: 1.day.ago }.each do |status, date|
        guardian = create(:constituent)
        dependent = create(:constituent)
        create(:guardian_relationship, guardian_user: guardian, dependent_user: dependent,
                                       relationship_type: 'Parent')
        create(:application, user: dependent, status: status, application_date: date)
        original_dependent = dependent.attributes.deep_dup
        service = PaperApplicationService.new(
          params: existing_dependent_service_params(guardian, dependent),
          admin: @admin,
          skip_proof_processing: true
        )

        assert_no_difference ['User.count', 'GuardianRelationship.count', 'Application.count',
                              'DuplicateReviewCase.count', 'Event.count', 'Notification.count'] do
          assert_not service.create
        end
        assert_includes service.errors, 'This dependent already has an active or pending application.'
        assert_equal original_dependent, dependent.reload.attributes
      end
    end

    test 'creates application with rejected income proof' do
      unique_email = generate(:email)
      unique_phone = unique_paper_phone

      service_params = {
        constituent: @constituent_params.merge(email: unique_email, phone: unique_phone),
        application: @application_params,
        income_proof_action: 'reject',
        income_proof_rejection_reason: 'other',
        income_proof_custom_rejection_reason: 'Test rejection'
      }

      ProofAttachmentService.expects(:reject_proof_without_attachment).with(
        has_entries(
          proof_type: :income,
          reason: 'Test rejection'
        )
      ).returns({ success: true })

      service = confirmed_paper_service(service_params)
      result = service.create
      assert result, "Failed to create application with rejected proof: #{service.errors.inspect}"

      constituent = Users::Constituent.find_by(email: unique_email)
      assert_not_nil constituent, 'Constituent should be created'

      application = constituent.applications.last
      assert_not_nil application, 'Application should be created'

      assert_equal 'awaiting_proof', application.status, 'Status should be awaiting_proof when proof is rejected'
    end

    test 'paper submission moves to awaiting_dcf without requesting certification once required proofs are approved' do
      pdf_file = uploaded_pdf
      unique_email = generate(:email)
      unique_phone = unique_paper_phone

      service_params = {
        constituent: @constituent_params.merge(email: unique_email, phone: unique_phone),
        application: @application_params,
        income_proof_action: 'accept',
        income_proof: pdf_file,
        residency_proof_action: 'accept',
        residency_proof: uploaded_pdf('residency_proof.pdf'),
        id_proof_action: 'accept',
        id_proof: uploaded_pdf('id_proof.pdf'),
        disability_certification_action: 'not_requested'
      }

      AuditEventService.stubs(:recent_duplicate_exists?).returns(false)

      CertifyingProfessionalMailer.expects(:request_certification).never

      service = confirmed_paper_service(service_params)
      result = service.create

      assert result, "Failed to create paper application that should await certification: #{service.errors.inspect}"

      application = Users::Constituent.find_by!(email: unique_email).applications.order(:created_at).last
      assert_not_nil application, 'Application should be created'

      application.reload
      assert_equal 'awaiting_dcf', application.status
      assert_equal 'not_requested', application.disability_certification_status
    end

    test 'paper income proof custom text that matches a code remains custom text' do
      params = base_paper_params.merge(
        income_proof_action: 'reject',
        income_proof_rejection_reason: 'other',
        income_proof_custom_rejection_reason: 'none_provided'
      )
      service = paper_service_with_proofs(params)

      assert service.create, service.errors.inspect
      review = service.application.proof_reviews.rejections.find_by!(proof_type: :income)
      assert_nil review.rejection_reason_code
      assert_equal 'none_provided', review.rejection_reason
    end

    test 'uses Other custom rejection reason text as disability certification rejection reason' do
      test_timestamp = Time.now.to_i
      unique_email = generate(:email)
      unique_phone = unique_paper_phone
      custom_note = "Provider noted additional details not covered by predefined reasons. [#{test_timestamp}]"

      service_params = {
        constituent: @constituent_params.merge(email: unique_email, phone: unique_phone),
        application: @application_params,
        disability_certification_action: 'rejected',
        disability_certification_rejection_reason: 'other',
        disability_certification_custom_rejection_reason: custom_note
      }

      reviewer_result = BaseService::Result.new(success: true, data: { provider_delivery: { success: true, outcome: :deferred } })
      Applications::DisabilityCertificationReviewer.any_instance.expects(:reject).with(
        decision_key: 'paper-initial:disability_certification', reviewed_blob_id: nil,
        rejection_reason: custom_note,
        notes: nil,
        rejection_reason_code: nil
      ).returns(reviewer_result)

      service = confirmed_paper_service(service_params)
      result = service.create
      assert result, "Failed to create application with disability certification custom rejection reason: #{service.errors.inspect}"
    end

    %w[en es].each do |locale|
      test "paper none provided certification persists its code and sends a localized notice in #{locale}" do
        service_params = base_paper_params.merge(
          disability_certification_action: 'rejected', disability_certification_rejection_reason: 'none_provided'
        )
        service_params[:constituent][:locale] = locale
        Applications::DisabilityCertificationReviewer.any_instance.expects(:reject).never
        service = confirmed_paper_service(service_params)

        assert service.create, service.errors.inspect
        application = service.application.reload
        review = application.proof_reviews.rejections.find_by!(proof_type: :disability_certification)
        assert_equal 'none_provided', review.rejection_reason_code
        assert_equal none_provided_text('disability_certification'), review.rejection_reason
        assert_equal @admin, review.admin
        assert application.disability_certification_status_rejected?
        notice = Notification.where(notifiable: application, action: 'disability_certification_not_provided').sole
        assert_equal application.user, notice.recipient
        assert_equal @admin, notice.actor
        assert_equal :queued, NotificationService.delivery_outcome(notice)

        email = ApplicationNotificationsMailer.disability_certification_not_provided(application)
        assert_equal [application.user.email], email.to
        assert_includes decoded_text_part(email), I18n.t('application_notifications.proof_rejected.none_provided.disability_certification', locale: locale)
        assert_not_includes decoded_text_part(email), 'none_provided'
        assert_nil service.warning_message
      end
    end

    test 'paper none provided documents preserve the code and readable reason even with a missing catalog entry' do
      RejectionReason.where(code: 'none_provided', proof_type: 'income').delete_all
      params = base_paper_params
      %i[income residency id].each do |type|
        params.merge!("#{type}_proof_action": 'reject', "#{type}_proof_rejection_reason": 'none_provided')
      end
      service = paper_service_with_proofs(params)

      assert service.create, service.errors.inspect

      reviews = service.application.reload.proof_reviews.rejections.index_by(&:proof_type)
      %w[income residency id].each do |type|
        assert_equal 'none_provided', reviews.fetch(type).rejection_reason_code, type
        assert_equal none_provided_text(type), reviews.fetch(type).rejection_reason, type
      end
    end

    test 'paper intake without provider info creates application and sends provider info request' do
      unique_email = generate(:email)
      unique_phone = unique_paper_phone

      service_params = {
        no_certifying_professional_information: true,
        constituent: @constituent_params.merge(email: unique_email, phone: unique_phone),
        application: @application_params.except(:certifying_professional_name, :certifying_professional_phone, :certifying_professional_email)
      }

      request_service = mock('request-provider-info-service')
      request_service.expects(:call).returns(BaseService::Result.new(success: true))
      Applications::RequestProviderInfo
        .expects(:new)
        .with(application: kind_of(Application), actor: @admin)
        .returns(request_service)

      service = confirmed_paper_service(service_params)
      result = service.create

      assert result, "Failed to create paper application without provider info: #{service.errors.inspect}"
      assert_predicate service.application, :persisted?
      assert_equal 'awaiting_proof', service.application.status
      assert_nil service.application.certifying_professional_name
      assert_nil service.application.certifying_professional_phone
      assert_nil service.application.certifying_professional_email
    end

    test 'paper intake without provider info auto-approves when proofs and disability certification are approved' do
      unique_email = generate(:email)

      service_params = {
        no_certifying_professional_information: true,
        constituent: @constituent_params.merge(email: unique_email, phone: unique_paper_phone),
        application: @application_params.except(:certifying_professional_name, :certifying_professional_phone, :certifying_professional_email),
        income_proof_action: 'accept',
        income_proof: uploaded_pdf,
        residency_proof_action: 'accept',
        residency_proof: uploaded_pdf('residency_proof.pdf'),
        id_proof_action: 'accept',
        id_proof: uploaded_pdf('id_proof.pdf'),
        disability_certification_action: 'accept',
        disability_certification: uploaded_pdf('disability_certification_valid.pdf')
      }

      NotificationService.stubs(:create_and_deliver!).returns(true)
      Applications::RequestProviderInfo.expects(:new).never

      service = confirmed_paper_service(service_params)
      result = service.create

      assert result, "Failed to create auto-approvable paper application: #{service.errors.inspect}"

      application = service.application.reload
      assert_predicate application, :status_approved?
      assert_predicate application, :income_proof_status_approved?
      assert_predicate application, :residency_proof_status_approved?
      assert_predicate application, :id_proof_status_approved?
      assert_predicate application, :disability_certification_status_approved?
      assert_nil application.certifying_professional_name
      assert_nil application.certifying_professional_phone
      assert_nil application.certifying_professional_email
      assert_nil service.reconciliation_note
    end

    test 'create rejects certification directly when provider contact information is missing' do
      custom_reason = 'No provider contact details were available.'
      service_params = base_paper_params.merge(
        no_certifying_professional_information: true,
        application: @application_params.except(:certifying_professional_name, :certifying_professional_email, :certifying_professional_phone),
        disability_certification_action: 'rejected',
        disability_certification_rejection_reason: 'other',
        disability_certification_custom_rejection_reason: custom_reason
      )
      Applications::DisabilityCertificationReviewer.any_instance.expects(:reject).never
      service = paper_service_with_proofs(service_params)
      original_reject = DisabilityCertificationAttachmentService.method(:reject_certification)
      check_paper_writer = lambda do |**args|
        assert_equal :paper, args[:submission_method]
        assert_equal custom_reason, args[:reason]
        original_reject.call(**args)
      end

      DisabilityCertificationAttachmentService.stub(:reject_certification, check_paper_writer) do
        assert service.create, service.errors.inspect
      end
      assert_predicate service.application.reload, :disability_certification_status_rejected?
      review = service.application.proof_reviews.rejections.find_by!(proof_type: :disability_certification)
      assert_equal custom_reason, review.rejection_reason
      assert_nil review.rejection_reason_code
      assert_equal 'paper', service.application.submission_method
      change = service.application.status_changes.where(change_type: 'disability_certification', to_status: 'rejected').sole
      assert_equal 'paper', change.metadata['submission_method']
    end

    test 'application creation fails when income exceeds threshold' do
      pdf_file = uploaded_pdf
      unique_email = generate(:email)
      unique_phone = unique_paper_phone

      service_params = {
        constituent: @constituent_params.merge(email: unique_email, phone: unique_phone),
        application: @application_params.merge(annual_income: '200000'),
        income_proof_action: 'accept',
        income_proof: pdf_file
      }

      service = confirmed_paper_service(service_params)

      result = service.create

      assert_not result, 'Service should fail for excessive income'

      assert service.errors.any? { |e| e.include?('Income exceeds') || e.include?('threshold') },
             'Expected error message about income threshold'
    end

    test 'paper income checks retain cents and accept a documented zero income' do
      threshold = IncomeThresholdCalculationService.call(2).data.fetch(:threshold)
      excessive = confirmed_paper_service({
                                            constituent: @constituent_params, application: @application_params.merge(annual_income: (threshold + BigDecimal('0.01')).to_s('F')),
                                            income_proof_action: 'accept', income_proof: uploaded_pdf
                                          })
      assert_no_difference 'Application.count' do
        assert_not excessive.create
      end
      assert_includes excessive.errors, 'Income exceeds the maximum threshold for the household size.'

      zero = confirmed_paper_service({
                                       constituent: @constituent_params, application: @application_params.merge(annual_income: '0'),
                                       income_proof_action: 'accept', income_proof: uploaded_pdf
                                     })
      assert zero.create, zero.errors.to_sentence
      assert_equal 0, zero.application.annual_income
      assert zero.application.income_proof_status_approved?
    end

    test 'paper acceptance starts ICC income verification from its actual proof decision and keeps later invoice edits historical' do
      verified_on = Date.current
      start_icanconnect!(on: verified_on)
      application = nil
      expense = nil
      travel_to verified_on.in_time_zone.noon do
        params = {
          constituent: @constituent_params.merge(vision_disability: '1'), application: @application_params,
          income_proof_action: 'accept', income_proof: uploaded_pdf,
          residency_proof_action: 'accept', residency_proof: uploaded_pdf('residency_proof.pdf'),
          id_proof_action: 'accept', id_proof: uploaded_pdf('id_proof.pdf'),
          disability_certification_action: 'accept', disability_certification: uploaded_pdf('disability_certification_valid.pdf')
        }
        service = confirmed_paper_service(params)
        assert service.create, service.errors.to_sentence
        application = service.application.reload
        assert application.status_approved?
        review = application.proof_reviews.proof_type_income.status_approved.sole
        assert_equal application.income_proof.blob.id, review.reviewed_blob_id
        assert_equal @admin, review.admin
        assert review.submission_method_paper?
        assert_equal Time.current, review.reviewed_at
        assert_equal Time.current, application.income_last_verified_at
        assert_equal 3, application.proof_reviews.where(proof_type: %i[income residency id], status: :approved).count
        assert_equal 0, Notification.where(action: 'proof_approved', notifiable: application).count
        _order, unit = icc_order_with_unit(application:)
        assert_not application.icanconnect_income_review_due?
        expense = ApplicationServiceExpense.create!(application: application, equipment_item: unit, category: 'travel',
                                                    service_date: verified_on, amount: '25.50')
      end

      travel_to (verified_on + 1.day).in_time_zone.noon do
        assert_nothing_raised { Icanconnect::Funding.validate!(application, source: 'icanconnect', on: verified_on) }
        Icanconnect::FilingWriter.new(actor: @admin).update_evidence!(record: expense, attributes: { vendor_invoice_number: 'LATER-INVOICE', amount: '26.50' },
                                                                      lock_version: expense.lock_version)
        assert_equal 'LATER-INVOICE', expense.reload.vendor_invoice_number
        assert_equal BigDecimal('26.50'), expense.amount
      end
      travel_to verified_on.next_year.in_time_zone.noon do
        assert application.icanconnect_income_review_due?
        assert application.status_approved?
      end
    end

    test 'paper accepted benefit evidence ignores hidden numeric fields without dropping income proof review' do
      service = confirmed_paper_service({
                                          constituent: @constituent_params, application: @application_params.merge(annual_income: '999999'),
                                          no_income_information: '1', income_proof_action: 'accept', income_proof: uploaded_pdf
                                        })
      assert service.create, service.errors.to_sentence
      assert service.application.income_proof_required?
      assert service.application.income_proof_status_approved?
      assert service.application.income_proof.attached?
      assert_nil service.application.annual_income
      assert_nil service.application.household_size
    end

    test 'paper income rejects invalid and negative amounts and explains policy failure' do
      ['not an amount', '-0.01', '1,2', '10.005'].each do |amount|
        service = confirmed_paper_service({
                                            constituent: @constituent_params, application: @application_params.merge(annual_income: amount),
                                            income_proof_action: 'accept', income_proof: uploaded_pdf
                                          })
        assert_no_difference 'Application.count' do
          assert_not service.create
        end
        assert_includes service.errors, 'Enter annual income as zero or a positive amount.'
      end
      Policy.find_by!(key: 'fpl_2_person').destroy!
      service = confirmed_paper_service({
                                          constituent: @constituent_params, application: @application_params,
                                          income_proof_action: 'accept', income_proof: uploaded_pdf
                                        })
      assert_no_difference 'Application.count' do
        assert_not service.create
      end
      assert_includes service.errors, 'Income thresholds could not be checked. Please try again later.'
    end

    test 'failed create after user creation rolls back the new user' do
      unique_email = "rollback-user-#{SecureRandom.hex(4)}@example.com"
      unique_phone = unique_paper_phone

      service_params = {
        constituent: @constituent_params.merge(email: unique_email, phone: unique_phone)
      }

      service = confirmed_paper_service(service_params)

      assert_no_difference ['User.count', 'Application.count'] do
        assert_not service.create
      end

      assert_includes service.errors, 'Application params missing'
      assert_includes service.errors, 'Application creation failed'
      assert_nil User.find_by(email: unique_email)
    end

    test 'handles multiple proof types together' do
      pdf_file = uploaded_pdf
      unique_email = generate(:email)
      unique_phone = unique_paper_phone

      service_params = {
        constituent: @constituent_params.merge(email: unique_email, phone: unique_phone),
        application: @application_params,
        income_proof_action: 'accept',
        income_proof: pdf_file,
        residency_proof_action: 'reject',
        residency_proof_rejection_reason: 'address_mismatch'
      }

      ProofAttachmentService.stubs(:attach_proof).with(
        has_entries(proof_type: :income)
      ).returns({ success: true })

      ProofAttachmentService.stubs(:reject_proof_without_attachment).with(
        has_entries(
          proof_type: :residency,
          reason: 'address_mismatch'
        )
      ).returns({ success: true })

      service = confirmed_paper_service(service_params)
      result = service.create
      assert result, "Failed to create application with multiple proof types: #{service.errors.inspect}"

      constituent = Users::Constituent.find_by(email: unique_email)
      assert_not_nil constituent, 'Constituent should be created'

      application = constituent.applications.last
      assert_not_nil application, 'Application should be created'

      assert_equal 'awaiting_proof', application.status, 'Status should be awaiting_proof when proof is rejected'
    end

    test 'updates existing dependent locale and communication preferences' do
      guardian = create(:constituent, email: generate(:email), phone: unique_paper_phone)
      dependent = create(:constituent, email: generate(:email), phone: unique_paper_phone)
      create(:guardian_relationship, guardian_user: guardian, dependent_user: dependent, relationship_type: 'parent')

      service_params = {
        applicant_type: 'dependent',
        guardian_id: guardian.id,
        dependent_id: dependent.id,
        relationship_type: 'parent',
        constituent: {
          dependent_email: dependent.email,
          dependent_phone: dependent.phone,
          locale: 'es',
          communication_preference: 'letter',
          preferred_means_of_communication: 'asl'
        },
        application: @application_params
      }

      service = PaperApplicationService.new(
        params: service_params,
        admin: @admin,
        skip_income_validation: true,
        skip_proof_processing: true
      )

      assert service.create, "Expected service to succeed, got: #{service.errors.inspect}"

      dependent.reload
      assert_equal 'es', dependent.locale
      assert_equal 'letter', dependent.communication_preference
      assert_equal 'asl', dependent.preferred_means_of_communication
    end

    test 'paper application suppresses account_created notice when vouchers are disabled' do
      service_params = {
        constituent: @constituent_params.merge(email: generate(:email), phone: unique_paper_phone),
        application: @application_params,
        income_proof_action: 'accept',
        income_proof: uploaded_pdf
      }

      ProofAttachmentService.stubs(:attach_proof).returns({ success: true })
      NotificationService.stubs(:create_and_deliver!).returns(true)
      NotificationService.expects(:create_and_deliver!).with(has_entry(type: 'account_created')).never

      service = confirmed_paper_service(service_params)
      assert service.create, "Service creation failed: #{service.errors.inspect}"
      assert_predicate service.application, :fulfillment_type_equipment?
    end

    test 'paper application sends account_created notice when vouchers are enabled' do
      FeatureFlag.enable!(:vouchers_enabled)

      service_params = {
        constituent: @constituent_params.merge(email: generate(:email), phone: unique_paper_phone),
        application: @application_params,
        income_proof_action: 'accept',
        income_proof: uploaded_pdf
      }

      ProofAttachmentService.stubs(:attach_proof).returns({ success: true })
      NotificationService.stubs(:create_and_deliver!).returns(true)
      NotificationService.expects(:create_and_deliver!).with(has_entry(type: 'account_created')).at_least_once

      service = confirmed_paper_service(service_params)
      assert service.create, "Service creation failed: #{service.errors.inspect}"
      assert_predicate service.application, :fulfillment_type_voucher?
    ensure
      FeatureFlag.disable!(:vouchers_enabled)
    end

    test 'follow-up does not send account-created notice when vouchers are disabled' do
      user = create(:constituent)
      follow_up = paper_follow_up(create(:application, user: user), created: [user.id])
      FeatureFlag.disable!(:vouchers_enabled)
      NotificationService.expects(:create_and_deliver!).with(has_entry(type: 'account_created')).never

      follow_up.call
    end

    test 'follow-up sends notice for a recorded created account regardless of account age' do
      user = create(:constituent, phone: unique_paper_phone, force_password_change: true, created_at: 10.minutes.ago)
      follow_up = paper_follow_up(create(:application, user: user), created: [user.id])
      FeatureFlag.enable!(:vouchers_enabled)
      NotificationService.expects(:create_and_deliver!).with(has_entries(type: 'account_created', recipient: user)).once

      follow_up.call
    ensure
      FeatureFlag.disable!(:vouchers_enabled)
    end

    test 'follow-up sends notice for a quick-created portal marker' do
      user = create(:constituent, phone: unique_paper_phone, force_password_change: true)
      follow_up = paper_follow_up(create(:application, user: user), quick: [user.id])
      FeatureFlag.enable!(:vouchers_enabled)
      NotificationService.expects(:create_and_deliver!).with(has_entries(type: 'account_created', recipient: user)).once

      follow_up.call
      assert_includes follow_up.reconciliation_note, 'account access link flow'
    ensure
      FeatureFlag.disable!(:vouchers_enabled)
    end

    test 'paper self hard duplicate contact blocks before persistence without workflow side effects' do
      phone = unique_paper_phone
      original_email = "dup-reuse-#{SecureRandom.hex(4)}@example.com"
      existing = create(:constituent, email: original_email, phone: phone)

      service_params = {
        no_email_address: '1',
        constituent: @constituent_params.merge(
          first_name: 'Different',
          last_name: 'Person',
          email: "other-#{SecureRandom.hex(4)}@example.com",
          phone: phone,
          physical_address_1: '300 Letter Lane',
          city: 'Baltimore',
          state: 'MD',
          zip_code: '21201'
        ),
        application: @application_params
      }

      service = confirmed_paper_service(service_params, skip_proof_processing: true)
      assert_no_difference ['User.count', 'Application.count', 'DuplicateReviewCase.count',
                            'DuplicateReviewCaseCandidate.count', 'Event.count'] do
        assert_not service.create
      end
      assert(service.errors.any? { |error| error.match?(/phone|taken|create user/i) })

      existing.reload
      assert_equal original_email, existing.email
      assert_not_equal 'Different', existing.first_name
      assert_not existing.needs_duplicate_review
    end

    # Inline adjudication commits a resolved paper case with the application. An unreviewed soft match must not enter
    # the open queue.
    test 'paper self soft match is decided by staff rather than queued for review' do
      existing = create(
        :constituent,
        first_name: 'Paper',
        last_name: 'Softmatch',
        date_of_birth: Date.new(1981, 4, 12),
        email: "paper-soft-existing-#{SecureRandom.hex(4)}@example.com",
        phone: unique_paper_phone
      )

      service_params = {
        constituent: @constituent_params.merge(
          first_name: existing.first_name,
          last_name: existing.last_name,
          date_of_birth: '04/12/1981',
          email: "paper-soft-new-#{SecureRandom.hex(4)}@example.com",
          phone: unique_paper_phone,
          physical_address_1: '900 Soft Match Lane',
          city: 'Baltimore',
          state: 'MD',
          zip_code: '21203'
        ),
        application: @application_params
      }

      # Do not use confirmed_paper_params here. The missing decision is the condition under test.
      first = PaperApplicationService.new(params: service_params, admin: @admin, skip_proof_processing: true)
      assert_no_difference ['User.count', 'Application.count', 'DuplicateReviewCase.count'] do
        assert_not first.create
      end
      assert_equal [existing.id], first.identity_review[:candidates].map(&:id)

      # The decision and its case share the application transaction.
      decided = service_params.merge(identity_determination: 'keep_separate', identity_rationale: 'Staff confirmed different people.', identity_review_receipt: first.identity_review[:token])
      second = PaperApplicationService.new(params: decided, admin: @admin, skip_proof_processing: true)

      assert_difference ['User.count', 'Application.count'], 1 do
        assert_difference ['DuplicateReviewCase.count',
                           %(Event.where(action: 'duplicate_review_case_opened').count)], 1 do
          assert second.create, "Service creation failed: #{second.errors.inspect}"
        end
      end

      subject = second.constituent.reload
      assert_not subject.needs_duplicate_review,
                 'a decided no-match must not flag the new constituent for review'
    end

    test 'process_self_applicant does not attach application when duplicate contact blocks creation' do
      phone = unique_paper_phone
      original_email = "blocked-reuse-#{SecureRandom.hex(4)}@example.com"
      existing = create(:constituent, email: original_email, phone: phone)
      create(:application, :in_progress, user: existing)

      service_params = {
        no_email_address: '1',
        constituent: @constituent_params.merge(
          first_name: existing.first_name,
          last_name: existing.last_name,
          email: existing.email,
          phone: phone,
          physical_address_1: '500 Letter Lane',
          city: 'Baltimore',
          state: 'MD',
          zip_code: '21201'
        ),
        application: @application_params
      }

      service = confirmed_paper_service(service_params, skip_proof_processing: true)
      assert_not service.create
      assert(service.errors.any? { |error| error.match?(/phone|taken|create user/i) })

      existing.reload
      assert_equal original_email, existing.email
      assert_equal 1, existing.applications.count
    end

    test 'process_existing_dependent applies guardian contact strategies on reuse' do
      guardian = create(:constituent,
                        email: "guardian-strategy-#{SecureRandom.hex(4)}@example.com",
                        phone: unique_paper_phone)
      dependent = create(:constituent,
                         email: "dependent-#{SecureRandom.uuid}@system.matvulcan.local",
                         dependent_email: "old-dependent-#{SecureRandom.hex(4)}@example.com",
                         phone: '000-000-0001',
                         dependent_phone: '410-555-0200')
      create(:guardian_relationship,
             guardian_user: guardian,
             dependent_user: dependent,
             relationship_type: 'Parent')

      service_params = existing_dependent_service_params(
        guardian, dependent, address_strategy: nil, constituent: { locale: 'en', communication_preference: 'email' }
      )

      service = confirmed_paper_service(service_params, skip_proof_processing: true)
      assert service.create, "Service creation failed: #{service.errors.inspect}"

      dependent.reload
      assert_equal guardian.email, dependent.dependent_email
      assert_equal guardian.phone, dependent.dependent_phone
      assert User.system_generated_email?(dependent.email)
      assert dependent.phone.start_with?('000-')
    end

    test 'a submitted existing dependent without an on-file guardian relationship is refused before writes' do
      guardian = create(:constituent, email: "guardian-unrelated-#{SecureRandom.hex(4)}@example.com")
      dependent = create(:constituent, email: "dependent-unrelated-#{SecureRandom.hex(4)}@example.com")
      original_dependent = dependent.attributes.deep_dup
      service_params = existing_dependent_service_params(
        guardian, dependent, address_strategy: nil, constituent: { locale: 'es', communication_preference: 'letter', hearing_disability: true }
      )
      service = PaperApplicationService.new(params: service_params, admin: @admin, skip_proof_processing: true)

      assert_no_difference ['User.count', 'GuardianRelationship.count', 'Application.count',
                            'DuplicateReviewCase.count', 'DuplicateReviewCaseCandidate.count',
                            'Event.count', 'Notification.count'] do
        assert_not service.create
      end
      assert_match(/not on file|not eligible/i, service.errors.join(' '))
      assert_equal original_dependent, dependent.reload.attributes,
                   'contact and disability facts must not change before relationship requalification'
    end

    [nil, '000-000-0001'].each do |phone|
      test "a #{phone ? 'synthetic' : 'missing'} guardian phone cannot route correspondence to the dependent" do
        guardian = create(:constituent)
        guardian.update_columns(phone: phone)
        dependent = create(:constituent, phone: unique_paper_phone, phone_type: 'text', dependent_phone: unique_paper_phone)
        create(:guardian_relationship, guardian_user: guardian, dependent_user: dependent)
        original = dependent.attributes
        params = existing_dependent_service_params(
          guardian, dependent,
          email_strategy: 'dependent', phone_strategy: 'guardian', constituent: { dependent_email: dependent.email, locale: 'es' }
        )
        service = confirmed_paper_service(params, skip_proof_processing: true)

        assert_no_difference ['Application.count', 'Event.count', 'Notification.count'] do
          assert_not service.create
        end
        assert_match(/guardian has no usable phone/i, service.errors.join(' '))
        assert_equal original, dependent.reload.attributes
      end
    end

    test 'process_existing_dependent clears stale dependent_phone when guardian has no phone' do
      guardian = create(:constituent,
                        email: "guardian-nophone-#{SecureRandom.hex(4)}@example.com",
                        phone: unique_paper_phone)
      guardian.update_columns(phone: nil)

      stale_phone = "410-555-#{SecureRandom.random_number(9000) + 1000}"
      dependent = create(:constituent,
                         email: "dependent-#{SecureRandom.uuid}@system.matvulcan.local",
                         dependent_email: guardian.email,
                         phone: '000-000-0001',
                         dependent_phone: stale_phone)
      create(:guardian_relationship,
             guardian_user: guardian,
             dependent_user: dependent,
             relationship_type: 'Parent')

      service_params = existing_dependent_service_params(
        guardian, dependent, address_strategy: nil, constituent: { locale: 'en' }
      )

      service = confirmed_paper_service(service_params, skip_proof_processing: true)
      assert service.create, "Service creation failed: #{service.errors.inspect}"

      dependent.reload
      assert_nil dependent.dependent_phone
      assert dependent.phone.start_with?('000-')
    end

    # A blank own-contact field contradicts the dependent strategy. Refuse it instead of restoring old contact or
    # selecting the guardian silently.
    test 'a cleared own-contact with the dependent strategy is refused, not silently resolved' do
      guardian = create(:constituent,
                        email: "guardian-clear-#{SecureRandom.hex(4)}@example.com",
                        phone: unique_paper_phone)
      original_email = "dependent-own-#{SecureRandom.hex(4)}@example.com"
      dependent = create(:constituent, dependent_email: original_email, phone: unique_paper_phone)
      create(:guardian_relationship,
             guardian_user: guardian, dependent_user: dependent, relationship_type: 'Parent')

      # An explicit blank requests a clear. An absent key does not.
      service_params = existing_dependent_service_params(
        guardian, dependent, address_strategy: nil, constituent: { locale: 'en', dependent_email: '' }, email_strategy: 'dependent'
      )

      service = confirmed_paper_service(service_params, skip_proof_processing: true)

      assert_not service.create, 'a contradictory contact instruction must not be resolved silently'
      assert_includes service.errors, "Enter the dependent's email or choose the guardian's email address."
      assert_equal original_email, dependent.reload.dependent_email
    end

    # Email and phone have independent strategies. An email-only guard would miss this case.
    test 'a cleared own-phone with the dependent strategy is refused independently of email' do
      guardian = create(:constituent,
                        email: "guardian-phone-#{SecureRandom.hex(4)}@example.com",
                        phone: unique_paper_phone)
      original_phone = "410-555-#{SecureRandom.random_number(9000) + 1000}"
      dependent = create(:constituent,
                         dependent_email: "dependent-own-#{SecureRandom.hex(4)}@example.com",
                         dependent_phone: original_phone)
      create(:guardian_relationship,
             guardian_user: guardian, dependent_user: dependent, relationship_type: 'Parent')

      service_params = existing_dependent_service_params(
        guardian, dependent, address_strategy: nil, constituent: { locale: 'en', dependent_phone: '' }, phone_strategy: 'dependent'
      )

      service = confirmed_paper_service(service_params, skip_proof_processing: true)

      assert_not service.create
      assert_includes service.errors, "Enter the dependent's phone or choose the guardian's phone number."
      assert_equal original_phone, dependent.reload.dependent_phone
    end

    # Guardian contact remains valid when no own-contact field is submitted.
    test 'choosing guardian contact still succeeds with no own contact submitted' do
      guardian = create(:constituent,
                        email: "guardian-ok-#{SecureRandom.hex(4)}@example.com",
                        phone: unique_paper_phone)
      dependent = create(:constituent, dependent_email: nil, dependent_phone: nil)
      create(:guardian_relationship,
             guardian_user: guardian, dependent_user: dependent, relationship_type: 'Parent')

      service_params = existing_dependent_service_params(
        guardian, dependent, address_strategy: nil, constituent: { locale: 'en' }
      )

      service = confirmed_paper_service(service_params, skip_proof_processing: true)

      assert service.create, "guardian contact must remain supported: #{service.errors.inspect}"
      assert_equal guardian.email, dependent.reload.dependent_email
    end

    # A blank own-contact field is valid with the guardian strategy. A guard that ignores the strategy would reject this
    # submission.
    test 'a blank own-contact submitted alongside the guardian strategy is accepted' do
      guardian = create(:constituent,
                        email: "guardian-blankok-#{SecureRandom.hex(4)}@example.com",
                        phone: unique_paper_phone)
      dependent = create(:constituent, dependent_email: nil, dependent_phone: nil)
      create(:guardian_relationship,
             guardian_user: guardian, dependent_user: dependent, relationship_type: 'Parent')

      service_params = existing_dependent_service_params(
        guardian, dependent, address_strategy: nil, constituent: { locale: 'en', dependent_email: '', dependent_phone: '' }
      )

      service = confirmed_paper_service(service_params, skip_proof_processing: true)

      assert service.create, "a blank field is fine when guardian contact is chosen: #{service.errors.inspect}"
      assert_equal guardian.email, dependent.reload.dependent_email
    end

    # An absent own-contact key preserves the on-file value. It differs from an explicit blank.
    test 'an absent own-contact field still backfills rather than being refused' do
      guardian = create(:constituent,
                        email: "guardian-absent-#{SecureRandom.hex(4)}@example.com",
                        phone: unique_paper_phone)
      on_file = "dependent-onfile-#{SecureRandom.hex(4)}@example.com"
      dependent = create(:constituent, dependent_email: on_file, phone: unique_paper_phone)
      create(:guardian_relationship,
             guardian_user: guardian, dependent_user: dependent, relationship_type: 'Parent')

      service_params = existing_dependent_service_params(
        guardian, dependent, address_strategy: nil, constituent: { locale: 'en' }, email_strategy: 'dependent'
      )

      service = confirmed_paper_service(service_params, skip_proof_processing: true)

      assert service.create, "an absent field is not a cleared one: #{service.errors.inspect}"
      assert_equal on_file, dependent.reload.dependent_email
    end

    test 'an inferred guardian does not join the explicit intake account-notice inventory' do
      guardian = create(:constituent, force_password_change: true)
      applicant = create(:constituent)
      create(:guardian_relationship, guardian_user: guardian, dependent_user: applicant, relationship_type: 'Parent')
      params = { existing_constituent_id: applicant.id, contact_info_verified: true,
                 contact_info_mode: 'on_file', application: @application_params }
      service = PaperApplicationService.new(params: params, admin: @admin, skip_proof_processing: true,
                                            quick_created_portal_user_ids: [guardian.id])
      FeatureFlag.enable!(:vouchers_enabled)
      NotificationService.expects(:create_and_deliver!).with(has_entry(type: 'account_created')).never

      assert service.create, service.errors.inspect
      assert_equal guardian, service.application.reload.managing_guardian
      assert_nil service.guardian_user_for_app
      assert_equal applicant, service.constituent
      assert_nil service.warning_message
    ensure
      FeatureFlag.disable!(:vouchers_enabled)
    end

    test 'follow-up excludes an existing account without a submission handoff' do
      existing = create(:constituent, phone: unique_paper_phone, force_password_change: true)
      follow_up = paper_follow_up(create(:application, user: existing))
      FeatureFlag.enable!(:vouchers_enabled)
      NotificationService.expects(:create_and_deliver!).with(has_entry(type: 'account_created')).never

      follow_up.call
    ensure
      FeatureFlag.disable!(:vouchers_enabled)
    end

    test 'send_account_creation_notifications delivers notice and account-access warning for quick-created marker' do
      guardian = create(:constituent, phone: unique_paper_phone, force_password_change: true, communication_preference: :email)
      application = create(:application, user: guardian)

      follow_up = paper_follow_up(application, quick: [guardian.id])

      FeatureFlag.enable!(:vouchers_enabled)
      begin
        NotificationService.expects(:create_and_deliver!).with(has_entry(type: 'account_created')).once
        follow_up.call
        assert_includes follow_up.reconciliation_note, 'No temporary portal password is retained'
        assert_includes follow_up.reconciliation_note, 'account access link flow'
      ensure
        FeatureFlag.disable!(:vouchers_enabled)
      end
    end

    test 'send_account_creation_notifications skips voice-only phone user without account access delivery' do
      guardian = create(
        :constituent,
        email: nil,
        phone: unique_paper_phone,
        phone_type: :voice,
        communication_preference: :letter,
        force_password_change: true
      )
      application = create(:application, user: guardian)

      follow_up = paper_follow_up(application, quick: [guardian.id])

      FeatureFlag.enable!(:vouchers_enabled)
      begin
        NotificationService.expects(:create_and_deliver!).with(has_entry(type: 'account_created')).never
        follow_up.call
        assert_not_includes follow_up.reconciliation_note.to_s, 'account access link flow'
      ensure
        FeatureFlag.disable!(:vouchers_enabled)
      end
    end

    test 'append_proof_resubmission_delivery_warnings surfaces note when resubmission delivery failed' do
      constituent = create(:constituent, communication_preference: :email)
      application = create(:application, :in_progress, skip_proofs: true, user: constituent, income_proof_status: :rejected)
      mailer_delivery = mock('proof-resubmission-mailer-delivery')
      mailer_delivery.stubs(:deliver_now).raises(StandardError, 'smtp failed')
      ApplicationNotificationsMailer.stubs(:proof_rejected).returns(mailer_delivery)

      Current.paper_context = true
      create(
        :proof_review,
        :rejected,
        application: application,
        admin: @admin,
        proof_type: :income,
        rejection_reason: 'Missing income details',
        submission_method: :paper
      )
      Current.paper_context = false

      follow_up = paper_follow_up(application.reload)
      follow_up.call

      assert_includes follow_up.reconciliation_note,
                      'Income proof resubmission form could not be automatically sent'
      assert_includes follow_up.reconciliation_note, 'You can send it from the application page.'
    end

    # Paper identity decisions bind to the submitted identity so an interrupted review cannot approve a different
    # applicant.

    test 'a soft match refuses creation until staff decide, and writes nothing' do
      existing = create(:constituent, first_name: 'Soft', last_name: 'Match',
                                      date_of_birth: Date.new(1990, 4, 2))

      service = paper_service(soft_match_params(existing))

      assert_no_difference ['User.count', 'Application.count', 'DuplicateReviewCase.count'] do
        assert_not service.create
      end
      assert_match(/possible match/i, service.errors.join(' '))
    end

    test 'a refusal offers the candidates and a decision staff can return' do
      existing = create(:constituent, first_name: 'Soft', last_name: 'Match',
                                      date_of_birth: Date.new(1990, 4, 2))

      service = paper_service(soft_match_params(existing))
      service.create
      pending = service.identity_review

      assert pending.present?, 'staff must be shown what they are deciding about'
      assert_includes pending[:candidates].map(&:id), existing.id
      assert pending.token.present?
    end

    test 'a valid decision creates the constituent and resolves a paper intake case' do
      existing = create(:constituent, first_name: 'Soft', last_name: 'Match',
                                      date_of_birth: Date.new(1990, 4, 2))
      params = soft_match_params(existing)

      first = paper_service(params)
      first.create
      token = first.identity_review[:token]

      second = paper_service(params.merge(identity_determination: 'keep_separate', identity_rationale: 'Staff confirmed different people.', identity_review_receipt: token))
      assert_difference 'User.count', 1 do
        assert_difference 'DuplicateReviewCase.count', 1 do
          assert second.create, second.errors.inspect
        end
      end
    end

    test 'a decision cannot be carried onto a different applicant' do
      existing = create(:constituent, first_name: 'Soft', last_name: 'Match',
                                      date_of_birth: Date.new(1990, 4, 2))
      other_existing = create(:constituent, first_name: 'Another', last_name: 'Person',
                                            date_of_birth: Date.new(1988, 7, 9))
      params = soft_match_params(existing)

      first = paper_service(params)
      first.create
      token = first.identity_review[:token]

      # The second applicant also has candidates and needs a decision. Reusing the first receipt must fail.
      other = soft_match_params(other_existing).merge(identity_review_receipt: token)

      assert_no_difference 'User.count' do
        assert_not paper_service(other).create
      end
    end

    test 'a forged decision is refused' do
      existing = create(:constituent, first_name: 'Soft', last_name: 'Match',
                                      date_of_birth: Date.new(1990, 4, 2))
      params = soft_match_params(existing).merge(identity_review_receipt: "v1:#{Time.current.to_i}:#{'0' * 64}")

      assert_no_difference 'User.count' do
        assert_not paper_service(params).create
      end
    end

    test 'an applicant with no possible matches is created without any confirmation' do
      service = paper_service(base_paper_params)

      assert_difference 'User.count', 1 do
        assert service.create, service.errors.inspect
      end
      assert_equal 0, DuplicateReviewCase.where(source: :paper_intake).count
    end

    # A clear review has no staff decision to record.
    test 'an application with no possible matches records no confirmation evidence' do
      assert_no_difference "Event.where(action: 'duplicate_review_case_resolved').count" do
        assert paper_service(base_paper_params).create
      end
    end

    test 'an exact contact collision is refused and cannot be acknowledged away' do
      existing = create(:constituent, email: "collide-#{SecureRandom.hex(3)}@example.com")
      params = base_paper_params
      params[:constituent] = params[:constituent].merge(email: existing.email)

      service = paper_service(params)
      assert_no_difference 'User.count' do
        assert_not service.create
      end
      assert_match(/already exists/i, service.errors.join(' '))
      assert service.identity_review.blocked?
    end

    test 'a dependent unique-contact race is reclassified after rollback without leaking database details' do
      guardian = create(:constituent, phone: unique_paper_phone)
      params = base_paper_params.merge(
        applicant_type: 'dependent',
        guardian_id: guardian.id,
        relationship_type: 'Parent',
        email_strategy: 'dependent',
        phone_strategy: 'guardian',
        address_strategy: 'guardian'
      )
      params[:constituent] = params[:constituent].except(:email, :phone).merge(
        dependent_email: "dependent-race-#{SecureRandom.hex(4)}@example.com",
        dependent_phone: ''
      )

      clear_review = stub(invalid_input?: false, error?: false, invalid_decision?: false, blocked?: false,
                          confirmed?: false, clear?: true)
      blocked_review = stub(blocked?: true)
      Applications::PaperIdentityReview.any_instance.expects(:call).twice.returns(clear_review, blocked_review)
      Applications::UserCreationService.any_instance.expects(:call).raises(
        ActiveRecord::RecordNotUnique.new('duplicate key violates index_users_on_email')
      )

      counters = ['User.count', 'GuardianRelationship.count', 'Application.count',
                  'DuplicateReviewCase.count', 'DuplicateReviewCaseCandidate.count',
                  'Event.count', 'Notification.count']
      service = paper_service(params)
      assert_no_difference counters do
        assert_not service.create
      end

      assert_includes service.errors,
                      GuardianDependentManagementService::DEPENDENT_CONTACT_COLLISION_MESSAGE
      assert_no_match(/index_users|duplicate key/i, service.errors.join(' '))
    end

    # Resolved cases record completed staff decisions. Missing, invalid, expired, or abandoned reviews produce no
    # resolution event.
    test 'a confirmed no-match records one audit event naming what was reviewed' do
      existing = create(:constituent, first_name: 'Soft', last_name: 'Match',
                                      date_of_birth: Date.new(1990, 4, 2))
      params = soft_match_params(existing)
      first = paper_service(params)
      first.create
      confirmed = params.merge(identity_determination: 'keep_separate', identity_rationale: 'Staff confirmed different people.', identity_review_receipt: first.identity_review[:token])

      assert_difference "Event.where(action: 'duplicate_review_case_resolved').count", 1 do
        assert paper_service(confirmed).create
      end

      event = Event.where(action: 'duplicate_review_case_resolved').order(:id).last
      assert_equal @admin.id, event.user_id
      review_case = DuplicateReviewCase.find(event.metadata.fetch('duplicate_review_case_id'))
      assert_equal [existing.id], review_case.duplicate_review_case_candidates.pluck(:candidate_user_id)
      assert review_case.resolved_ignored?
      assert_equal ['name_dob'], event.metadata['reason_codes']
    end

    # Change a displayed fact while candidate IDs and reason codes stay fixed. The writer must reject the stale
    # snapshot.
    # The preceding success case uses the same receipt path, so refusal does not merely test an unusable receipt.
    test 'a decision about a candidate whose displayed facts changed is refused with zero writes' do
      existing = create(:constituent, first_name: 'Soft', last_name: 'Match',
                                      date_of_birth: Date.new(1990, 4, 2), city: 'Baltimore')
      params = soft_match_params(existing)
      first = paper_service(params)
      first.create
      token = first.identity_review[:token]
      assert token.present?, 'the test needs a real decision to invalidate'

      existing.update!(city: 'Annapolis')

      confirmed = params.merge(identity_determination: 'keep_separate', identity_rationale: 'Staff confirmed different people.', identity_review_receipt: token)
      counters = ['User.count', 'Application.count', 'DuplicateReviewCase.count',
                  "Event.where(action: 'duplicate_review_case_resolved').count"]
      assert_no_difference counters do
        service = paper_service(confirmed)

        assert_not service.create
        assert_match(/changed since you reviewed them/i, service.errors.join(' '))
      end
    end

    # Use database assertions for rollback. In-memory persisted? cannot establish durable state.
    test 'a failure after the application saves leaves nothing durable and no ghost id' do
      ProofAttachmentService.stubs(:attach_proof).returns(
        { success: false, error: StandardError.new('storage refused the proof') }
      )
      params = base_paper_params.merge(
        income_proof_action: 'upload_only',
        income_proof: uploaded_pdf
      )

      service = paper_service_with_proofs(params)

      # Include related records so a partial rollback cannot pass by preserving only user and application counts.
      counters = ['Application.count', 'User.count', 'Event.count', 'Notification.count',
                  'DuplicateReviewCase.count', 'GuardianRelationship.count',
                  'ProofReview.count', 'ActiveStorage::Attachment.count', 'ActiveStorage::Blob.count']
      assert_no_difference counters do
        assert_no_enqueued_jobs do
          assert_not service.create
        end
      end
      assert_includes service.errors.join(' '), 'storage refused the proof'
      # A rolled-back record must not retain an ID for a nonexistent application.
      assert_nil service.application&.id
    end

    test 'an explained proof failure is not followed by the generic step name' do
      ProofAttachmentService.stubs(:attach_proof).returns(
        { success: false, error: StandardError.new('storage refused the proof') }
      )
      params = base_paper_params.merge(
        income_proof_action: 'upload_only',
        income_proof: uploaded_pdf
      )

      service = paper_service_with_proofs(params)
      service.create

      assert_includes service.errors.join(' '), 'storage refused the proof'
      assert_not_includes service.errors, 'Proof upload failed'
    end

    test 'create restores the caller context before identity evidence and follow-up' do
      [nil, false, true].each do |outer|
        Current.paper_context = outer
        params = base_paper_params
        params[:constituent] = params[:constituent].merge(last_name: "Context#{outer.inspect}")
        service = paper_service_with_proofs(params)
        seen = record_paper_context(service, :create_application, :reconcile_after_paper_write)
        intake = service.instance_variable_get(:@applicant_intake)
        intake_context = record_paper_context(intake, :call, :record_identity_decision!)

        with_constructed_paper_context(PaperDocumentDispositions, seen, :documents) do
          with_constructed_paper_context(PaperCreationFollowUp, seen, :follow_up) do
            assert service.create, service.errors.inspect
          end
        end

        assert_equal({ call: true, record_identity_decision!: outer }, intake_context)
        assert_equal({ create_application: true, documents: true, follow_up: outer,
                       reconcile_after_paper_write: outer }, seen)
        if outer.nil?
          assert_nil Current.paper_context
        else
          assert_equal outer, Current.paper_context
        end
      end
    end

    test 'a failed create restores the caller paper context' do
      Current.paper_context = false
      service = paper_service_with_proofs(base_paper_params.merge(application: {}))

      assert_not service.create
      assert_equal false, Current.paper_context
    end

    # ProofReview invokes post-review actions after commit. Failure then must not invite a duplicate submission.
    test 'a post-commit callback failure reports success with a warning, not failure' do
      Applications::ProofDecisionFollowUp.any_instance.stubs(:call).raises(StandardError, 'after commit exploded')
      params = base_paper_params.merge(id_proof_action: 'reject', id_proof_rejection_reason: 'none_provided')

      service = paper_service_with_proofs(params)

      assert_difference ['Application.count', 'User.count'], 1 do
        assert service.create, "a committed application must not be reported as a failure: #{service.errors.inspect}"
      end
      assert Application.exists?(service.application.id), 'the application really did commit'
      assert_match(/follow-up step did not finish/i, service.warning_message)
    end

    # Failed commit verification leaves the outcome unknown. A retry form could duplicate a committed application.
    test 'a confirmed callback failure remains successful when recipient associations cannot be loaded' do
      Applications::ProofDecisionFollowUp.any_instance.stubs(:call).raises(StandardError, 'after commit exploded')
      service = paper_service_with_proofs(base_paper_params.merge(id_proof_action: 'reject', id_proof_rejection_reason: 'none_provided'))
      original_new = PaperCreationFollowUp.method(:new)
      refuse_recipient_queries = lambda do |**args|
        application = args.fetch(:application)
        application.stubs(:user).raises(ActiveRecord::ConnectionNotEstablished, 'recipient lookup unavailable')
        application.stubs(:managing_guardian).raises(ActiveRecord::ConnectionNotEstablished, 'recipient lookup unavailable')
        original_new.call(**args)
      end

      PaperCreationFollowUp.stub(:new, refuse_recipient_queries) do
        assert service.create, service.errors.inspect
      end

      assert service.commit_confirmed?
      assert Application.exists?(service.application.id)
      assert Event.exists?(action: 'application_post_creation_step_failed', auditable_id: service.application.id)
    end

    test 'an unexpected follow-up escape retains guidance accumulated before the escape' do
      applicant = create(:constituent, force_password_change: true)
      params = { existing_constituent_id: applicant.id, contact_info_verified: true,
                 contact_info_mode: 'on_file', application: @application_params }
      service = PaperApplicationService.new(params: params, admin: @admin, skip_proof_processing: true,
                                            quick_created_portal_user_ids: [applicant.id])
      FeatureFlag.enable!(:vouchers_enabled)
      NotificationService.stubs(:create_and_deliver!).raises(StandardError, 'delivery unavailable')
      PaperCreationFollowUp.any_instance.stubs(:log_error).raises(StandardError, 'diagnostics unavailable')

      assert service.create, service.errors.inspect
      assert_includes service.warning_message, 'account access link flow'
      assert_includes service.warning_message, 'a follow-up step did not finish'
      assert Application.exists?(service.application.id)
    ensure
      FeatureFlag.disable!(:vouchers_enabled)
    end

    test 'an unverifiable commit is not reported as a failure' do
      Applications::ProofDecisionFollowUp.any_instance.stubs(:call).raises(StandardError, 'after commit exploded')
      Application.stubs(:exists?).raises(ActiveRecord::ConnectionNotEstablished, 'database went away')
      params = base_paper_params.merge(id_proof_action: 'reject', id_proof_rejection_reason: 'none_provided')

      service = paper_service_with_proofs(params)

      assert service.create, 'an unconfirmed commit must not be reported as a failure'
      assert_not service.commit_confirmed?, 'the caller must be told the write was not verified'
      assert_match(/could not be confirmed/i, service.warning_message)
      assert_match(/could create a duplicate/i, service.warning_message)
    end

    test 'a failure in one post-creation step is named and does not cancel the others' do
      Applications::PaperCreationFollowUp.any_instance.stubs(:send_notifications)
                                         .raises(StandardError, 'notification exploded')

      service = paper_service(base_paper_params)

      # Explicit expectations also detect skipped steps, which an absent warning would miss.
      Applications::PaperCreationFollowUp.any_instance.expects(:append_proof_resubmission_delivery_warnings).once
      Applications::PaperCreationFollowUp.any_instance.expects(:request_provider_info_if_missing).once

      assert service.create
      assert_match(/notifications did not finish/i, service.warning_message)
      assert Event.exists?(action: 'application_created', auditable_id: service.application.id),
             'the audit event runs first and must be unaffected'

      # The audit record must outlast the flash warning.
      failure = Event.where(action: 'application_post_creation_step_failed',
                            auditable_id: service.application.id).order(:id).last
      assert_not_nil failure, 'the incomplete step should be recorded durably'
      assert_equal 'notifications', failure.metadata['step']
    end

    # Isolate the creation audit so its failure cannot skip notifications, proof delivery review, or the provider
    # request.
    test 'a failed creation audit does not cancel the steps after it' do
      Applications::PaperCreationFollowUp.any_instance.stubs(:log_application_creation)
                                         .raises(StandardError, 'audit write exploded')

      service = paper_service(base_paper_params)

      # Explicit expectations also detect skipped steps.
      Applications::PaperCreationFollowUp.any_instance.expects(:send_notifications).once
      Applications::PaperCreationFollowUp.any_instance.expects(:append_proof_resubmission_delivery_warnings).once
      Applications::PaperCreationFollowUp.any_instance.expects(:request_provider_info_if_missing).once

      assert service.create
      assert_match(/creation audit event did not finish/i, service.warning_message)
    end

    # The wrapper must observe a failed provider result so it can record the named failure durably.
    test 'a failed provider request is named and recorded like any other step' do
      Applications::RequestProviderInfo.any_instance.stubs(:call).returns(
        BaseService::Result.new(success: false, message: 'the secure form could not be delivered.', data: nil)
      )
      params = base_paper_params.merge(no_certifying_professional_information: '1')

      service = paper_service(params)

      assert service.create
      assert_match(/certifying provider request did not finish/i, service.warning_message)
      assert_match(/You can send it from the application page/i, service.warning_message)

      failure = Event.where(action: 'application_post_creation_step_failed',
                            auditable_id: service.application.id).order(:id).last
      assert_not_nil failure, 'a failed provider request must outlive the flash'
      assert_equal 'the certifying provider request', failure.metadata['step']
    end

    test 'a raised provider request failure is named and recorded like any other step' do
      Applications::RequestProviderInfo.any_instance.stubs(:call).raises(StandardError, 'delivery exploded')
      params = base_paper_params.merge(no_certifying_professional_information: '1')

      service = paper_service(params)

      assert service.create
      assert_match(/certifying provider request did not finish/i, service.warning_message)
      # A raised provider error must retain manual-send guidance.
      assert_match(/You can send it from the application page/i, service.warning_message)

      failure = Event.where(action: 'application_post_creation_step_failed',
                            auditable_id: service.application.id).order(:id).last
      assert_not_nil failure
      assert_equal 'the certifying provider request', failure.metadata['step']
      # Record the underlying error class so the audit event identifies the cause instead of the staff-facing wrapper.
      assert_equal 'StandardError', failure.metadata['error_class'],
                   'the audit event must record the underlying error, not the typed wrapper'
    end

    # Record a confirmed callback failure durably because the flash warning is temporary.
    test 'a confirmed post-commit callback failure is recorded durably' do
      Applications::ProofDecisionFollowUp.any_instance.stubs(:call).raises(StandardError, 'after commit exploded')
      params = base_paper_params.merge(id_proof_action: 'reject', id_proof_rejection_reason: 'none_provided')

      service = paper_service_with_proofs(params)

      assert service.create
      assert service.commit_confirmed?, 'this scenario is the confirmed-commit one'

      failure = Event.where(action: 'application_post_creation_step_failed',
                            auditable_id: service.application.id).order(:id).last
      assert_not_nil failure, 'a confirmed callback failure must outlive the flash'
      assert_equal 'a post-commit callback', failure.metadata['step'],
                   'the callback path must stay distinguishable from the steps we run ourselves'
    end

    # More record-dependent work could fail after commit verification fails and incorrectly offer a retry form.
    test 'an unverifiable commit does no further work against the record' do
      Applications::ProofDecisionFollowUp.any_instance.stubs(:call).raises(StandardError, 'after commit exploded')
      Application.stubs(:exists?).raises(ActiveRecord::ConnectionNotEstablished, 'database went away')
      params = base_paper_params.merge(id_proof_action: 'reject', id_proof_rejection_reason: 'none_provided')

      service = paper_service_with_proofs(params)

      Applications::PaperCreationFollowUp.any_instance.expects(:call).never
      Applications::PaperApplicationService.any_instance.expects(:reconcile_after_paper_write).never

      assert service.create, 'an unconfirmed commit stays on the success side'
      assert_not service.commit_confirmed?
    end

    # Creation audit precedes notifications so a delivery failure cannot skip it.
    test 'the creation audit event survives a notification failure' do
      Applications::PaperCreationFollowUp.any_instance.stubs(:send_notifications)
                                         .raises(StandardError, 'notification exploded')

      service = nil
      assert_difference "Event.where(action: 'application_created').count", 1 do
        service = paper_service(base_paper_params)
        assert service.create
      end

      event = Event.where(action: 'application_created').order(:id).last
      assert_equal service.application.id, event.auditable_id
    end

    # Distinct step names must produce distinct failure events within the deduplication window.
    test 'two different post-creation failures are recorded separately' do
      Applications::PaperCreationFollowUp.any_instance.stubs(:send_notifications)
                                         .raises(StandardError, 'notification exploded')
      Applications::PaperCreationFollowUp.any_instance.stubs(:append_proof_resubmission_delivery_warnings)
                                         .raises(StandardError, 'delivery check exploded')

      service = paper_service(base_paper_params)

      assert service.create
      steps = Event.where(action: 'application_post_creation_step_failed',
                          auditable_id: service.application.id).map { |event| event.metadata['step'] }
      assert_equal ['notifications', 'proof delivery checks'].sort, steps.sort,
                   "both failures should be recorded, got: #{steps.inspect}"
      assert_match(/notifications did not finish/i, service.warning_message)
      assert_match(/proof delivery checks did not finish/i, service.warning_message)
    end

    # Reconciliation and other follow-up warnings must both survive.
    test 'a post-commit failure and a reconciliation failure are both reported' do
      Applications::ProofDecisionFollowUp.any_instance.stubs(:call).raises(StandardError, 'after commit exploded')
      Application.any_instance.stubs(:reconcile_workflow_state!).raises(StandardError, 'reconciliation exploded')
      params = base_paper_params.merge(id_proof_action: 'reject', id_proof_rejection_reason: 'none_provided')

      service = paper_service_with_proofs(params)

      assert service.create
      assert_match(/follow-up step did not finish/i, service.warning_message)
      assert_match(/verify this application status/i, service.warning_message)
    end

    # Reconciliation failure after commit must preserve success and provide a warning.
    test 'a reconciliation failure after commit still reports success with a warning' do
      Application.any_instance.stubs(:reconcile_workflow_state!).raises(StandardError, 'reconciliation exploded')

      service = paper_service(base_paper_params)

      assert_difference ['Application.count', 'User.count'], 1 do
        assert service.create, "expected success with a warning, got errors: #{service.errors.inspect}"
      end
      assert_includes service.reconciliation_note.to_s, 'verify this application status'
      assert Application.exists?(service.application.id), 'the committed application must still be there'
    end

    # The writer must validate submitted IDs independently of picker eligibility.
    test 'a forged existing_constituent_id naming a retired merged record is refused' do
      survivor = create(:constituent)
      retired = create(:constituent, merged_into_user: survivor)
      params = base_paper_params.merge(existing_constituent_id: retired.id, contact_info_verified: '1')

      assert_no_difference ['Application.count', 'User.count'] do
        service = paper_service(params)

        assert_not service.create
        assert_includes service.errors.join(' '), 'not eligible as an applicant'
      end
    end

    # The case links to existing identity records. Do not repeat raw identity facts or the receipt in event metadata.
    test 'the confirmation event carries no raw identity facts and no token' do
      existing = create(:constituent, first_name: 'Soft', last_name: 'Match',
                                      date_of_birth: Date.new(1990, 4, 2))
      params = soft_match_params(existing)
      first = paper_service(params)
      first.create
      token = first.identity_review[:token]

      paper_service(params.merge(identity_determination: 'keep_separate', identity_rationale: 'Staff confirmed different people.', identity_review_receipt: token)).create
      event = Event.where(action: 'duplicate_review_case_resolved').order(:id).last

      serialized = event.metadata.to_json
      assert_not_includes serialized, token
      [params[:constituent][:first_name], params[:constituent][:email],
       params[:constituent][:phone]].each do |fact|
        assert_not_includes serialized, fact.to_s
      end
    end

    # Application creation precedes identity evidence. This failure therefore occurs before the resolution event is
    # written.
    test 'a failure after the confirmation rolls the event back with everything else' do
      # Use a soft match so a successful submission would record a decision.
      existing = create(:constituent, first_name: 'Soft', last_name: 'Match',
                                      date_of_birth: Date.new(1990, 4, 2))
      params = soft_match_params(existing)
      first = paper_service(params)
      first.create
      confirmed = params.merge(identity_determination: 'keep_separate', identity_rationale: 'Staff confirmed different people.', identity_review_receipt: first.identity_review[:token])

      service = paper_service(confirmed)
      service.stubs(:create_application).returns(false)

      assert_no_difference ['User.count', 'Application.count',
                            "Event.where(action: 'duplicate_review_case_resolved').count"] do
        assert_not service.create
      end
    end

    test 'a refused review writes no confirmation evidence' do
      existing = create(:constituent, first_name: 'Soft', last_name: 'Match',
                                      date_of_birth: Date.new(1990, 4, 2))

      assert_no_difference "Event.where(action: 'duplicate_review_case_resolved').count" do
        paper_service(soft_match_params(existing)).create
        paper_service(soft_match_params(existing).merge(identity_review_receipt: "v1:#{Time.current.to_i}:#{'0' * 64}")).create
      end
    end

    private

    def existing_contact_edit_params(scenario)
      subject = create(:constituent)
      params = { constituent: {}, application: @application_params }
      if scenario == :dependent
        guardian = create(:constituent)
        create(:guardian_relationship, guardian_user: guardian, dependent_user: subject, relationship_type: 'Parent')
        params.merge!(applicant_type: 'dependent', guardian_id: guardian.id, dependent_id: subject.id, relationship_type: 'Parent')
      else
        params.merge!(applicant_type: 'self', existing_constituent_id: subject.id,
                      contact_info_mode: 'update', contact_info_verified: true)
      end
      [subject, params]
    end

    def pending_contact_authority(subject)
      subject.totp_credentials.create!(secret: ROTP::Base32.random, nickname: 'Existing applicant app', last_used_at: 1.minute.ago)
      record = subject.sessions.create!(
        ip_address: '127.0.0.1', user_agent: 'Existing paper applicant session',
        reauthenticated_at: Time.current, reauthenticated_security_version: subject.security_version
      )
      change = Users::ContactChange.new(user: subject, actor: subject, session: record, token: record.session_token)
                                   .request!(kind: 'email', proposed_value: "paper-pending-#{SecureRandom.hex(5)}@example.test")
      change.update!(new_confirmed_at: Time.current, old_confirmed_at: Time.current)
      pending_mfa = subject.generate_token_for(:two_factor_sign_in)
      assert_equal subject, User.find_by_token_for(:two_factor_sign_in, pending_mfa)
      assert record.freshly_authenticated?(user: subject)
      [record, change, pending_mfa]
    end

    # Records Current.paper_context as each private step begins.
    def record_paper_context(service, *steps)
      seen = {}
      steps.each do |step|
        original = service.method(step)
        service.define_singleton_method(step) do |*args|
          seen[step] = Current.paper_context
          original.call(*args)
        end
      end
      seen
    end

    def with_constructed_paper_context(klass, seen, key, &)
      original_new = klass.method(:new)
      observe = lambda do |**args|
        object = original_new.call(**args)
        original_call = object.method(:call)
        object.define_singleton_method(:call) do
          seen[key] = Current.paper_context
          original_call.call
        end
        object
      end
      klass.stub(:new, observe, &)
    end

    def paper_follow_up(application, created: [], quick: [])
      PaperCreationFollowUp.new(application: application, admin: @admin, params: {},
                                constituent: application.user, guardian_user_for_app: application.managing_guardian,
                                created_portal_user_ids: created.map(&:to_s),
                                quick_created_portal_user_ids: quick.map(&:to_s), warnings: [])
    end

    def expect_proofs_uploaded_for_review
      %i[income residency id].each do |proof_type|
        ProofAttachmentService.expects(:attach_proof).with(
          has_entries(proof_type: proof_type, status: :not_reviewed, admin: @admin, submission_method: :paper)
        ).returns({ success: true })
      end
    end

    def confirmed_paper_service(params, **)
      PaperApplicationService.new(params: confirmed_paper_params(params, admin: @admin), admin: @admin, **)
    end

    def paper_service(params)
      PaperApplicationService.new(params: params, admin: @admin, skip_proof_processing: true)
    end

    # Keep proof processing active for failures inside that step.
    def paper_service_with_proofs(params)
      PaperApplicationService.new(params: params, admin: @admin)
    end

    # What the checked-in baseline says staff and applicants read for a document that was not provided.
    def none_provided_text(proof_type)
      Baseline::RejectionReasons::DEFINITIONS.find { |d| d[:code] == 'none_provided' && d[:proof_type] == proof_type }.fetch(:en_body)
    end

    def base_paper_params
      { constituent: @constituent_params.merge(email: "paper-#{SecureRandom.hex(4)}@example.com",
                                               phone: unique_paper_phone),
        application: @application_params }
    end

    # Match name and date of birth with distinct contact to produce a soft match instead of a contact collision.
    def soft_match_params(existing)
      params = base_paper_params
      params[:constituent] = params[:constituent].merge(
        first_name: existing.first_name,
        last_name: existing.last_name,
        date_of_birth: existing.date_of_birth
      )
      params
    end

    def existing_dependent_service_params(guardian, dependent, address_strategy: 'guardian', **overrides)
      params = {
        applicant_type: 'dependent',
        guardian_id: guardian.id,
        dependent_id: dependent.id,
        relationship_type: 'Parent',
        email_strategy: 'guardian',
        phone_strategy: 'guardian',
        address_strategy: address_strategy,
        constituent: { hearing_disability: true },
        application: @application_params
      }.merge(overrides)
      params.delete(:address_strategy) if address_strategy.nil?
      params
    end
  end
end
