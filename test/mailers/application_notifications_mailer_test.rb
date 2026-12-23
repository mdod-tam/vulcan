# frozen_string_literal: true

require 'test_helper'
require_relative 'email_template_mock_helper'

class ApplicationNotificationsMailerTest < ActionMailer::TestCase
  include PdfTextHelper
  include ActiveJob::TestHelper
  include EmailTemplateMockHelper
  include Mailers::ApplicationNotificationsHelper

  setup do
    ensure_system_audit_actor!
    setup_email_template_mocks
    setup_email_template_stubs
    create_test_data
    stub_url_helpers
    stub_shared_partial_helpers
    set_expected_subjects
    @application.update_column(:needs_review_since, 4.days.ago)
    clear_emails
  end

  test 'secure request email uses persisted delivery owner locale' do
    owner = create(:constituent, locale: 'es')
    recipient = create(:constituent, locale: 'en')
    application = create(:application, user: recipient)
    form = create(:secure_request_form, application: application, recipient: recipient,
                                        recipient_email: owner.email, delivery_owner: owner,
                                        delivery_source: 'managing_guardian')
    spanish_template = mock_template('Spanish delivery owner', 'Spanish message for {{ user_first_name }}')
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_provider_info_requested', format: :text, locale: 'es').returns(spanish_template)
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_provider_info_requested', format: :text, locale: 'en').returns(@mock_requested_text)

    mail = ApplicationNotificationsMailer.provider_info_requested(application, form, secure_url: 'https://example.test/secure').deliver_now

    assert_equal [owner.email], mail.to
    assert_equal 'Spanish delivery owner', mail.subject
    assert_includes decoded_text_part(mail), 'Spanish message'
  end

  %i[proof_requested proof_rejected].each do |action|
    test "#{action} email uses persisted owner language and safe default locale" do
      owner = create(:constituent, locale: 'es')
      recipient = create(:constituent, locale: 'en')
      form = create(:secure_request_form, application: @application, recipient: recipient,
                                          kind: :income_proof_resubmission, delivery_owner: owner,
                                          recipient_email: owner.email, delivery_source: 'managing_guardian')
      %w[es en].each do |locale|
        template = mock_template("#{locale} delivery", "#{locale} message {{ proof_type_formatted }}")
        EmailTemplate.stubs(:find_with_locale).with(name: "application_notifications_#{action}", format: :text, locale: locale).returns(template)
      end
      %w[es unsupported].each do |locale|
        owner.update!(locale: locale)
        form.reload
        argument = action == :proof_requested ? :income : @proof_review
        mail = ApplicationNotificationsMailer.public_send(action, @application, argument,
                                                          recipient: recipient, secure_request_form: form,
                                                          secure_upload_url: 'https://example.test/secure').deliver_now
        expected_locale = locale == 'es' ? 'es' : I18n.default_locale.to_s
        assert_equal [owner.email], mail.to
        assert_equal "#{expected_locale} delivery", mail.subject
        assert_includes decoded_text_part(mail), "#{expected_locale} message"
        assert_includes decoded_text_part(mail), I18n.t('secure_proof_forms.proof_types.income', locale: expected_locale)
      end
    end
  end

  test 'secure request letters render provider and both proof states in the delivery owner language' do
    EmailTemplate.unstub(:find_with_locale)
    %i[header_text footer_text].each { |helper| ApplicationNotificationsMailer.any_instance.unstub(helper) }
    %w[email_header_text email_footer_text].each do |template_name|
      EmailTemplate.where(name: template_name, format: :text).destroy_all
      %w[en es].each do |locale|
        suffix = locale == 'es' ? '_es' : ''
        load Rails.root.join("db/seeds/email_templates/#{template_name}#{suffix}.rb")
      end
    end
    %w[provider_info_requested proof_requested proof_rejected].each do |action|
      EmailTemplate.where(name: "application_notifications_#{action}", format: :text).destroy_all
      %w[en es].each do |locale|
        suffix = locale == 'es' ? '_es' : ''
        load Rails.root.join("db/seeds/email_templates/application_notifications_#{action}#{suffix}.rb")
      end
    end
    recipient = @application.user
    owner = create(:constituent, locale: 'es', physical_address_1: '9 Guardian Way')
    create(:guardian_relationship, guardian_user: owner, dependent_user: recipient)
    @application.update!(managing_guardian: owner)
    %w[en es].each do |locale|
      owner.update!(locale: locale)
      %i[provider_info_requested proof_requested proof_rejected].each do |action|
        form = create(:secure_request_form, application: @application, recipient: recipient,
                                            kind: action == :provider_info_requested ? :provider_info_request : :income_proof_resubmission,
                                            recipient_channel: :letter, recipient_email: nil, recipient_phone: nil,
                                            delivery_owner: owner, delivery_source: 'managing_guardian')
        delivery = if action == :provider_info_requested
                     ApplicationNotificationsMailer.provider_info_requested(@application, form, letter_recipient: owner)
                   else
                     argument = action == :proof_requested ? :income : @proof_review
                     ApplicationNotificationsMailer.public_send(action, @application, argument,
                                                                recipient: recipient, secure_request_form: form,
                                                                letter_recipient: owner)
                   end
        assert_difference('PrintQueueItem.count', 1) { assert_no_emails { delivery.deliver_now } }
        item = PrintQueueItem.order(:created_at).last
        assert_equal owner.id, item.constituent_id
        pdf_path = Rails.root.join("tmp/capybara/secure-request-#{action}-#{locale}.pdf")
        pdf_path.dirname.mkpath
        File.binwrite(pdf_path, item.pdf_letter.download)
        File.write(pdf_path.sub_ext('.json'), JSON.pretty_generate(
                                                generated_at: Time.current.iso8601, target_root: Rails.root.to_s,
                                                test_class: self.class.name, test_name: name, delivery_owner_id: owner.id,
                                                locale: locale, action: action, pdf_path: pdf_path.to_s
                                              ))
        assert_operator pdf_path.size, :>, 1_000
        unless action == :provider_info_requested
          pdf_text = extracted_pdf_text(item.pdf_letter.download)
          assert_includes pdf_text, I18n.t('secure_proof_forms.proof_types.income', locale: locale)
          assert_not_includes pdf_text, I18n.l(3.years.from_now.to_date, format: :long, locale: locale) if action == :proof_rejected
        end
        form.revoke!(actor: @admin, reason: :replacement_request)
      end
    end
  end

  test 'a Spanish approval email renders every generated fragment in Spanish when the ambient locale is English' do
    use_real_email_templates('application_notifications_proof_approved')
    recipient = create(:constituent, locale: 'es')
    application = create(:application, :with_approved_proofs, id_proof_status: :approved, user: recipient)
    proof_review = create(:proof_review, :with_income_proof, application: application)
    assert application.all_proofs_approved?

    body = I18n.with_locale(:en) { decoded_text_part(ApplicationNotificationsMailer.proof_approved(application, proof_review).deliver_now) }

    assert_includes body, I18n.t('secure_proof_forms.proof_types.income', locale: :es)
    assert_includes body, I18n.t('application_notifications.proof_approved.all_proofs_approved', locale: :es)
    assert_not_includes body, I18n.t('secure_proof_forms.proof_types.income', locale: :en)
    assert_not_includes body, I18n.t('application_notifications.proof_approved.all_proofs_approved', locale: :en)
  end

  %w[en es].each do |locale|
    test "#{locale} missing certification letter gives applicants a postal response path" do
      use_real_email_templates('application_notifications_disability_certification_not_provided')
      user = Current.instance.set(paper_context: true) do
        create(:constituent, email: nil, locale: locale, communication_preference: :letter)
      end
      application = create(:application, user: user)

      assert_no_emails { ApplicationNotificationsMailer.disability_certification_not_provided(application).deliver_now }

      letter = PrintQueueItem.find_by!(application: application, constituent: user)
      text = extracted_pdf_text(letter.pdf_letter.download).squish
      assert_includes text, locale == 'en' ? 'Mail a copy of the completed form' : 'Envíe por correo postal una copia del formulario'
      assert_includes text, ProgramContact.office_address
      assert_includes text, locale == 'en' ? "application number #{application.id}" : "número de solicitud #{application.id}"
      assert_includes text, locale == 'en' ? 'If you need a blank form' : 'Si necesita un formulario en blanco'
      assert_not_includes text, 'NEXT STEPS'
      assert_not_includes text, 'PRÓXIMOS PASOS'
    end

    test "#{locale} pending proof request uses normal application review copy in email and letter" do
      use_real_email_templates('application_notifications_proof_requested')
      @user.update!(locale: locale)
      explanation = I18n.t('applications.proof_resubmission.request_explanation.pending',
                           proof: I18n.t('secure_proof_forms.proof_types.income', locale: locale), locale: locale)
      assert_proof_request_copy(application: @application, owner: @user, locale: locale, explanation: explanation,
                                excluded: I18n.t('applications.proof_resubmission.request_explanation.income_update', locale: locale))
    end

    test "#{locale} approved income update tells the guardian MAT remains approved in email and letter" do
      use_real_email_templates('application_notifications_proof_requested')
      guardian = create(:constituent, locale: locale)
      dependent = create(:constituent, locale: locale == 'en' ? 'es' : 'en', hearing_disability: true, vision_disability: true)
      create(:guardian_relationship, guardian_user: guardian, dependent_user: dependent)
      application = create(:application, :approved, :with_all_proofs, user: dependent, managing_guardian: guardian,
                                                                      disability_certification_status: :approved)
      explanation = I18n.t('applications.proof_resubmission.request_explanation.income_update', locale: locale)
      assert_includes explanation, locale == 'en' ? 'Your MAT application remains approved.' : 'Su solicitud de MAT sigue aprobada.'
      assert_proof_request_copy(application: application, owner: guardian, locale: locale, explanation: explanation,
                                excluded: I18n.t('applications.proof_resubmission.request_explanation.pending',
                                                 proof: I18n.t('secure_proof_forms.proof_types.income', locale: locale), locale: locale))
      assert application.reload.status_approved?
    end

    test "#{locale} rejected ICC proof requests a replacement without reopening MAT approval" do
      use_real_email_templates('application_notifications_proof_rejected')
      user = create(:constituent, locale: locale)
      application = build(:application, :approved, user:, fulfillment_type: :voucher)
      review = build(:proof_review, application:, proof_type: :income, status: :rejected, rejection_reason: 'Blurry photo')
      url = 'https://example.test/secure-proof-replacement'
      message = decoded_text_part(ApplicationNotificationsMailer.proof_rejected(application, review, secure_upload_url: url).message)

      assert_includes message, I18n.t('applications.proof_resubmission.rejection_explanation.income_update', locale:)
      assert_includes message, I18n.t('applications.proof_resubmission.rejection_explanation.voucher', locale:)
      assert_not_includes message, I18n.t('applications.proof_resubmission.rejection_explanation.pending', locale:)
      assert_includes message, review.rejection_reason
      assert_includes message, url
      assert_predicate application, :status_approved?
    end
  end

  test 'a Spanish proof-received email names the proof in Spanish when the ambient locale is English' do
    use_real_email_templates('application_notifications_proof_received')
    application = create(:application, user: create(:constituent, locale: 'es'))

    body = I18n.with_locale(:en) { decoded_text_part(ApplicationNotificationsMailer.proof_received(application, :income).deliver_now) }

    assert_includes body, I18n.t('secure_proof_forms.proof_types.income', locale: :es)
    assert_not_includes body, I18n.t('secure_proof_forms.proof_types.income', locale: :en)
  end

  { 'en' => 'Previously Approved documentation remains approved',
    'es' => 'Documentos recibidos - referencia Approved' }.each do |locale, subject|
    test "#{locale} edited receipt subject agrees in preview email and printed letter" do
      use_real_email_templates('application_notifications_proof_received')
      template = EmailTemplate.find_by!(name: 'application_notifications_proof_received', format: :text, locale: locale)
      template.update!(subject: subject)
      @user.update!(locale: locale, communication_preference: :email)
      sample_data = EmailTemplates::SampleData.for_template(template, locale: locale, subject: subject)
      preview_subject, = template.render(**sample_data)

      email = ApplicationNotificationsMailer.proof_received(@application, :income).deliver_now

      assert_equal subject, preview_subject
      assert_equal preview_subject, email.subject
      @user.update!(communication_preference: :letter)
      assert_difference 'PrintQueueItem.count', 1 do
        assert_no_emails { ApplicationNotificationsMailer.proof_received(@application, :income).deliver_now }
      end
      assert_includes extracted_pdf_text(PrintQueueItem.order(:id).last.pdf_letter.download), subject
    end
  end

  test 'a Spanish registration email explains how to start an application' do
    use_real_email_templates('application_notifications_registration_confirmation')
    Users::Vendor.stubs(:active).returns(Users::Vendor.none)

    body = I18n.with_locale(:en) do
      decoded_text_part(ApplicationNotificationsMailer.registration_confirmation(create(:constituent, locale: 'es')).deliver_now)
    end

    assert_includes body, 'Su cuenta de MAT está lista. Inicie sesión para comenzar su solicitud.'
    assert_not_includes body, 'MINORISTAS AUTORIZADOS'
  end

  %w[en es].each do |locale|
    test "#{locale} rejection notices retain the final correction attempt and follow the archived state" do
      use_real_email_templates('application_notifications_proof_rejected', 'application_notifications_max_rejections_reached')
      @user.update!(locale: locale)
      reapply_date = 3.years.from_now.to_date
      future_dates = [I18n.l(reapply_date, format: :long, locale: locale), reapply_date.strftime('%B %d, %Y')].uniq

      secure_upload_url = 'https://example.test/corrected-document'
      [[ProofReview::MAX_REJECTIONS - 1, 2], [ProofReview::MAX_REJECTIONS, 1], [ProofReview::MAX_REJECTIONS + 1, 0]].each do |rejections, attempts|
        @application.update!(total_rejections: rejections)
        @application.transition_status!(:archived, actor: @admin) if attempts.zero?
        mail = ApplicationNotificationsMailer.proof_rejected(@application, @proof_review, secure_upload_url: secure_upload_url).deliver_now
        body = decoded_text_part(mail)
        archived_message = I18n.t('application_notifications.proof_rejected.archived_message', locale: locale)

        assert_equal [@user.email], mail.to
        if attempts.zero?
          assert_includes body, archived_message
          assert_not_includes body, secure_upload_url
        else
          assert_includes body, I18n.t('application_notifications.proof_rejected.remaining_attempts_message', count: attempts, locale: locale)
          assert_includes body, secure_upload_url
          assert_not_includes body, archived_message
        end
        future_dates.each { |date| assert_not_includes body, date }
        assert_no_match(/%[<{]\w+[>}]s?/, body)
      end

      body = decoded_text_part(ApplicationNotificationsMailer.max_rejections_reached(@application).deliver_now)
      closure = locale == 'es' ? 'Su solicitud actual no puede avanzar' : 'Your current application cannot proceed'
      future_guidance = locale == 'es' ? 'Si presenta una nueva solicitud' : 'If you submit a new application'
      assert_includes body, closure
      assert_includes body, future_guidance
      future_dates.each { |date| assert_not_includes body, date }
      assert_no_match(/%[<{]\w+[>}]s?/, body)
    end
  end

  private

  def assert_proof_request_copy(application:, owner:, locale:, explanation:, excluded:)
    secure_url = 'https://example.test/secure-proof-update'
    %i[email letter].each do |channel|
      form = create(:secure_request_form, application: application, recipient: application.user, delivery_owner: owner,
                                          delivery_source: owner == application.user ? 'constituent' : 'managing_guardian',
                                          kind: :income_proof_resubmission, recipient_channel: channel,
                                          recipient_email: channel == :email ? owner.email : nil, recipient_phone: nil)
      delivery = ApplicationNotificationsMailer.proof_requested(application, :income, recipient: application.user,
                                                                                      secure_request_form: form, letter_recipient: owner,
                                                                                      secure_upload_url: channel == :email ? secure_url : nil)
      body = I18n.with_locale(locale == 'en' ? :es : :en) do
        if channel == :email
          email = delivery.deliver_now
          assert_equal [owner.email], email.to
          assert_includes decoded_text_part(email), secure_url
          decoded_text_part(email)
        else
          assert_difference('PrintQueueItem.count', 1) { assert_no_emails { delivery.deliver_now } }
          item = PrintQueueItem.order(:created_at, :id).last
          assert_equal owner.id, item.constituent_id
          text = extracted_pdf_text(item.pdf_letter.download)
          assert_not_includes text, secure_url
          assert_not_includes text, locale == 'en' ? 'Use the secure upload link below.' : 'Use el enlace de carga segura'
          text
        end
      end
      compact_body = body.gsub(/\s+/, '')
      assert_includes compact_body, explanation.gsub(/\s+/, '')
      assert_not_includes compact_body, excluded.gsub(/\s+/, '')
      assert_no_match(/%[<{]\w+[>}]s?/, body)
      form.revoke!(actor: @admin, reason: :replacement_request)
    end
  end

  # The default mocks return canned bodies that omit the variables generated fragments fill, so render the seeded
  # templates themselves.
  def use_real_email_templates(*names)
    EmailTemplate.unstub(:find_with_locale)
    %i[header_text footer_text].each { |helper| ApplicationNotificationsMailer.any_instance.unstub(helper) }
    (%w[email_header_text email_footer_text] + names).each do |template_name|
      EmailTemplate.where(name: template_name, format: :text).destroy_all
      %w[en es].each do |locale|
        load Rails.root.join("db/seeds/email_templates/#{template_name}#{'_es' if locale == 'es'}.rb")
      end
    end
  end

  def setup_email_template_mocks
    @mock_approved_text = mock_template('Mock Proof Approved: Income',
                                        'Text Body: Income approved for {{ user_first_name }}.')
    @mock_rejected_text = mock_template('Mock Proof Needs Revision: Income',
                                        'Text Body: Income needs revision for {{ user_first_name }}. ' \
                                        'Reason: {{ rejection_reason }} ' \
                                        '{{ default_options_text }}')
    @mock_requested_text = mock_template('Mock Proof Requested: {{ proof_type_formatted }}',
                                         'Text Body: Please submit {{ proof_type_formatted }}. ' \
                                         '{{ default_options_text }}')
    @mock_received_text = mock_template('Mock Proof Received: {{ proof_type_formatted }}',
                                        'Text Body: Received {{ proof_type_formatted }} for {{ user_first_name }}.')
    @mock_max_reached = mock_template('Mock Application Archived - ID 7',
                                      '<p>HTML Body: Application 7 archived for John.</p>')
    @mock_max_reached_text = mock_template('Mock Application Archived - ID 7',
                                           'Text Body: Application {{ application_id }} archived for ' \
                                           '{{ user_first_name }}.')
    @mock_reminder = mock_template('Mock Reminder: {{ stale_reviews_count }} Apps Need Review',
                                   '<p>HTML Body: Reminder for {{ admin_full_name }}. ' \
                                   '{{ stale_reviews_count }} apps need review. {{ stale_reviews_html_table }}</p>')
    @mock_reminder_text = mock_template('Mock Reminder: {{ stale_reviews_count }} Apps Need Review',
                                        'Text Body: Reminder for {{ admin_full_name }}. ' \
                                        '{{ stale_reviews_count }} apps need review. {{ stale_reviews_text_list }}')
    @mock_account_created = mock_template('Mock Account Created for {{ constituent_first_name }}',
                                          '<p>HTML Body: Welcome {{ constituent_first_name }}! ' \
                                          'Contact {{ support_email }}. Website: {{ program_website_url }}</p>')
    @mock_account_created_text = mock_template('Mock Account Created for {{ constituent_first_name }}',
                                               "Text Body: Welcome {{ constituent_first_name }}!\n" \
                                               "Contact {{ support_email }}.\n\n" \
                                               "MAT program website:\n{{ program_website_url }}")
    @mock_income_exceeded = mock_template('Mock Income Threshold Exceeded for {{ constituent_first_name }}',
                                          '<p>HTML Body: {{ constituent_first_name }}, your income ' \
                                          '{{ annual_income_formatted }} exceeds the threshold ' \
                                          '{{ threshold_formatted }} for household size {{ household_size }}.</p> ' \
                                          '{{ additional_notes }}')
    @mock_income_exceeded_text = mock_template('Mock Income Threshold Exceeded for {{ constituent_first_name }}',
                                               'Text Body: {{ constituent_first_name }}, your income ' \
                                               '{{ annual_income_formatted }} exceeds the threshold ' \
                                               '{{ threshold_formatted }} for household size {{ household_size }}. ' \
                                               '{{ additional_notes }}')
    @mock_registration = mock_template('Mock Welcome Jane!',
                                       '<p>HTML Body: Welcome, Jane! Dashboard: http://example.com/dashboard. ' \
                                       'New App: http://example.com/applications/new</p>')
    @mock_registration_text = mock_template('Mock Welcome Jane!',
                                            "Text Body: Welcome, Jane!\n\n" \
                                            "Dashboard link:\nhttp://example.com/dashboard\n\n" \
                                            "New application link:\nhttp://example.com/applications/new\n\n" \
                                            'No authorized vendors found at this time.')
    @mock_training_requested_text = mock_template('Training Requested for Application #{{ application_id }}',
                                                  'Training requested by {{ constituent_full_name }} for application {{ application_id }}.')
    @mock_security_key_recovery_text = mock_template('Security Key Recovery Approved',
                                                     "Recovery approved for {{ user_first_name }}.\n\n" \
                                                     "Sign in:\n{{ sign_in_url }}")
    @mock_application_submitted_text = mock_template('Application Submitted',
                                                     'Application submitted for {{ constituent_first_name }}.')
  end

  def setup_email_template_stubs
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_proof_approved', format: :text, locale: 'en').returns(@mock_approved_text)
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_proof_rejected', format: :text, locale: 'en').returns(@mock_rejected_text)
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_proof_requested', format: :text, locale: 'en').returns(@mock_requested_text)
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_proof_received', format: :text, locale: 'en').returns(@mock_received_text)
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_max_rejections_reached', format: :text, locale: 'en').returns(@mock_max_reached_text)
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_proof_needs_review_reminder', format: :text, locale: 'en').returns(@mock_reminder_text)
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_account_created', format: :text, locale: 'en').returns(@mock_account_created_text)
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_income_threshold_exceeded', format: :text, locale: 'en').returns(@mock_income_exceeded_text)
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_registration_confirmation', format: :text, locale: 'en').returns(@mock_registration_text)
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_training_requested', format: :text, locale: 'en').returns(@mock_training_requested_text)
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_security_key_recovery_approved', format: :text, locale: 'en').returns(@mock_security_key_recovery_text)
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_application_submitted', format: :text, locale: 'en').returns(@mock_application_submitted_text)
  end

  def create_test_data
    @application = create(:application)
    @user = @application.user
    @proof_review = create(:proof_review, :with_income_proof, application: @application, rejection_reason: 'Document unclear')
    @admin = create(:admin)
  end

  def stub_url_helpers
    ApplicationNotificationsMailer.any_instance.stubs(:sign_in_url).returns('http://example.com/users/sign_in')
    ApplicationNotificationsMailer.any_instance.stubs(:login_url).returns('http://example.com/users/sign_in')
    ApplicationNotificationsMailer.any_instance.stubs(:new_user_session_url).returns('http://example.com/users/sign_in')
    ApplicationNotificationsMailer.any_instance.stubs(:constituent_portal_dashboard_url).returns('http://example.com/dashboard')
    ApplicationNotificationsMailer.any_instance.stubs(:new_constituent_portal_application_url).returns('http://example.com/applications/new')
    # The mailer-scoped stub preserves other tests' admin_applications_path(filter: ...) calls and allows Mocha cleanup.
    ApplicationNotificationsMailer.any_instance.stubs(:admin_applications_path).returns('/admin/applications')
    ApplicationNotificationsMailer.any_instance.stubs(:admin_application_url).with(anything, anything).returns('http://example.com/admin/applications/1')
  end

  def stub_shared_partial_helpers
    ApplicationNotificationsMailer.any_instance.stubs(:header_html).returns('<div>Mock Header HTML</div>')
    ApplicationNotificationsMailer.any_instance.stubs(:header_text).returns('Mock Header Text')
    ApplicationNotificationsMailer.any_instance.stubs(:footer_html).returns('<div>Mock Footer HTML</div>')
    ApplicationNotificationsMailer.any_instance.stubs(:footer_text).returns('Mock Footer Text')
    ApplicationNotificationsMailer.any_instance.stubs(:status_box_html).with(any_parameters).returns('<div>Mock Status Box HTML</div>')
    ApplicationNotificationsMailer.any_instance.stubs(:status_box_text).with(any_parameters).returns('Mock Status Box Text')
  end

  def set_expected_subjects
    @expected_subjects = {
      'proof_approved' => 'Mock Proof Approved: income',
      'proof_rejected' => 'Mock Proof Needs Revision: income',
      'max_rejections_reached' => 'Mock Application Archived - ID 7',
      'proof_needs_review_reminder' => 'Mock Reminder: 1 Apps Need Review',
      'account_created' => 'Mock Account Created for John',
      'income_threshold_exceeded' => 'Mock Income Threshold Exceeded for John',
      'registration_confirmation' => 'Mock Welcome Jane!'
    }
  end

  def clear_emails
    ActionMailer::Base.deliveries.clear
  end

  teardown do
    ActionMailer::Base.deliveries.clear
  end

  test 'proof_approved' do
    ActionMailer::Base.default from: 'no_reply@mdmat.org'

    email = nil
    assert_emails 1 do
      email = ApplicationNotificationsMailer.proof_approved(@application, @proof_review)
      email.deliver_now
    end

    assert_equal ['no_reply@mdmat.org'], email.from
    assert_equal [@user.email], email.to

    delivered_email = ActionMailer::Base.deliveries.first
    assert_equal 'Mock Proof Approved: Income', delivered_email.subject

    assert_match(/approved for #{@user.first_name}/, delivered_email.body.to_s)
    assert_match(/Income/, delivered_email.body.to_s)
  end

  test 'training_requested sends an application-owned admin email' do
    admin = create(:admin, email: 'training_request_admin@example.com')
    notification = create(:notification,
                          recipient: admin,
                          actor: @application.user,
                          notifiable: @application,
                          action: 'training_requested')
    @application.update_column(:training_requested_at, Time.current)

    email = ApplicationNotificationsMailer.training_requested(@application, notification)
    email.deliver_now

    assert_equal [admin.email], email.to
    assert_equal "Training Requested for Application ##{@application.id}", email.subject
    assert_match(@application.user.full_name, email.body.to_s)
  end

  test 'training_requested uses English template for Spanish locale admin' do
    admin = create(:admin, email: 'spanish_training_request_admin@example.com', locale: 'es')
    notification = create(:notification,
                          recipient: admin,
                          actor: @application.user,
                          notifiable: @application,
                          action: 'training_requested')
    @application.update_column(:training_requested_at, Time.current)

    email = ApplicationNotificationsMailer.training_requested(@application, notification)
    email.deliver_now

    assert_equal [admin.email], email.to
    assert_equal "Training Requested for Application ##{@application.id}", email.subject
  end

  test 'application_submitted does not cc alternate contact' do
    @application.update_column(:alternate_contact_email, 'alternate.mailer@example.com')

    email = ApplicationNotificationsMailer.application_submitted(@application)
    email.deliver_now

    assert_equal [@application.user.email], email.to
    assert_nil email.cc
  end

  test 'application_submitted queues letter from a real Liquid text template' do
    EmailTemplate.unstub(:find_with_locale)
    @user.update!(communication_preference: 'letter')
    create_real_text_email_template(
      name: 'application_notifications_application_submitted',
      subject: 'Submitted {{ application_id }} on {{ submission_date_formatted }}',
      body: 'Hello {{ user_first_name }}, application {{ application_id }} was submitted on {{ submission_date_formatted }}.',
      required: %w[application_id submission_date_formatted user_first_name]
    )

    delivery = ApplicationNotificationsMailer.application_submitted(@application)

    assert_difference -> { PrintQueueItem.count }, 1 do
      assert_no_emails { delivery.deliver_now }
    end

    print_queue_item = PrintQueueItem.last
    assert_equal @user, print_queue_item.constituent
    assert_equal @application, print_queue_item.application
    assert_predicate print_queue_item.pdf_letter, :attached?
  end

  test 'proof_approved uses guardian locale and email when communications route to guardian' do
    guardian = create(:constituent,
                      email: "guardian.mailer.locale.#{SecureRandom.hex(3)}@example.com",
                      locale: 'es')
    dependent = create(:constituent,
                       email: "dependent.mailer.system.#{SecureRandom.hex(3)}@system.matvulcan.local",
                       dependent_email: guardian.email,
                       locale: 'en')
    create(:guardian_relationship, guardian_user: guardian, dependent_user: dependent, relationship_type: 'Parent')

    application = create(:application, user: dependent, managing_guardian: guardian)
    proof_review = create(:proof_review, :with_income_proof, application: application, rejection_reason: 'Documento borroso')

    spanish_template = mock_template('Asunto de prueba en espanol',
                                     'Texto de prueba para {{ user_first_name }}')
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_proof_approved', format: :text, locale: 'es').returns(spanish_template)

    email = ApplicationNotificationsMailer.proof_approved(application, proof_review)
    email.deliver_now

    assert_equal [guardian.email], email.to
    assert_equal 'Asunto de prueba en espanol', email.subject
  end

  test 'proof_approved uses dependent locale and email when communications route to dependent' do
    guardian = create(:constituent,
                      email: "guardian.mailer.locale.#{SecureRandom.hex(3)}@example.com",
                      locale: 'es')
    dependent_email = "dependent.mailer.locale.#{SecureRandom.hex(3)}@example.com"
    dependent = create(:constituent,
                       email: dependent_email,
                       dependent_email: dependent_email,
                       locale: 'en')
    create(:guardian_relationship, guardian_user: guardian, dependent_user: dependent, relationship_type: 'Parent')
    assert_equal dependent.email, dependent.effective_email

    application = create(:application, user: dependent, managing_guardian: guardian)
    proof_review = create(:proof_review, :with_income_proof, application: application, rejection_reason: 'Document unclear')

    english_template = mock_template('Dependent locale subject',
                                     'Dependent locale body for {{ user_first_name }}')
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_proof_approved', format: :text, locale: 'en').returns(english_template)

    email = ApplicationNotificationsMailer.proof_approved(application, proof_review)
    email.deliver_now

    assert_equal [dependent.email], email.to
    assert_equal 'Dependent locale subject', email.subject
  end

  test 'proof_approved routes to Spanish letter when user prefers letter and has Spanish locale' do
    @user.update!(communication_preference: 'letter', locale: 'es')

    spanish_template = mock_template('Documento Aprobado: Ingreso',
                                     'Texto: Ingreso aprobado para {{ user_first_name }}.')
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_proof_approved', format: :text, locale: 'es').returns(spanish_template)

    pdf_service_mock = mock('pdf_service')
    pdf_service_mock.expects(:queue_for_printing).once
    Letters::TextTemplateToPdfService.expects(:new).with(
      has_entries(template_name: 'application_notifications_proof_approved')
    ).returns(pdf_service_mock)

    delivery = ApplicationNotificationsMailer.proof_approved(@application, @proof_review)
    assert_no_emails { delivery.deliver_now }
  end

  test 'proof_rejected' do
    @application.update_column(:total_rejections, 3)

    ActionMailer::Base.default from: 'no_reply@mdmat.org'

    email = nil
    assert_emails 1 do
      email = ApplicationNotificationsMailer.proof_rejected(@application, @proof_review)
      email.deliver_now
    end

    assert_equal ['no_reply@mdmat.org'], email.from
    assert_equal [@user.email], email.to

    assert_equal @mock_rejected_text.subject, email.subject

    assert_not email.multipart?

    assert_includes email.body.to_s, "needs revision for #{@user.first_name}"
    assert_includes email.body.to_s, "Reason: #{@proof_review.rejection_reason}"
  end

  test 'proof_rejected states the applicant address the way the stored reason does' do
    @user.update!(physical_address_1: '123 Main St', physical_address_2: 'Apt 4', city: 'Baltimore', state: 'MD', zip_code: '21201')
    create(:rejection_reason, code: 'zz_mail_address', proof_type: 'residency', body: 'Send proof for %<address>s.')
    proof_review = create(:proof_review, :rejected, application: @application, proof_type: :residency,
                                                    rejection_reason: 'Stored text that the code replaces at send time',
                                                    rejection_reason_code: 'zz_mail_address')

    email = ApplicationNotificationsMailer.proof_rejected(@application, proof_review)
    email.deliver_now

    assert_includes email.body.to_s, 'Reason: Send proof for 123 Main St Apt 4 Baltimore, MD 21201.'
  end

  test 'proof_requested includes secure upload url for paper application email delivery' do
    @application.update!(submission_method: :paper)
    @user.update!(communication_preference: :email)
    secure_upload_url = 'https://example.test/secure_proof_form?token=abc'

    email = ApplicationNotificationsMailer.proof_requested(
      @application,
      :id,
      secure_upload_url: secure_upload_url
    )
    email.deliver_now

    assert_equal [@user.email], email.to
    assert_includes decoded_text_part(email), secure_upload_url
    assert_includes decoded_text_part(email), 'Secure proof upload link'
  end

  test 'proof_rejected includes secure upload url for paper application email delivery' do
    @application.update!(submission_method: :paper)
    @user.update!(communication_preference: :email)
    secure_upload_url = 'https://example.test/secure_proof_form?token=abc'

    email = ApplicationNotificationsMailer.proof_rejected(
      @application,
      @proof_review,
      secure_upload_url: secure_upload_url
    )
    email.deliver_now

    assert_equal [@user.email], email.to
    assert_includes decoded_text_part(email), secure_upload_url
    assert_includes decoded_text_part(email), 'Secure corrected proof upload link'
  end

  test 'proof_rejected renders none_provided id reason as friendly text without seed row' do
    RejectionReason.where(code: 'none_provided', proof_type: 'id', locale: %w[en es]).delete_all
    proof_review = create(
      :proof_review,
      :rejected,
      application: @application,
      proof_type: :id,
      rejection_reason: 'none_provided',
      rejection_reason_code: nil
    )

    email = ApplicationNotificationsMailer.proof_rejected(@application, proof_review)
    email.deliver_now

    assert_includes email.body.to_s, I18n.t('application_notifications.proof_rejected.none_provided.id', locale: :en)
    assert_not_includes email.body.to_s, 'none_provided'
  end

  test 'proof_rejected fills the applicant address into an edited none_provided reason' do
    RejectionReason.find_by!(code: 'none_provided', proof_type: 'residency', locale: 'en').update!(body: 'No residency proof for %<address>s.')
    proof_review = create(:proof_review, :rejected, application: @application, proof_type: :residency,
                                                    rejection_reason: 'none_provided', rejection_reason_code: 'none_provided')

    email = ApplicationNotificationsMailer.proof_rejected(@application, proof_review)
    email.deliver_now

    address = RejectionReason.interpolations_for(@application).fetch(:address)
    assert_predicate address, :present?
    assert_includes email.body.to_s, "No residency proof for #{address}."
    assert_not_includes email.body.to_s, '%<address>s'
  end

  test 'proof_rejected preserves custom rejection text when it is not a known reason code' do
    custom_reason = 'The uploaded photo is too blurry to read.'
    proof_review = create(
      :proof_review,
      :rejected,
      application: @application,
      proof_type: :id,
      rejection_reason: custom_reason,
      rejection_reason_code: nil
    )

    email = ApplicationNotificationsMailer.proof_rejected(@application, proof_review)
    email.deliver_now

    assert_includes email.body.to_s, custom_reason
  end

  test 'proof_rejected sends to guardian email when dependent communications route to guardian' do
    guardian = create(:constituent,
                      email: "guardian.rejected.locale.#{SecureRandom.hex(3)}@example.com",
                      locale: 'es')
    dependent = create(:constituent,
                       email: "dependent.rejected.system.#{SecureRandom.hex(3)}@system.matvulcan.local",
                       dependent_email: guardian.email,
                       locale: 'en')
    create(:guardian_relationship, guardian_user: guardian, dependent_user: dependent, relationship_type: 'Parent')

    application = create(:application, user: dependent, managing_guardian: guardian, total_rejections: 2)
    proof_review = create(:proof_review, :with_income_proof, application: application, rejection_reason: 'Document unclear')

    spanish_template = mock_template('Rechazo en espanol',
                                     'Texto de rechazo para {{ user_first_name }}. ' \
                                     'Reason: {{ rejection_reason }} ' \
                                     '{{ remaining_attempts_message_text }} ' \
                                     '{{ default_options_text }}')
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_proof_rejected', format: :text, locale: 'es').returns(spanish_template)

    email = ApplicationNotificationsMailer.proof_rejected(application, proof_review)
    email.deliver_now

    assert_equal [guardian.email], email.to
    assert_equal 'Rechazo en espanol', email.subject
    assert_includes email.body.to_s, I18n.t(
      'application_notifications.proof_rejected.remaining_attempts_message',
      count: ProofReview::MAX_REJECTIONS - application.total_rejections + 1,
      locale: 'es'
    )
    assert_not_includes email.body.to_s, I18n.l(3.years.from_now.to_date, format: :long, locale: 'es')
    assert_includes email.body.to_s, 'CÓMO ENVIAR UN DOCUMENTO CORREGIDO'
  end

  test 'proof_rejected generates letter when preference is letter' do
    @user.update!(communication_preference: 'letter')
    @application.update_column(:total_rejections, 3)

    pdf_service_mock = mock('pdf_service')
    pdf_service_mock.expects(:queue_for_printing).once
    Letters::TextTemplateToPdfService.stubs(:new).returns(pdf_service_mock)

    delivery = ApplicationNotificationsMailer.proof_rejected(@application, @proof_review)
    assert_no_emails do
      delivery.deliver_now
    end
  end

  test 'max_rejections_reached' do
    ActionMailer::Base.default from: 'no_reply@mdmat.org'

    email = nil
    assert_emails 1 do
      email = ApplicationNotificationsMailer.max_rejections_reached(@application)
      email.deliver_now
    end

    assert_equal ['no_reply@mdmat.org'], email.from
    assert_equal [@user.email], email.to

    expected_subject = 'Mock Application Archived - ID 7'
    assert_equal expected_subject, email.subject

    assert_not email.multipart?

    assert_includes email.body.to_s, "archived for #{@user.first_name}"
    assert_not_includes email.body.to_s, 'Reapply after'
  end

  test 'max_rejections_reached generates letter when preference is letter' do
    @user.update!(communication_preference: 'letter')

    pdf_service_mock = mock('pdf_service')
    pdf_service_mock.expects(:queue_for_printing).once
    Letters::TextTemplateToPdfService.stubs(:new).returns(pdf_service_mock)

    delivery = ApplicationNotificationsMailer.max_rejections_reached(@application)
    assert_no_emails do
      delivery.deliver_now
    end
  end

  test 'proof_needs_review_reminder' do
    applications = [@application]

    # Only reviews older than three days enter the reminder.
    @application.update!(income_proof_status: :not_reviewed)
    @application.update_column(:needs_review_since, 4.days.ago)

    ActionMailer::Base.default from: 'no_reply@mdmat.org'

    emails = capture_emails do
      ApplicationNotificationsMailer.proof_needs_review_reminder(@admin, applications).deliver_now
    end

    assert_equal 1, emails.size
    email = emails.first

    assert_equal ['no_reply@mdmat.org'], email.from
    assert_equal [@admin.email], email.to
    expected_subject = "Mock Reminder: #{applications.count} Apps Need Review"
    assert_equal expected_subject, email.subject

    assert_not email.multipart?

    assert_includes email.body.to_s, "Reminder for #{@admin.full_name}"
    assert_includes email.body.to_s, "#{applications.count} apps need review"
    assert_includes email.body.to_s, "ID: #{@application.id}"
  end

  test 'proof_needs_review_reminder uses English template for Spanish locale admin' do
    @admin.update!(locale: 'es')
    @application.update!(income_proof_status: :not_reviewed)
    @application.update_column(:needs_review_since, 4.days.ago)

    email = ApplicationNotificationsMailer.proof_needs_review_reminder(@admin, [@application])
    email.deliver_now

    assert_equal [@admin.email], email.to
    assert_equal 'Mock Reminder: 1 Apps Need Review', email.subject
  end

  test 'account_created' do
    constituent = Users::Constituent.create!(
      first_name: 'John',
      last_name: 'Doe',
      date_of_birth: Date.new(1980, 1, 15),
      email: "unique-#{SecureRandom.hex(4)}@example.com",
      phone: "555-555-#{SecureRandom.rand(1000..9999)}",
      password: 'password1234',
      password_confirmation: 'password1234',
      hearing_disability: true
    )
    temp_password = 'temporary123'

    ActionMailer::Base.default from: 'no_reply@mdmat.org'

    email = nil
    assert_emails 1 do
      email = ApplicationNotificationsMailer.account_created(constituent)
      email.deliver_now
    end

    assert_equal ['no_reply@mdmat.org'], email.from
    assert_equal [constituent.email], email.to

    expected_subject = "Mock Account Created for #{constituent.first_name}"
    assert_equal expected_subject, email.subject

    assert_includes decoded_text_part(email), "Welcome #{constituent.first_name}"
    assert_includes decoded_text_part(email), 'mat.program1@maryland.gov'
    assert_includes decoded_text_part(email), ProgramContact.website_url
    assert_not_includes decoded_text_part(email), temp_password
    assert_not_includes decoded_text_part(email), 'http://example.com/users/sign_in'
  end

  test 'security_key_recovery_approved includes account access link' do
    ApplicationNotificationsMailer.any_instance.unstub(:sign_in_url)
    original_default_url_options = Rails.application.config.action_mailer.default_url_options&.dup
    Rails.application.config.action_mailer.default_url_options = { host: 'test.example.com' }
    user = create(:constituent, first_name: 'Jane')
    recovery_request = create(:recovery_request, user: user, status: 'approved')
    notification = Notification.new(recipient: user, notifiable: recovery_request, action: 'security_key_recovery_approved')

    email = ApplicationNotificationsMailer.security_key_recovery_approved(recovery_request, notification)

    assert_emails 1 do
      email.deliver_now
    end
    assert_equal [user.email], email.to
    assert_includes decoded_text_part(email), 'Recovery approved for Jane'
    assert_includes decoded_text_part(email), 'http://test.example.com/sign_in'
  ensure
    Rails.application.config.action_mailer.default_url_options = original_default_url_options
  end

  test 'security_key_recovery_approved fails fast for unsafe production canonical host' do
    ApplicationNotificationsMailer.any_instance.unstub(:sign_in_url)
    original_default_url_options = Rails.application.config.action_mailer.default_url_options&.dup
    Rails.application.config.action_mailer.default_url_options = { host: 'example.com', protocol: 'https' }
    Rails.env.stubs(:production?).returns(true)
    user = create(:constituent, first_name: 'Jane')
    recovery_request = create(:recovery_request, user: user, status: 'approved')
    notification = Notification.new(recipient: user, notifiable: recovery_request, action: 'security_key_recovery_approved')

    error = assert_raises(ArgumentError) do
      ApplicationNotificationsMailer.security_key_recovery_approved(recovery_request, notification).deliver_now
    end

    assert_equal 'Canonical public URL host is not configured', error.message
  ensure
    Rails.application.config.action_mailer.default_url_options = original_default_url_options
  end

  test 'security_key_recovery_approved uses recipient locale for Spanish locale staff recipient when available' do
    spanish_template = mock_template('Recuperacion de llave de seguridad aprobada',
                                     "Recuperacion aprobada para {{ user_first_name }}.\n\n" \
                                     "Iniciar sesion:\n{{ sign_in_url }}")
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_security_key_recovery_approved', format: :text, locale: 'es').returns(spanish_template)
    user = create(:admin, first_name: 'Staff', locale: 'es')
    recovery_request = create(:recovery_request, user: user, status: 'approved')
    notification = Notification.new(recipient: user, notifiable: recovery_request, action: 'security_key_recovery_approved')

    email = ApplicationNotificationsMailer.security_key_recovery_approved(recovery_request, notification)
    email.deliver_now

    assert_equal [user.email], email.to
    assert_equal 'Recuperacion de llave de seguridad aprobada', email.subject
    assert_includes decoded_text_part(email), 'Recuperacion aprobada para Staff'
  end

  test 'account_created generates letter when preference is letter' do
    constituent = Users::Constituent.create!(
      first_name: 'John',
      last_name: 'Doe',
      date_of_birth: Date.new(1980, 1, 15),
      email: "unique-#{SecureRandom.hex(4)}@example.com",
      phone: "555-555-#{SecureRandom.rand(1000..9999)}",
      password: 'password1234',
      password_confirmation: 'password1234',
      hearing_disability: true,
      communication_preference: 'letter',
      physical_address_1: '123 Main St',
      city: 'Baltimore',
      state: 'MD',
      zip_code: '21201'
    )
    pdf_service_mock = mock('pdf_service')
    pdf_service_mock.expects(:queue_for_printing).once
    Letters::TextTemplateToPdfService.stubs(:new).returns(pdf_service_mock)

    delivery = ApplicationNotificationsMailer.account_created(constituent)
    assert_no_emails do
      delivery.deliver_now
    end
  end

  def setup_income_threshold_test_data
    @constituent_params = {
      first_name: 'John',
      last_name: 'Doe',
      email: "unique-#{SecureRandom.hex(4)}@example.com",
      phone: "555-555-#{SecureRandom.rand(1000..9999)}",
      communication_preference: 'letter'
    }

    @notification_params = {
      household_size: 2,
      annual_income: 100_000,
      communication_preference: 'email', # Overrides the constituent's delivery preference.
      additional_notes: 'Income exceeds threshold'
    }

    Policy.find_or_create_by(key: 'fpl_2_person').update(value: 20_000)
    Policy.find_or_create_by(key: 'fpl_modifier_percentage').update(value: 400)
  end

  test 'income_threshold_exceeded generates letter when preference is letter' do
    setup_income_threshold_test_data

    pdf_service_mock = mock('pdf_service')
    pdf_service_mock.expects(:queue_for_printing).once
    Letters::TextTemplateToPdfService.stubs(:new).returns(pdf_service_mock)

    delivery = ApplicationNotificationsMailer.income_threshold_exceeded(
      @constituent_params,
      @notification_params.merge(communication_preference: 'letter')
    )
    assert_no_emails do
      delivery.deliver_now
    end
  end

  test 'income_threshold_exceeded' do
    setup_income_threshold_test_data
    @constituent_params[:communication_preference] = 'email'

    mock_income_exceeded_text = mock_template("Mock Income Threshold Exceeded for #{@constituent_params[:first_name]}",
                                              "Text Body: #{@constituent_params[:first_name]}, your income exceeds the " \
                                              "threshold for household size #{@notification_params[:household_size]}. " \
                                              "#{@notification_params[:additional_notes]}")

    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_income_threshold_exceeded', format: :text, locale: 'en').returns(mock_income_exceeded_text)

    ActionMailer::Base.default from: 'no_reply@mdmat.org'

    email = nil
    assert_emails 1 do
      email = ApplicationNotificationsMailer.income_threshold_exceeded(@constituent_params, @notification_params)
      email.deliver_now
    end

    assert_equal ['no_reply@mdmat.org'], email.from
    assert_equal [@constituent_params[:email]], email.to

    expected_subject = "Mock Income Threshold Exceeded for #{@constituent_params[:first_name]}"
    assert_equal expected_subject, email.subject

    assert_not email.multipart?

    assert_includes email.body.to_s, "#{@constituent_params[:first_name]}, your income"
    assert_includes email.body.to_s, "household size #{@notification_params[:household_size]}"
    assert_includes email.body.to_s, @notification_params[:additional_notes]
  end

  test 'registration_confirmation' do
    user = Users::Constituent.create!(
      first_name: 'Jane',
      last_name: 'Smith',
      date_of_birth: Date.new(1980, 1, 15),
      email: "unique-#{SecureRandom.hex(4)}@example.com",
      phone: "555-555-#{SecureRandom.rand(1000..9999)}",
      password: 'password1234',
      password_confirmation: 'password1234',
      hearing_disability: true
    )

    mock_template(
      'Mock Welcome Jane!',
      "Text Body: Welcome, Jane!\n\n" \
      "Dashboard link:\nhttp://example.com/dashboard\n\n" \
      "New application link:\nhttp://example.com/applications/new\n\n" \
      'No authorized vendors found at this time.'
    )

    email = ApplicationNotificationsMailer.registration_confirmation(user)

    assert_emails 1 do
      email.deliver_now
    end

    assert_equal ['no_reply@mdmat.org'], email.from, 'Email should be from no_reply@mdmat.org'
    assert_equal [user.email], email.to, 'Email should be sent to the registered user'
    assert_equal 'Mock Welcome Jane!', email.subject, 'Email subject should match mock'

    text_content = decoded_text_part(email)
    assert_match 'Welcome, Jane!', text_content
    assert_match "Dashboard link:\nhttp://example.com/dashboard", text_content
    assert_match "New application link:\nhttp://example.com/applications/new", text_content
    assert_match 'No authorized vendors found at this time.', text_content
  end

  test 'registration_confirmation lists approved vendors and omits unapproved ones' do
    user = create(:constituent)
    create(:vendor, :approved, business_name: 'Zeta Devices')
    create(:vendor, :approved, business_name: 'Alpha Mobility')
    create(:vendor, business_name: 'Pending Shop')
    template = mock_template('Welcome', "Authorized vendors:\n{{ active_vendors_text_list }}")
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_registration_confirmation', format: :text, locale: 'en').returns(template)

    email = ApplicationNotificationsMailer.registration_confirmation(user)
    email.deliver_now

    text = decoded_text_part(email)
    assert_includes text, '- Alpha Mobility'
    assert_includes text, '- Zeta Devices'
    assert_not_includes text, 'Pending Shop'
  end

  test 'registration_confirmation generates letter when preference is letter' do
    user = Users::Constituent.create!(
      first_name: 'Jane',
      last_name: 'Smith',
      date_of_birth: Date.new(1980, 1, 15),
      email: "unique-#{SecureRandom.hex(4)}@example.com",
      phone: "555-555-#{SecureRandom.rand(1000..9999)}",
      password: 'password1234',
      password_confirmation: 'password1234',
      hearing_disability: true,
      communication_preference: 'letter',
      physical_address_1: '123 Main St',
      city: 'Baltimore',
      state: 'MD',
      zip_code: '21201'
    )

    pdf_service_mock = mock('pdf_service')
    pdf_service_mock.expects(:queue_for_printing).once
    Letters::TextTemplateToPdfService.stubs(:new).returns(pdf_service_mock)

    delivery = ApplicationNotificationsMailer.registration_confirmation(user)
    assert_no_emails do
      delivery.deliver_now
    end
  end

  test 'max rejection rendering failure reaches its delivery owner without leaking diagnostics' do
    error = StandardError.new('private render https://example.test/request?token=secret-token')
    EmailTemplate.stubs(:find_with_locale).raises(error)
    messages = []

    Rails.logger.stub(:error, ->(message) { messages << message }) do
      assert_no_emails do
        assert_raises(StandardError) { ApplicationNotificationsMailer.max_rejections_reached(@application).deliver_now }
      end
    end
    assert_includes messages.join, 'StandardError'
    assert_not_includes messages.join, 'private render'
    assert_not_includes messages.join, 'secret-token'
  end

  test 'review reminder rendering failure is logged safely without sending or raising' do
    @application.update!(income_proof_status: :not_reviewed)
    @application.update_column(:needs_review_since, 4.days.ago)
    assert_handled_action_failure(:proof_needs_review_reminder, @admin, [@application])
  end

  test 'other public mailer actions still raise rendering failures without logging sensitive text' do
    error = StandardError.new('private render https://example.test/request?token=secret-token')
    EmailTemplate.stubs(:find_with_locale).raises(error)
    messages = []

    Rails.logger.stub(:error, ->(message) { messages << message }) do
      assert_no_emails do
        assert_raises(StandardError) { ApplicationNotificationsMailer.application_submitted(@application).deliver_now }
      end
    end
    assert_includes messages.join, 'StandardError'
    assert_not_includes messages.join, 'private render'
    assert_not_includes messages.join, 'secret-token'
  end

  test 'review reminder sends nothing when no reviews are stale' do
    @application.stubs(:needs_review_since).returns(1.day.ago)
    EmailTemplate.expects(:find_with_locale).never

    assert_no_emails do
      ApplicationNotificationsMailer.proof_needs_review_reminder(@admin, [@application]).deliver_now
      ApplicationNotificationsMailer.proof_needs_review_reminder(@admin, []).deliver_now
    end
  end

  test 'proof_requested email uses the delivery owner locale and snapshot address' do
    @user.update!(communication_preference: 'letter')
    owner = create(:constituent, locale: 'es')
    proof_template = mock_template('Solicitud de documento', 'Texto de solicitud')
    EmailTemplate.expects(:find_with_locale).with(name: 'application_notifications_proof_requested', format: :text, locale: 'es').returns(proof_template)
    snapshot_email = "snapshot.#{SecureRandom.hex(3)}@example.com"
    form = create(:secure_request_form,
                  application: @application,
                  recipient: @user,
                  delivery_owner: owner,
                  delivery_source: 'managing_guardian',
                  kind: :id_proof_resubmission,
                  recipient_channel: :email,
                  recipient_email: snapshot_email)

    email = nil
    assert_emails 1 do
      email = ApplicationNotificationsMailer.proof_requested(
        @application,
        :id,
        secure_upload_url: 'https://example.test/secure_proof_form?token=abc',
        recipient: @user,
        secure_request_form: form,
        letter_recipient: @user
      )
      email.deliver_now
    end

    assert_equal [snapshot_email], email.to
  end

  test 'proof_rejected with an email secure request form sends to the snapshot address despite letter preference' do
    @user.update!(communication_preference: 'letter')
    snapshot_email = "snapshot.#{SecureRandom.hex(3)}@example.com"
    form = create(:secure_request_form,
                  application: @application,
                  recipient: @user,
                  kind: :income_proof_resubmission,
                  recipient_channel: :email,
                  recipient_email: snapshot_email)

    email = nil
    assert_emails 1 do
      email = ApplicationNotificationsMailer.proof_rejected(
        @application,
        @proof_review,
        secure_upload_url: 'https://example.test/secure_proof_form?token=abc',
        recipient: @user,
        secure_request_form: form,
        letter_recipient: @user
      )
      email.deliver_now
    end

    assert_equal [snapshot_email], email.to
  end

  test 'proof_requested with a letter secure request form prints to the resolver-selected address owner' do
    guardian = create(:constituent)
    dependent = create(:constituent, communication_preference: 'email')
    form = create(:secure_request_form,
                  application: @application,
                  recipient: dependent,
                  delivery_owner: guardian,
                  delivery_source: 'managing_guardian',
                  kind: :id_proof_resubmission,
                  recipient_channel: :letter,
                  recipient_email: nil,
                  recipient_phone: nil)

    pdf_service_mock = mock('pdf_service')
    pdf_service_mock.expects(:queue_for_printing).once
    Letters::TextTemplateToPdfService.expects(:new).with(
      has_entries(recipient: guardian)
    ).returns(pdf_service_mock)

    delivery = ApplicationNotificationsMailer.proof_requested(
      @application,
      :id,
      secure_upload_url: 'https://example.test/secure_proof_form?token=abc',
      recipient: dependent,
      secure_request_form: form,
      letter_recipient: guardian
    )
    assert_no_emails { delivery.deliver_now }
  end

  test 'proof_rejected with a letter secure request form prints to the resolver-selected address owner' do
    guardian = create(:constituent)
    dependent = create(:constituent, communication_preference: 'email')
    form = create(:secure_request_form,
                  application: @application,
                  recipient: dependent,
                  delivery_owner: guardian,
                  delivery_source: 'managing_guardian',
                  kind: :income_proof_resubmission,
                  recipient_channel: :letter,
                  recipient_email: nil,
                  recipient_phone: nil)

    pdf_service_mock = mock('pdf_service')
    pdf_service_mock.expects(:queue_for_printing).once
    Letters::TextTemplateToPdfService.expects(:new).with(
      has_entries(recipient: guardian)
    ).returns(pdf_service_mock)

    delivery = ApplicationNotificationsMailer.proof_rejected(
      @application,
      @proof_review,
      recipient: dependent,
      secure_request_form: form,
      letter_recipient: guardian
    )
    assert_no_emails { delivery.deliver_now }
  end

  test 'provider_info_requested letter prints to the resolver-selected address owner' do
    provider_info_template = mock_template('Mock Provider Info Requested',
                                           'Text Body: provider info requested for {{ user_first_name }}.')
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_provider_info_requested', format: :text, locale: 'en').returns(provider_info_template)
    guardian = create(:constituent)
    dependent = create(:constituent, communication_preference: 'email')
    form = create(:secure_request_form,
                  application: @application,
                  recipient: dependent,
                  delivery_owner: guardian,
                  delivery_source: 'managing_guardian',
                  kind: :provider_info_request,
                  recipient_channel: :letter,
                  recipient_email: nil,
                  recipient_phone: nil)

    pdf_service_mock = mock('pdf_service')
    pdf_service_mock.expects(:queue_for_printing).once
    Letters::TextTemplateToPdfService.expects(:new).with(
      has_entries(recipient: guardian)
    ).returns(pdf_service_mock)

    delivery = ApplicationNotificationsMailer.provider_info_requested(
      @application,
      form,
      secure_url: 'https://example.test/secure_provider_info_form?token=abc',
      letter_recipient: guardian
    )
    assert_no_emails { delivery.deliver_now }
  end

  test 'provider_info_requested email uses the delivery owner locale and encrypted snapshot address' do
    provider_info_template = mock_template('Mock Provider Info Requested',
                                           'Text Body: provider info requested for {{ user_first_name }}.')
    owner = create(:constituent, locale: 'es')
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_provider_info_requested', format: :text, locale: 'es').returns(provider_info_template)
    snapshot_email = "snapshot.#{SecureRandom.hex(3)}@example.com"
    form = create(:secure_request_form,
                  application: @application,
                  recipient: @user,
                  delivery_owner: owner,
                  delivery_source: 'managing_guardian',
                  kind: :provider_info_request,
                  recipient_channel: :email,
                  recipient_email: snapshot_email)

    email = nil
    assert_emails 1 do
      email = ApplicationNotificationsMailer.provider_info_requested(
        @application,
        form,
        secure_url: 'https://example.test/secure_provider_info_form?token=abc'
      )
      email.deliver_now
    end

    assert_equal [snapshot_email], email.to
  end

  test 'provider_info_requested letter builds variables in the address owner locale not the recipient locale' do
    provider_info_template = mock_template('Mock Provider Info Requested',
                                           'Text Body: {{ provider_info_instructions }}')
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_provider_info_requested', format: :text, locale: 'en').returns(provider_info_template)
    guardian = create(:constituent, locale: 'en')
    dependent = create(:constituent, locale: 'es', communication_preference: 'letter')
    form = create(:secure_request_form,
                  application: @application,
                  recipient: dependent,
                  delivery_owner: guardian,
                  delivery_source: 'managing_guardian',
                  kind: :provider_info_request,
                  recipient_channel: :letter,
                  recipient_email: nil,
                  recipient_phone: nil)

    pdf_service_mock = mock('pdf_service')
    pdf_service_mock.expects(:queue_for_printing).once
    Letters::TextTemplateToPdfService.expects(:new).with do |*args|
      opts = args.last
      opts[:recipient] == guardian &&
        opts[:variables][:provider_info_instructions].include?('Please contact our team by phone')
    end.returns(pdf_service_mock)

    delivery = ApplicationNotificationsMailer.provider_info_requested(
      @application,
      form,
      letter_recipient: guardian
    )
    assert_no_emails { delivery.deliver_now }
  end

  test 'provider_info_requested letter uses the spanish address owner locale for a spanish guardian' do
    provider_info_template_es = mock_template('Mock Solicitud de Información',
                                              'Texto: {{ provider_info_instructions }}')
    EmailTemplate.stubs(:find_with_locale).with(name: 'application_notifications_provider_info_requested', format: :text, locale: 'es').returns(provider_info_template_es)
    guardian = create(:constituent, locale: 'es')
    dependent = create(:constituent, locale: 'en', communication_preference: 'letter')
    form = create(:secure_request_form,
                  application: @application,
                  recipient: dependent,
                  delivery_owner: guardian,
                  delivery_source: 'managing_guardian',
                  kind: :provider_info_request,
                  recipient_channel: :letter,
                  recipient_email: nil,
                  recipient_phone: nil)

    pdf_service_mock = mock('pdf_service')
    pdf_service_mock.expects(:queue_for_printing).once
    Letters::TextTemplateToPdfService.expects(:new).with do |*args|
      opts = args.last
      opts[:recipient] == guardian &&
        opts[:variables][:provider_info_instructions].include?('Comuníquese con nuestro equipo')
    end.returns(pdf_service_mock)

    delivery = ApplicationNotificationsMailer.provider_info_requested(
      @application,
      form,
      letter_recipient: guardian
    )
    assert_no_emails { delivery.deliver_now }
  end

  test 'proof_requested letter builds variables in the address owner locale' do
    guardian = create(:constituent, locale: 'en')
    dependent = create(:constituent, locale: 'es', communication_preference: 'letter')
    form = create(:secure_request_form,
                  application: @application,
                  recipient: dependent,
                  delivery_owner: guardian,
                  delivery_source: 'managing_guardian',
                  kind: :id_proof_resubmission,
                  recipient_channel: :letter,
                  recipient_email: nil,
                  recipient_phone: nil)

    pdf_service_mock = mock('pdf_service')
    pdf_service_mock.expects(:queue_for_printing).once
    Letters::TextTemplateToPdfService.expects(:new).with do |*args|
      opts = args.last
      opts[:recipient] == guardian &&
        opts[:variables][:default_options_text].include?('HOW TO SUBMIT THIS DOCUMENT')
    end.returns(pdf_service_mock)

    delivery = ApplicationNotificationsMailer.proof_requested(
      @application,
      :id,
      recipient: dependent,
      secure_request_form: form,
      letter_recipient: guardian
    )
    assert_no_emails { delivery.deliver_now }
  end

  test 'provider_info_requested letter PDF output is entirely in the spanish address owner locale' do
    # Template markers and translated instructions independently verify the locale through the real PDF service.
    EmailTemplate.unstub(:find_with_locale)
    EmailTemplate.where(name: 'application_notifications_provider_info_requested', format: :text).destroy_all
    %w[en es].each do |locale|
      create(:email_template,
             name: 'application_notifications_provider_info_requested',
             format: :text,
             locale: locale,
             subject: "LETTER SUBJECT #{locale.upcase} MARKER",
             body: "LETTER BODY #{locale.upcase} MARKER\n\n{{ provider_info_instructions }}",
             variables: { 'required' => %w[provider_info_instructions], 'optional' => [] })
    end
    guardian = create(:constituent, locale: 'es')
    dependent = @application.user
    create(:guardian_relationship, guardian_user: guardian, dependent_user: dependent)
    @application.update!(managing_guardian: guardian)
    form = create(:secure_request_form,
                  application: @application,
                  recipient: dependent,
                  delivery_owner: guardian,
                  delivery_source: 'managing_guardian',
                  kind: :provider_info_request,
                  recipient_channel: :letter,
                  recipient_email: nil,
                  recipient_phone: nil)

    delivery = ApplicationNotificationsMailer.provider_info_requested(
      @application,
      form,
      letter_recipient: guardian
    )
    assert_no_emails { delivery.deliver_now }

    item = PrintQueueItem.order(:created_at).last
    assert_equal guardian.id, item.constituent_id
    assert_equal 'provider_info_requested', item.letter_type

    pdf_text = extracted_pdf_text(item.pdf_letter.download)
    assert_includes pdf_text, 'LETTER BODY ES MARKER'
    assert_includes pdf_text, 'con nuestro equipo por'
    assert_not_includes pdf_text, 'LETTER BODY EN MARKER'
    assert_not_includes pdf_text, 'Please contact our team'
  end

  test 'spanish provider info letter renders a reviewable PDF artifact' do
    # Text assertions cannot verify layout or glyphs. This PDF supports visual review.
    EmailTemplate.unstub(:find_with_locale)
    EmailTemplate.where(name: 'application_notifications_provider_info_requested', format: :text).destroy_all
    %w[en es].each do |locale|
      create(:email_template,
             name: 'application_notifications_provider_info_requested',
             format: :text,
             locale: locale,
             subject: "LETTER SUBJECT #{locale.upcase} MARKER",
             body: "LETTER BODY #{locale.upcase} MARKER\n\n{{ provider_info_instructions }}",
             variables: { 'required' => %w[provider_info_instructions], 'optional' => [] })
    end
    guardian = create(:constituent, locale: 'es', physical_address_1: '9 Guardian Way')
    dependent = @application.user
    create(:guardian_relationship, guardian_user: guardian, dependent_user: dependent)
    @application.update!(managing_guardian: guardian)
    form = create(:secure_request_form,
                  application: @application,
                  recipient: dependent,
                  delivery_owner: guardian,
                  delivery_source: 'managing_guardian',
                  kind: :provider_info_request,
                  recipient_channel: :letter,
                  recipient_email: nil,
                  recipient_phone: nil)

    delivery = ApplicationNotificationsMailer.provider_info_requested(
      @application,
      form,
      letter_recipient: guardian
    )
    assert_no_emails { delivery.deliver_now }

    item = PrintQueueItem.order(:created_at).last
    pdf_path = Rails.root.join('tmp/capybara/1_secure-request-letter-spanish.pdf')
    pdf_path.dirname.mkpath
    File.binwrite(pdf_path, item.pdf_letter.download)
    pdf_path.sub_ext('.json').write(
      JSON.pretty_generate(
        generated_at: Time.current.iso8601,
        test_class: self.class.name,
        test_name: name,
        label: 'secure-request-letter-spanish',
        artifact_usable_for_llm_qa: true,
        unusable_reasons: [],
        pdf_path: pdf_path.to_s
      )
    )

    assert_path_exists pdf_path
    assert_operator pdf_path.size, :>, 1_000
  end

  def assert_handled_action_failure(action, *)
    error = StandardError.new('private render https://example.test/request?token=secret-token')
    EmailTemplate.stubs(:find_with_locale).raises(error)
    messages = []

    Rails.logger.stub(:error, ->(message) { messages << message }) do
      assert_no_emails { ApplicationNotificationsMailer.public_send(action, *).deliver_now }
    end
    assert_includes messages.join, 'StandardError'
    assert_not_includes messages.join, 'private render'
    assert_not_includes messages.join, 'secret-token'
  end
end
