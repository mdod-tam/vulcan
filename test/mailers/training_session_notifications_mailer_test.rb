# frozen_string_literal: true

require 'test_helper'

class TrainingSessionNotificationsMailerTest < ActionMailer::TestCase
  def mock_template(subject_format, body_format)
    template_instance = mock("email_template_instance_#{subject_format.gsub(/\s+/, '_')}")

    # The mock preserves the subject/body pair returned by EmailTemplate#render.
    template_instance.stubs(:enabled?).returns(true)
    template_instance.stubs(:locale).returns('en')
    template_instance.stubs(:render_email).with(any_parameters).returns do |**vars|
      rendered_subject = subject_format
      rendered_body = if vars[:trainer_full_name] && vars[:constituent_full_name]
                        body_format.gsub('{{ trainer_full_name }}', vars[:trainer_full_name])
                                   .gsub('{{ constituent_full_name }}', vars[:constituent_full_name])
                      elsif vars[:constituent_name] && vars[:trainer_name] && vars[:scheduled_date]
                        body_format.gsub('{{ constituent_name }}', vars[:constituent_name])
                                   .gsub('{{ trainer_name }}', vars[:trainer_name])
                                   .gsub('{{ scheduled_date }}', vars[:scheduled_date])
                      else
                        body_format
                      end

      [rendered_subject, rendered_body]
    end

    template_instance.stubs(:subject).returns(subject_format)
    template_instance.stubs(:render_subject).returns(subject_format)
    template_instance.stubs(:body).returns(body_format)

    template_instance
  end

  setup do
    @constituent = create(:constituent,
                          first_name: 'John',
                          last_name: 'Doe',
                          email: "john.doe.#{SecureRandom.hex(6)}@example.com")
    @trainer = create(:trainer,
                      first_name: 'Jane',
                      last_name: 'Smith',
                      email: "jane.smith.#{SecureRandom.hex(6)}@example.com")
    @application = create(:application, :in_progress, user: @constituent, assigned_trainer: @trainer)

    @assigned_session = create(:training_session, application: @application, trainer: @trainer)
    @scheduled_for = 1.week.from_now
    @training_session = Struct.new(
      :application, :trainer, :constituent, :scheduled_for, :completed_at, :status, :id, :location
    ).new(
      @application, @trainer, @constituent, @scheduled_for, @completed_at, :scheduled, 1
    )

    @trainer_assigned_template = mock_template(
      'Mock New Training Assignment - App {{ application_id }}',
      'Mock Body for {{ trainer_full_name }} about {{ constituent_full_name }}'
    )

    @training_scheduled_template = mock_template(
      'Mock Training Scheduled - App {{ application_id }}',
      'Mock Body for {{ constituent_name }} with {{ trainer_name }} on {{ scheduled_date }}'
    )

    TrainingSessionNotificationsMailer.any_instance.stubs(:find_text_template)
                                      .with('training_session_notifications_trainer_assigned', locale: 'en')
                                      .returns(@trainer_assigned_template)
    TrainingSessionNotificationsMailer.any_instance.stubs(:find_text_template)
                                      .with('training_session_notifications_training_scheduled', locale: 'en')
                                      .returns(@training_scheduled_template)
  end

  test 'trainer_assigned' do
    expected_text = "Mock Body for #{@trainer.full_name} about #{@constituent.full_name}"
    trainer_assigned_template = mock('trainer_assigned_specific')
    trainer_assigned_template.stubs(:subject).returns('Trainer assigned')
    trainer_assigned_template.stubs(:render_subject).returns('Trainer assigned')
    trainer_assigned_template.stubs(:render_email).returns(['Trainer assigned', expected_text])
    trainer_assigned_template.stubs(:enabled?).returns(true)
    trainer_assigned_template.stubs(:locale).returns('en')

    TrainingSessionNotificationsMailer.any_instance.unstub(:find_text_template)
    TrainingSessionNotificationsMailer.any_instance.stubs(:find_text_template)
                                      .with('training_session_notifications_trainer_assigned', locale: 'en')
                                      .returns(trainer_assigned_template)

    emails = capture_emails do
      TrainingSessionNotificationsMailer.with(assignment_notice_params(@assigned_session, @trainer)).trainer_assigned.deliver_now
    end

    assert_equal 1, emails.size
    email = emails.first

    assert_equal ['no_reply@mdmat.org'], email.from
    assert_equal [@trainer.email], email.to
    assert_equal 'Trainer assigned', email.subject

    assert_equal 0, email.parts.size, 'Email should have no parts (non-multipart).'
    assert_equal 'text/plain; charset=UTF-8', email.content_type

    assert_includes email.body.to_s, expected_text
  end

  test 'trainer assignment uses the supported Spanish template for a Spanish trainer' do
    @trainer.update!(locale: 'es')
    @constituent.update!(hearing_disability: true, vision_disability: true, speech_disability: true,
                         mobility_disability: true, cognition_disability: true)
    TrainingSessionNotificationsMailer.any_instance.unstub(:find_text_template)
    load_seeded_email_templates('training_session_notifications_trainer_assigned')

    email = TrainingSessionNotificationsMailer.with(assignment_notice_params(@assigned_session, @trainer)).trainer_assigned.deliver_now

    assert_equal [@trainer.email], email.to
    assert_equal 'Nueva asignación de capacitación', email.subject
    assert_includes decoded_text_part(email), @trainer.full_name
    assert_includes decoded_text_part(email), 'Preferencias de comunicación'
    url = Rails.application.routes.url_helpers.trainers_training_session_url(@assigned_session, host: 'example.com')
    assert_includes decoded_text_part(email), "Abrir la asignación de capacitación:\n#{url}"
    %w[Audición Visión Habla Movilidad Cognición].each { |label| assert_includes decoded_text_part(email), "- #{label}" }
    assert_not_includes decoded_text_part(email), '- Hearing'
  end

  test 'the stock trainer assignment uses application manager contacts and preferences rather than the first guardian' do
    TrainingSessionNotificationsMailer.any_instance.unstub(:find_text_template)
    EmailTemplate.where(name: 'training_session_notifications_trainer_assigned', format: :text, locale: 'en').destroy_all
    load Rails.root.join('db/seeds/email_templates/training_session_notifications_trainer_assigned.rb')
    first_guardian = create(:constituent, locale: 'en', phone_type: 'voice', physical_address_1: 'Other Guardian Lane')
    manager = create(:constituent, locale: 'es', phone_type: 'text', preferred_means_of_communication: 'asl',
                                   physical_address_1: 'Managing Guardian Avenue')
    applicant = create(:constituent, email: "dependent-#{SecureRandom.uuid}@system.matvulcan.local",
                                     dependent_email: manager.email, phone: '000-123-4567', dependent_phone: manager.phone,
                                     physical_address_1: 'Applicant Street')
    create(:guardian_relationship, guardian_user: first_guardian, dependent_user: applicant)
    create(:guardian_relationship, guardian_user: manager, dependent_user: applicant)
    application = create(:application, user: applicant, managing_guardian: manager, assigned_trainer: @trainer)
    training_session = create(:training_session, application: application, trainer: @trainer)

    email = TrainingSessionNotificationsMailer.with(assignment_notice_params(training_session, training_session.trainer)).trainer_assigned.deliver_now
    body = decoded_text_part(email)

    assert_equal [@trainer.email], email.to
    assert_includes body, applicant.full_name
    url = Rails.application.routes.url_helpers.trainers_training_session_url(training_session, host: 'example.com')
    assert_includes body, "Open training assignment:\n#{url}"
    assert_includes body, "- Email: #{manager.email}"
    assert_includes body, "- Phone: #{manager.phone}"
    assert_includes body, "- Address: #{manager.physical_address_1}"
    assert_includes body, '- Preferred language: Spanish'
    assert_includes body, '- Preferred contact method: Text/SMS'
    assert_includes body, '- Communication modality: American Sign Language (ASL)'
    assert_not_includes body, applicant.email
    assert_not_includes body, applicant.phone
    assert_not_includes body, first_guardian.email
    assert_not_includes body, first_guardian.phone
    assert_not_includes body, first_guardian.physical_address_1
    assert_not_includes body, applicant.physical_address_1
  end

  test 'the stock trainer assignment supplies missing contact labels for an address-only applicant' do
    TrainingSessionNotificationsMailer.any_instance.unstub(:find_text_template)
    EmailTemplate.where(name: 'training_session_notifications_trainer_assigned', format: :text, locale: 'en').destroy_all
    load Rails.root.join('db/seeds/email_templates/training_session_notifications_trainer_assigned.rb')
    applicant = Current.instance.set(paper_context: true) do
      create(:constituent, email: nil, phone: nil, phone_type: 'letter', communication_preference: 'letter')
    end
    application = create(:application, user: applicant, assigned_trainer: @trainer)
    training_session = create(:training_session, application: application, trainer: @trainer)

    email = TrainingSessionNotificationsMailer.with(assignment_notice_params(training_session, training_session.trainer)).trainer_assigned.deliver_now
    body = decoded_text_part(email)

    assert_equal [@trainer.email], email.to
    assert_includes body, '- Email: Not specified'
    assert_includes body, '- Phone: Not specified'
    assert_includes body, applicant.physical_address_1
  end

  test 'trainer_assigned footer uses program name fallback' do
    TrainingSessionNotificationsMailer.any_instance.unstub(:find_text_template)
    EmailTemplate.where(name: 'training_session_notifications_trainer_assigned', format: :text, locale: 'en').destroy_all
    EmailTemplate.create!(
      name: 'training_session_notifications_trainer_assigned',
      format: :text,
      locale: 'en',
      subject: 'Trainer assigned',
      description: 'Trainer assigned footer test template',
      body: <<~TEXT,
        {{ trainer_full_name }}
        {{ constituent_language }}
        {{ constituent_contact_method }}
        {{ constituent_communication_modality }}
        {{ footer_text }}
      TEXT
      variables: {
        'required' => %w[
          trainer_full_name
          constituent_language
          constituent_contact_method
          constituent_communication_modality
          footer_text
        ],
        'optional' => []
      },
      version: 1
    )
    @constituent.update!(locale: 'es', phone_type: 'videophone', preferred_means_of_communication: 'asl')
    Policy.stubs(:get).returns(nil)
    Policy.stubs(:get).with('organization_name').returns(nil)

    email = TrainingSessionNotificationsMailer.with(assignment_notice_params(@assigned_session, @trainer)).trainer_assigned.deliver_now

    text = decoded_text_part(email)
    assert_includes text, @trainer.full_name
    assert_includes text, 'Spanish'
    assert_includes text, 'Videophone (ASL)'
    assert_includes text, 'American Sign Language (ASL)'
    assert_not_includes text, '{english:'
    assert_includes text, 'Maryland Accessible Telecommunications Program'
    assert_not_includes text, 'MAT-Vulcan'
  end

  test 'training_scheduled' do
    expected_date = @scheduled_for.strftime('%B %d, %Y')
    expected_text = "Mock Body for #{@constituent.full_name} with #{@trainer.full_name} on #{expected_date}"
    training_scheduled_template = mock('training_scheduled_specific')
    training_scheduled_template.stubs(:subject).returns('Training scheduled')
    training_scheduled_template.stubs(:render_subject).returns('Training scheduled')
    training_scheduled_template.stubs(:render_email).returns(['Training scheduled', expected_text])
    training_scheduled_template.stubs(:enabled?).returns(true)
    training_scheduled_template.stubs(:locale).returns('en')

    TrainingSessionNotificationsMailer.any_instance.stubs(:find_text_template)
                                      .with('training_session_notifications_training_scheduled', locale: 'en')
                                      .returns(training_scheduled_template)

    emails = capture_emails do
      TrainingSessionNotificationsMailer.training_scheduled(@training_session).deliver_now
    end

    assert_equal 1, emails.size
    email = emails.first

    assert_equal ['no_reply@mdmat.org'], email.from
    assert_equal [@constituent.email], email.to
    assert_equal 'Training scheduled', email.subject

    assert_equal 0, email.parts.size, 'Email should have no parts (non-multipart).'
    assert_includes email.content_type, 'text/plain', 'Email should be text/plain (may include charset)'

    assert_includes email.body.to_s, expected_text
  end

  test 'training_scheduled renders a real Liquid text template' do
    TrainingSessionNotificationsMailer.any_instance.unstub(:find_text_template)
    expected_date = @scheduled_for.strftime('%B %d, %Y')
    create_real_text_email_template(
      name: 'training_session_notifications_training_scheduled',
      subject: 'Training {{ application_id }}',
      body: '{{ constituent_name }} with {{ trainer_name }} on {{ scheduled_date }}',
      required: %w[application_id constituent_name trainer_name scheduled_date]
    )

    email = TrainingSessionNotificationsMailer.training_scheduled(@training_session).deliver_now

    assert_equal ['no_reply@mdmat.org'], email.from
    assert_equal [@constituent.email], email.to
    assert_equal "Training #{@application.id}", email.subject
    assert_includes email.body.to_s, @constituent.full_name
    assert_includes email.body.to_s, @trainer.full_name
    assert_includes email.body.to_s, expected_date
  end
end
