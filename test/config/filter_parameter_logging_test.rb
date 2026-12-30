# frozen_string_literal: true

require 'test_helper'

class FilterParameterLoggingTest < ActiveSupport::TestCase
  test 'application note text is filtered from request parameters and SQL bind values' do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    filtered = filter.filter('application_note' => { 'content' => 'private note', 'internal_only' => 'true' })

    assert_equal({ 'content' => '[FILTERED]', 'internal_only' => 'true' }, filtered.fetch('application_note'))
    assert_equal '[FILTERED]', ActiveRecord::Base.inspection_filter.filter_param('content', 'private note')
  end

  test 'service mileage is filtered with the other financial inputs' do
    filtered = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(
      'mileage' => '24.5', 'finance' => { 'mileage' => '24.5', 'mileage_rate' => '0.725', 'hourly_rate' => '95', 'billable_hours' => '1.5' }
    )
    assert_equal '[FILTERED]', filtered['mileage']
    %w[mileage mileage_rate hourly_rate billable_hours].each { |field| assert_equal '[FILTERED]', filtered['finance'][field] }
  end

  test 'training trip addresses and quantities are filtered from request and SQL logs' do
    trip_fields = %w[trip_origin trip_destination trip_mileage trip_hours].index_with('private-trip-report')
    finance_fields = %w[origin destination travel_hours travel_hourly_rate].index_with('private-trip-finance')
    filtered = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(trip_fields.merge('finance' => finance_fields))

    trip_fields.each_key { |field| assert_equal '[FILTERED]', filtered[field] }
    finance_fields.each_key { |field| assert_equal '[FILTERED]', filtered.dig('finance', field) }

    trainer = create(:trainer)
    admin = create(:admin)
    trip = nil
    sql = capture_active_record_log do
      trip = TrainingTrip.create!(trainer:, service_date: Date.current, origin: 'private-trip-origin',
                                  destination: 'private-trip-destination', travel_hours: '2.37', travel_hourly_rate: '30')
      Icanconnect::FilingWriter.new(actor: admin).update_evidence!(record: trip, lock_version: trip.lock_version,
                                                                   attributes: { 'origin' => 'private-trip-new-origin' })
    end
    %w[origin destination travel_hours travel_hourly_rate metadata].each { |field| assert_match(/"#{field}", "\[FILTERED\]"/, sql) }
    assert_no_match(/private-trip-/, sql)
    event = Event.find_by!(auditable: trip, action: 'icc_financial_evidence_updated')
    assert_includes event.metadata.fetch('changed_fields'), 'origin'
    assert_equal AuditMetadataPrivacy::WITHHELD, event.metadata.dig('after', 'origin')
    assert_equal 'private-trip-new-origin', trip.reload.origin
  end

  test 'purchase order amounts are filtered inside finance parameters' do
    amounts = %w[shipping_cost tax_cost other_cost invoice_total].index_with('12.34')
    filtered = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter('finance' => amounts)

    assert_equal amounts.transform_values { '[FILTERED]' }, filtered.fetch('finance')
  end

  test 'beneficiary program and setup classifications are filtered through nested hashes and arrays' do
    values = { 'program_disability_groups' => ['deafblind'], 'disability_setup_group' => 'deaf', 'supplier_setup_group' => 'mobility' }
    filtered = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(
      values.merge('application' => values, 'lines' => [values])
    )
    values.each_key do |key|
      assert_equal '[FILTERED]', filtered[key]
      assert_equal '[FILTERED]', filtered['application'][key]
      assert_equal '[FILTERED]', filtered['lines'].first[key]
    end
  end

  test 'shipping snapshot names are filtered at every nesting level including state and care-of' do
    fields = EquipmentShipping::FIELDS
    payload = fields.index_with { 'private shipping content' }
    filtered = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(payload.merge('nested' => payload))
    fields.each do |field|
      assert_equal '[FILTERED]', filtered[field]
      assert_equal '[FILTERED]', filtered['nested'][field]
    end
  end

  test 'normal DocuSeal completion parameters redact private document and audit URLs' do
    payload = {
      'event_type' => 'form.completed',
      'data' => {
        'submission_id' => 'submission-123',
        'documents' => [
          { 'url' => 'https://private.example/signed.pdf?token=document-secret', 'filename' => 'private-name.pdf' },
          { 'url' => 'https://private.example/another.pdf?token=another-secret' }
        ],
        'audit_log_url' => 'https://private.example/audit?token=audit-secret'
      },
      'url' => 'https://public.example/help'
    }
    filtered = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(payload)

    assert_equal '[FILTERED]', filtered.dig('data', 'documents')
    assert_equal '[FILTERED]', filtered.dig('data', 'audit_log_url')
    assert_equal 'submission-123', filtered.dig('data', 'submission_id')
    assert_equal 'form.completed', filtered['event_type']
    assert_equal 'https://public.example/help', filtered['url']
    assert_not_includes filtered.inspect, 'private.example'
    assert_not_includes filtered.inspect, 'private-name.pdf'
  end

  test 'upload receipts are filtered under their original file field names' do
    fields = %w[file income_proof residency_proof id_proof disability_certification w9_form document]
    filtered = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(
      'application' => fields.index_with { 'private-upload-receipt' }, 'purpose' => 'proof'
    )
    fields.each { |field| assert_equal '[FILTERED]', filtered.dig('application', field) }
    assert_equal 'proof', filtered['purpose']
  end

  test 'vendor TIN parameters are filtered at every request nesting level' do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    filtered = filter.filter('business_tax_id' => '123456789', 'vendor' => { 'business_tax_id' => '987654321' },
                             'users_vendor' => { 'business_tax_id' => '98-7654321' })

    assert_equal '[FILTERED]', filtered['business_tax_id']
    assert_equal '[FILTERED]', filtered.dig('vendor', 'business_tax_id')
    assert_equal '[FILTERED]', filtered.dig('users_vendor', 'business_tax_id')
  end

  test 'Postmark filters do not hide unrelated request diagnostics' do
    parameters = {
      'content_type' => 'application/json', 'description' => 'equipment category',
      'from_date' => '2026-09-01', 'subject_type' => 'Application', 'metadata_kind' => 'delivery'
    }

    assert_equal parameters, ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(parameters)
  end

  test 'authorization credentials remain filtered globally without matching unrelated keys' do
    filtered = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(
      'Authorization' => 'Basic private-credential', 'HTTP_AUTHORIZATION' => 'Bearer private-token',
      'authorization_method' => 'basic'
    )

    assert_equal '[FILTERED]', filtered['Authorization']
    assert_equal '[FILTERED]', filtered['HTTP_AUTHORIZATION']
    assert_equal 'basic', filtered['authorization_method']
  end

  test 'autosave logs retain the field and revision but redact its value and page id' do
    filtered = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(
      'field_name' => 'application[certifying_professional_email]', 'field_value' => 'doctor@example.com',
      'autosave_context' => '0194504e-7920-4c00-b289-bd47348794b6', 'autosave_revision' => '7'
    )
    assert_equal '[FILTERED]', filtered['field_value']
    assert_equal '[FILTERED]', filtered['autosave_context']
    assert_equal 'application[certifying_professional_email]', filtered['field_name']
    assert_equal '7', filtered['autosave_revision']
  end

  test 'filters contact and password parameters from logs' do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    filtered = filter.filter(
      'contact' => '410-555-0198',
      'password' => 'password1234',
      'two_factor_sign_in_token' => 'private-pending-sign-in',
      'session_token_digest' => 'private-session-digest',
      'code' => '123456',
      'controller' => 'sessions',
      'action' => 'create'
    )

    assert_equal '[FILTERED]', filtered['contact']
    assert_equal '[FILTERED]', filtered['password']
    assert_equal '[FILTERED]', filtered['two_factor_sign_in_token']
    assert_equal '[FILTERED]', filtered['session_token_digest']
    assert_equal '[FILTERED]', filtered['code']
    assert_equal 'sessions', filtered['controller']
    assert_equal 'create', filtered['action']
  end

  test 'dependent corrections filter delivery details and identity verification' do
    filtered = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(
      'correspondence' => { 'email' => 'private@example.test', 'phone' => '4105550100' },
      'contact_verification' => { 'reference' => 'Private case' }
    )
    assert_equal '[FILTERED]', filtered.dig('correspondence', 'email')
    assert_equal '[FILTERED]', filtered.dig('correspondence', 'phone')
    assert_equal '[FILTERED]', filtered['contact_verification']
  end

  test 'account authority form secrets and staff references are filtered at nested request boundaries' do
    keys = %w[proposed_value verification_reference credential reauthentication_challenge factor_enrollment_authority]
    values = keys.index_with { 'private-account-authority-sentinel' }
    filtered = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(
      values.merge('contact_change_request' => values, 'purpose' => 'new_email')
    )
    keys.each do |key|
      assert_equal '[FILTERED]', filtered[key]
    end
    assert_equal '[FILTERED]', filtered['contact_change_request']
    assert_equal 'new_email', filtered['purpose']
    assert_not_includes filtered.inspect, 'private-account-authority-sentinel'
  end

  test 'evaluation free text is filtered in nested hashes and arrays without hiding ordinary fields' do
    filtered = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(
      'notes' => 'Private report context',
      'post_completion_notes' => 'Private supplemental context',
      'working_notes' => 'Private scheduling context',
      'reschedule_reason' => 'Private reason for postponing the appointment',
      'attendees_field' => ['Private attendee name'],
      'evaluation' => {
        'notes' => 'Private appointment findings',
        'post_completion_notes' => 'Private follow-up findings',
        'working_notes' => 'Private appointment context',
        'recommendation_notes' => 'Personal assessment rationale',
        'reschedule_reason' => 'Private family circumstances',
        'attendees_field' => 'Private interpreter and family names',
        'recommendation_outcome' => 'no_suitable_product',
        'location' => 'Main Office'
      },
      'evaluations' => [
        { 'notes' => 'Private report in an array',
          'post_completion_notes' => 'Private supplemental note in an array',
          'working_notes' => 'Private contact attempts in an array',
          'recommendation_notes' => 'Private rationale in an array',
          'reschedule_reason' => 'Private rescheduling reason in an array',
          'attendees_field' => ['Private support person in an array'],
          'id' => '17', 'status' => 'completed' }
      ],
      'controller' => 'evaluators/evaluations', 'action' => 'supplemental_notes'
    )

    assert_equal '[FILTERED]', filtered['notes']
    assert_equal '[FILTERED]', filtered['post_completion_notes']
    assert_equal '[FILTERED]', filtered['working_notes']
    assert_equal '[FILTERED]', filtered['reschedule_reason']
    assert_equal '[FILTERED]', filtered['attendees_field']
    %w[notes post_completion_notes working_notes recommendation_notes reschedule_reason attendees_field].each do |field|
      assert_equal '[FILTERED]', filtered.dig('evaluation', field)
      assert_equal '[FILTERED]', filtered['evaluations'].first[field]
    end
    assert_equal 'no_suitable_product', filtered.dig('evaluation', 'recommendation_outcome')
    assert_equal 'Main Office', filtered.dig('evaluation', 'location')
    assert_equal '17', filtered['evaluations'].first['id']
    assert_equal 'completed', filtered['evaluations'].first['status']
    assert_equal 'evaluators/evaluations', filtered['controller']
    assert_equal 'supplemental_notes', filtered['action']
  end

  test 'training text is redacted at top level and in nested hashes and arrays before request logs render' do
    private_text = 'TrainingPrivateLogSentinel7284'
    fields = %w[internal_notes constituent_summary cancellation_reason no_show_notes reschedule_reason]
    values = fields.index_with { |field| "#{private_text}:#{field}" }
    filtered = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(
      values.merge('training_session' => values.merge('summary_locale' => 'es', 'duration_hours' => '1.5'),
                   'training_sessions' => [values.merge('id' => '7', 'status' => 'completed')],
                   'controller' => 'trainers/training_sessions', 'action' => 'complete')
    )

    fields.each do |field|
      assert_equal '[FILTERED]', filtered[field]
      assert_equal '[FILTERED]', filtered.dig('training_session', field)
      assert_equal '[FILTERED]', filtered['training_sessions'].first[field]
    end
    assert_equal 'es', filtered.dig('training_session', 'summary_locale')
    assert_equal '1.5', filtered.dig('training_session', 'duration_hours')
    assert_equal '7', filtered['training_sessions'].first['id']
    assert_equal 'completed', filtered['training_sessions'].first['status']
    assert_equal 'trainers/training_sessions', filtered['controller']
    assert_equal 'complete', filtered['action']
    assert_not_includes "Parameters: #{filtered.inspect}", private_text
  end

  test 'training stored free text does not appear in SQL bind debug logs' do
    session = create(:training_session)
    fields = %w[internal_notes constituent_summary cancellation_reason no_show_notes reschedule_reason]
    values = fields.index_with { |field| "TrainingSqlPrivateProbe:#{field}" }
    log = capture_active_record_log { session.update!(values) }

    assert_not_includes log, 'TrainingSqlPrivateProbe'
    fields.each do |field|
      assert_includes log, "[\"#{field}\", \"[FILTERED]\"]"
      assert_equal values.fetch(field), session.reload.public_send(field)
    end
  end

  test 'evaluation attendee names are filtered at their stored SQL attribute as well as the form field' do
    evaluation = create(:evaluation)

    log = capture_active_record_log do
      evaluation.update!(attendees_field: 'SqlAttendeeProbeName')
    end

    assert_no_match(/SqlAttendeeProbeName/, log)
    assert_match(/\["attendees", "\[FILTERED\]"\]/, log)
    assert_equal [{ 'name' => 'SqlAttendeeProbeName' }], evaluation.reload.attendees
  end

  # Paper identity review posts the applicant's identifying facts; the server renders the review
  # form with a short-lived decision token, which the form then submits back. POST keeps those out
  # of the URL, and the filters keep them out of the log. The names travel with a date of birth
  # and an address, and that combination identifies a person.
  test 'filters paper identity review facts and the decision token from logs' do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    filtered = filter.filter(
      'constituent' => {
        'first_name' => 'Jane', 'last_name' => 'Doe', 'date_of_birth' => '1990-04-02',
        'email' => 'jane@example.com', 'phone' => '555-000-0000',
        'physical_address_1' => '1 Main St', 'city' => 'Baltimore', 'zip_code' => '21201'
      },
      'identity_review_receipt' => "v1:#{Time.current.to_i}:#{'a' * 64}",
      'controller' => 'admin/paper_applications',
      'action' => 'identity_review'
    )

    %w[first_name last_name date_of_birth email phone physical_address_1 city zip_code].each do |field|
      assert_equal '[FILTERED]', filtered['constituent'][field], "#{field} must not reach the log"
    end
    assert_equal '[FILTERED]', filtered['identity_review_receipt'],
                 'the decision token authorizes a creation and must not outlive its request in a log'
    assert_equal 'identity_review', filtered['action']
  end

  # Filtering request parameters is half the work. The identity-matching query logs the same names
  # again on the way to the database. `filter_parameters` matches on a bind's attribute name. A
  # positional bind, which Active Record logs as `[nil, "smith"]`, has no name to match, so it
  # lands in the query log in the clear. The date of birth stayed filtered only because a hash
  # condition carries its column name.
  #
  # Assert that neither name reaches the log and that both named binds are redacted.
  test 'the duplicate-matching query does not write names to the query log' do
    log = capture_active_record_log do
      Users::Constituent.find_duplicates('SqlBindProbeFirst', 'SqlBindProbeLast', Date.new(1990, 4, 2)).to_a
    end

    assert_no_match(/sqlbindprobefirst/i, log, 'the first name reached the query log')
    assert_no_match(/sqlbindprobelast/i, log, 'the last name reached the query log')
    assert_match(/\["first_name", "\[FILTERED\]"\]/, log, 'the first name bind should be named and redacted')
    assert_match(/\["last_name", "\[FILTERED\]"\]/, log, 'the last name bind should be named and redacted')
  end

  # Redaction must not change what the query matches. This query decides whether two people are the
  # same person.
  test 'the duplicate-matching query still matches case-insensitively on name and date of birth' do
    existing = create(:constituent, first_name: 'Casing', last_name: 'Probe',
                                    date_of_birth: Date.new(1990, 4, 2))

    assert_includes Users::Constituent.find_duplicates('cAsInG', 'pRoBe', Date.new(1990, 4, 2)).map(&:id),
                    existing.id
    assert_not_includes Users::Constituent.find_duplicates('Casing', 'Probe', Date.new(1991, 4, 2)).map(&:id),
                        existing.id
  end

  test 'equipment identifiers and correction context are redacted from nested requests' do
    filtered = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(
      'equipment_item' => { 'imei' => '123456789012345', 'normalized_imei' => '123456789012345',
                            'serial_number' => 'DeviceSerial', 'tracking_number' => 'Package', 'carrier' => 'ups' },
      'reason' => 'Private correction context', 'serial_duplicate_reason' => 'Private acknowledgment',
      'impact_token' => 'Signed confirmation'
    )
    %w[imei normalized_imei serial_number tracking_number].each { |field| assert_equal '[FILTERED]', filtered.dig('equipment_item', field) }
    %w[reason serial_duplicate_reason impact_token].each { |field| assert_equal '[FILTERED]', filtered[field] }
    assert_equal 'ups', filtered.dig('equipment_item', 'carrier')
  end

  test 'the staff access confirmation token is filtered without hiding fields that merely mention confirmation' do
    filtered = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(
      'confirmation' => 'signed-impact-token', 'capability' => 'can_train', 'operation_id' => 'op-1',
      'user' => { 'confirmation' => 'nested-token', 'confirmation_status' => 'pending' }
    )

    assert_equal '[FILTERED]', filtered['confirmation']
    assert_equal '[FILTERED]', filtered.dig('user', 'confirmation')
    assert_equal 'pending', filtered.dig('user', 'confirmation_status')
    assert_equal 'can_train', filtered['capability']
    assert_equal 'op-1', filtered['operation_id']
  end

  private

  def capture_active_record_log
    io = StringIO.new
    original = ActiveRecord::Base.logger
    ActiveRecord::Base.logger = ActiveSupport::Logger.new(io)
    ActiveRecord::Base.logger.level = :debug
    yield
    io.string
  ensure
    ActiveRecord::Base.logger = original
  end
end
