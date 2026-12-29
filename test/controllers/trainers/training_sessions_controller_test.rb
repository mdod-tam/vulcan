# frozen_string_literal: true

require 'test_helper'

module Trainers
  class TrainingSessionsControllerTest < ActionDispatch::IntegrationTest
    include IcanconnectTestSupport

    setup do
      Policy.stubs(:max_training_sessions).returns(5)
      @trainer = create(:trainer)
      @admin = create(:admin)
      @application = create(:application, :approved, :with_all_proofs, application_date: Date.current, assigned_trainer: @trainer)
      @session = create(:training_session, :scheduled, application: @application, trainer: @trainer,
                                                       created_at: 2.days.ago, internal_notes: 'Private preparation retained', scheduled_for: 1.day.from_now.change(sec: 0))
      @product = create(:product)
      @other_trainer = create(:trainer)
      @other_session = create(:training_session, :scheduled, trainer: @other_trainer)
      sign_in_for_controller_test(@trainer, bypass_mfa_enrollment: true)
    end

    test 'a signed-out trainer returns to the linked assignment after sign-in and verification' do
      secret = ROTP::Base32.random_base32
      @trainer.totp_credentials.create!(secret: secret, nickname: 'Authenticator app', last_used_at: 1.minute.ago)
      assignment_path = trainers_training_session_path(@session)
      reset!

      get assignment_path
      assert_redirected_to sign_in_path

      post sign_in_path, params: { contact: @trainer.email, password: 'password1234' }
      assert_redirected_to verify_method_two_factor_authentication_path(type: 'totp')

      post process_verification_two_factor_authentication_path(type: 'totp'), params: { code: ROTP::TOTP.new(secret).now }
      assert_redirected_to assignment_path
      follow_redirect!
      assert_response :success
      assert_select '#session-heading', text: /#{Regexp.escape(@application.user.full_name)}/
    end

    test 'the final visit warning accounts for both available funding sources' do
      start_icanconnect!
      Policy.stubs(:max_training_sessions).returns(1)
      Policy.stubs(:max_icc_training_sessions).returns(1)
      application = approved_deafblind_application(application_date: Date.current, assigned_trainer: @trainer)
      visit = create(:training_session, application:, trainer: @trainer)
      create(:equipment_item, **ProgramContact.office_shipping_snapshot.symbolize_keys, application:, shipping_destination: :mat_office)

      get trainers_training_session_path(visit)
      assert_response :success
      assert_select '#schedule-heading'
      assert_select 'p', text: I18n.t('equipment_deliveries.last_visit_help'), count: 0

      Policy.stubs(:max_icc_training_sessions).returns(0)
      get trainers_training_session_path(visit)
      assert_response :success
      assert_select 'p', text: I18n.t('equipment_deliveries.last_visit_help')
    end

    test 'current trainer sees coordinating contact preparation and named outcome controls' do
      get trainers_training_session_path(@session)

      assert_response :success
      assert_select '#session-heading ~ dl dt', text: 'Scheduled appointment'
      assert_select "#session-heading ~ dl time[datetime='#{@session.scheduled_for.iso8601}']",
                    text: "#{@session.scheduled_for.strftime('%B %-d, %Y %H:%M')} Eastern time"
      assert_select '#preparation-heading', text: 'Preparation and coordinating contact'
      assert_select "a[href='mailto:#{@application.user.email}']"
      assert_select "a[href='#{admin_application_path(@application)}']", count: 0
      assert_select '#report-heading[tabindex="-1"]', text: /Training report for/
      assert_select 'details summary', text: 'Cancel appointment'
      assert_select 'details summary', text: 'Reschedule at constituent request'
      assert_select '#no_show_no_show_notes', count: 0
      assert_select "form[action='#{schedule_additional_trainers_training_session_path(@session)}']", count: 0
      assert_select '#complete_internal_notes', text: 'Private preparation retained'
      assert_select_value '#complete_product_trained_on_id', ''
      assert_select '#complete_completed_at[value]', count: 0
      assert_select '#complete_duration_hours[aria-describedby=duration_hours_hint]'
      assert_select '#duration_hours_hint', text: 'For 1 hour and 30 minutes, enter 1.5.'
      assert_select '#other-actions', text: 'Other appointment actions'
      assert_select '#complete_provider_choice_self[required]:not([checked])'
      assert_select 'h2#training-capacity-heading', text: 'Training session allowance'
      assert_operator response.body.index('id="session-actions"'), :<, response.body.index('id="preparation-heading"')
      assert_select 'label[for=complete_completed_at]', text: /Training end date/
      assert_select '#complete_appointment_time[aria-describedby=complete_time_help]'
      assert_select '#complete_time_help', text: /Eastern time/
      assert_select 'label[for=complete_constituent_summary] span', text: '(required)'
      assert_select '#complete_constituent_summary[aria-describedby=complete-summary-help]'
      assert_select '#complete_internal_notes[aria-describedby=complete-observations-help]'
    end

    test 'completion equipment choices stay scoped to received beneficiary devices and preserve a rejected selection' do
      unit = create(:equipment_item, application: @application, product: @product,
                                     shipped_at: 2.days.ago.to_date, tracking_number: 'RECEIVED', delivered_on: Date.yesterday)
      in_transit = create(:equipment_item, **ProgramContact.office_shipping_snapshot.symbolize_keys,
                                          application: @application, product: @product, shipping_destination: :mat_office,
                                          shipped_at: Date.yesterday, tracking_number: 'IN-TRANSIT', handoff_trainer: @trainer)
      withdrawn = create(:equipment_item, application: @application, product: @product, purchase_order: nil, withdrawn_at: Time.current)
      unrelated = create(:equipment_item)

      get trainers_training_session_path(@session)

      assert_response :success
      assert_select "input[name='equipment_item_ids[]'][value='#{unit.id}']"
      [withdrawn, unrelated, in_transit].each { |item| assert_select "input[name='equipment_item_ids[]'][value='#{item.id}']", count: 0 }

      post complete_trainers_training_session_path(@session), params: completion_params.merge(duration_hours: '', equipment_item_ids: [unit.id.to_s])

      assert_response :unprocessable_content
      assert_select "input[name='equipment_item_ids[]'][value='#{unit.id}'][checked]"
      [withdrawn, unrelated, in_transit].each { |item| assert_select "input[name='equipment_item_ids[]'][value='#{item.id}']", count: 0 }

      post complete_trainers_training_session_path(@session), params: completion_params.merge(equipment_item_ids: [in_transit.id.to_s])

      assert_response :unprocessable_content
      assert_select '#complete-errors', text: /Select only devices the constituent had received by this visit/
      assert_predicate @session.reload, :status_scheduled?
      assert_empty @session.equipment_items
    end

    test 'completion requires confirming every device in custody and retains partial choices on error' do
      Policy.stubs(:max_training_sessions).returns(1)
      address = ProgramContact::OFFICE_ADDRESS_FIELDS.transform_keys { |key| :"shipping_#{key}" }
      unit = create(:equipment_item, **address, application: @application, product: @product, shipping_destination: :mat_office,
                                                shipped_at: Date.yesterday, tracking_number: 'FOR-VISIT', mat_received_at: 1.day.ago,
                                                handoff_trainer: @trainer, trainer_handoff_method: :pickup,
                                                trainer_handoff_planned_at: 1.day.ago, trainer_handed_off_at: 1.day.ago)
      linked_only = create(:equipment_item, application: @application, product: @product, shipping_destination: :constituent,
                                            shipped_at: 2.days.ago.to_date, tracking_number: 'LINK-ONLY', delivered_on: Date.yesterday)
      session_path = complete_trainers_training_session_path(@session)
      attempted = completion_params.merge(delivered_equipment_item_ids: [unit.id.to_s])

      pending = create(:equipment_item, **address, application: @application, product: @product, shipping_destination: :mat_office,
                                                   shipped_at: Date.yesterday, tracking_number: 'ALSO-FOR-VISIT', mat_received_at: 1.day.ago,
                                                   handoff_trainer: @trainer, trainer_handoff_method: :pickup,
                                                   trainer_handoff_planned_at: 1.day.ago, trainer_handed_off_at: 1.day.ago)
      post session_path, params: attempted.merge(equipment_item_ids: [linked_only.id.to_s])

      assert_response :unprocessable_content
      assert_select '#complete-errors[role=alert] a[href="#complete-delivered-devices"]', text: 'Confirm delivery for every device you had for this visit.'
      assert_select '#complete-delivered-devices[aria-describedby="complete-delivered-equipment-item-ids-error"]'
      assert_select "input[name='delivered_equipment_item_ids[]'][value='#{unit.id}'][checked]"
      assert_select "input[name='delivered_equipment_item_ids[]'][value='#{pending.id}']:not([checked])"
      assert_select "input[name='delivered_equipment_item_ids[]'][value='#{linked_only.id}']", count: 0
      assert_select "input[name='equipment_item_ids[]'][value='#{unit.id}']:not([checked])"
      assert_select "input[name='equipment_item_ids[]'][value='#{linked_only.id}'][checked]"
      assert_predicate @session.reload, :status_scheduled?
      assert_nil @session.report_submitted_at
      assert_empty @session.equipment_items
      assert_nil unit.reload.delivered_on
      assert_nil pending.reload.delivered_on

      all_deliveries = attempted.merge(delivered_equipment_item_ids: [unit.id.to_s, pending.id.to_s])
      other_model = create(:product)
      post session_path, params: all_deliveries.merge(equipment_item_ids: [unit.id.to_s], product_trained_on_id: other_model.id.to_s)

      assert_response :unprocessable_content
      assert_select '#complete-errors', text: /must include the catalog product trained on/
      assert_empty @session.reload.training_session_equipment_items
      assert_nil unit.reload.delivered_on
      assert_nil pending.reload.delivered_on

      post session_path, params: all_deliveries.merge(equipment_item_ids: [unit.id.to_s, linked_only.id.to_s])

      assert_redirected_to trainers_training_session_path(@session, anchor: 'training-confirmation')
      assert_predicate @session.reload, :status_completed?
      assert_equal [unit.id, linked_only.id].sort, @session.equipment_item_ids.sort
      delivery_ids = @session.training_session_equipment_items.delivered_during_visit.pluck(:equipment_item_id)
      assert_equal [unit.id, pending.id].sort, delivery_ids.sort
      assert_equal @session.completed_at.to_date, unit.reload.delivered_on
      assert_equal @session.completed_at.to_date, pending.reload.delivered_on
      assert_equal Date.yesterday, linked_only.reload.delivered_on
      assert_predicate @application.reload, :training_session_quota_exhausted?
    end

    test 'completion rejects confirming a late handoff and lets the trainer finish the earlier visit' do
      address = ProgramContact.office_shipping_snapshot.symbolize_keys
      first = create(:equipment_item, **address, application: @application, product: @product, shipping_destination: :mat_office,
                                                 shipped_at: Date.yesterday, tracking_number: 'FIRST-VISIT', mat_received_at: 1.day.ago,
                                                 handoff_trainer: @trainer, trainer_handoff_method: :pickup,
                                                 trainer_handoff_planned_at: 1.day.ago, trainer_handed_off_at: 1.day.ago)
      late = create(:equipment_item, **address, application: @application, product: @product, shipping_destination: :mat_office,
                                                shipped_at: Date.yesterday, tracking_number: 'LATE-HANDOFF', mat_received_at: 1.day.ago,
                                                handoff_trainer: @trainer, trainer_handoff_method: :pickup,
                                                trainer_handoff_planned_at: 1.day.ago, trainer_handed_off_at: 10.minutes.ago)
      path = complete_trainers_training_session_path(@session)
      choices_path = equipment_choices_trainers_training_session_path(@session)
      get choices_path, params: completion_params.slice(:completed_at, :appointment_time, :appointment_period)
      assert_response :success
      assert_equal({ 'delivered' => [first.id], 'used' => [first.id] }, response.parsed_body)
      assert_includes response.headers['Cache-Control'], 'no-store'

      get choices_path, params: appointment_params(:completed_at, 5.minutes.ago)
      assert_response :success
      assert_equal [first.id, late.id].sort, response.parsed_body.fetch('delivered').sort

      post path, params: completion_params.merge(delivered_equipment_item_ids: [first.id.to_s, late.id.to_s])

      assert_response :unprocessable_content
      assert_select '#complete-errors', text: /Remove any confirmed device that MAT handed off after this visit/
      assert_select "input[name='delivered_equipment_item_ids[]'][value='#{first.id}'][checked]"
      assert_select "input[name='delivered_equipment_item_ids[]'][value='#{late.id}'][disabled]:not([checked])"
      assert_select "input[name='equipment_item_ids[]'][value='#{late.id}'][disabled]"
      assert_select "#complete_delivered_equipment_item_ids_#{late.id}-status", text: /Arrived after this visit/
      assert_predicate @session.reload, :status_scheduled?
      assert_nil first.reload.delivered_on

      post path, params: completion_params.merge(delivered_equipment_item_ids: [first.id.to_s])

      assert_redirected_to trainers_training_session_path(@session, anchor: 'training-confirmation')
      assert_empty @session.reload.equipment_item_ids
      assert_equal first.id, @session.training_session_equipment_items.delivered_during_visit.sole.equipment_item_id
      assert_equal @session.completed_at.to_date, first.reload.delivered_on
      assert_nil late.reload.delivered_on
    end

    test 'completion defaults use recorded appointment details but rejected blanks still win' do
      @session.update!(product_trained_on: @product, duration_hours: '1.5')
      travel_to(@session.scheduled_for + 1.hour) do
        sign_in_for_controller_test(@trainer, bypass_mfa_enrollment: true)
        get trainers_training_session_path(@session)

        assert_response :success
        assert_input_value '#complete_completed_at', ''
        assert_select_value '#complete_product_trained_on_id', @product.id.to_s
        assert_select '#complete_duration_hours' do |fields|
          assert_equal BigDecimal('1.5'), BigDecimal(fields.sole['value'])
        end

        attempted = completion_params.merge(completed_at: '', product_trained_on_id: '', duration_hours: '')
        post complete_trainers_training_session_path(@session), params: attempted
        assert_response :unprocessable_content
        assert_completion_values(attempted)
        assert_select_value '#complete_product_trained_on_id', ''
      end
    end

    test 'same product guidance has placement-specific unique headings and landmark names' do
      report = new_session(:completed, product_trained_on: @product)
      create(:product_resource, product: @product, title: 'Practice guide')
      purchase = create(:voucher_transaction, voucher: create(:voucher, application: report.application))
      purchase.voucher_transaction_products.create!(product: @product, quantity: 1)
      get trainers_training_session_path(report)

      assert_response :success
      document = response.parsed_body
      ids = document.css('[id]').pluck('id')
      assert_equal ids.uniq, ids
      regions = document.css('section[aria-labelledby]')
                        .select { |node| node['aria-labelledby'].include?('known-products-heading') || node['aria-labelledby'].include?('completed-trained-product-heading') }
      assert_equal 2, regions.length
      names = regions.map do |region|
        region['aria-labelledby'].split.map { |id| document.at_css("##{id}").text.strip }.join(' ')
      end
      assert_equal names.uniq, names
      assert(names.all? { |name| name.include?(@product.name) })
      assert_select 'section[aria-labelledby~="known-products-heading"] h4', text: /Practice|Guides for/
      assert_select 'section[aria-labelledby~="completed-trained-product-heading"] h3', text: /Guides for/
      assert_select 'dd[lang=en]', text: report.constituent_summary
    end

    test 'older reports do not claim that another appointment is unavailable' do
      report = new_session(:completed)
      create(:training_session, :requested, application: report.application, trainer: @trainer, created_at: Time.current)
      get trainers_training_session_path(report)

      assert_response :success
      assert_not_includes response.body, 'Another appointment is unavailable'
      assert_not_includes response.body, I18n.t('training_rules.close_open_first')
      assert_select 'input[value="Schedule another session"]', count: 0
    end

    test 'guardian-coordinated preparation uses the applications managing guardian and proposed summary language' do
      guardian = create(:constituent, locale: 'es')
      applicant = create(:constituent, dependent_email: guardian.email, dependent_phone: guardian.phone)
      create(:guardian_relationship, guardian_user: guardian, dependent_user: applicant)
      application = create(:application, :approved, :with_all_proofs, user: applicant, managing_guardian: guardian,
                                                                      application_date: Date.current, assigned_trainer: @trainer)
      session = create(:training_session, :scheduled, application: application, trainer: @trainer)

      get trainers_training_session_path(session)

      assert_response :success
      assert_includes response.body, guardian.full_name
      assert_select "a[href='mailto:#{guardian.email}']"
      assert_select "a[href='mailto:#{applicant.email}']", count: 0
      assert_select '#complete_summary_locale option[value=es][selected]'
      assert_includes response.body, 'Spanish'
    end

    test 'requested appointments offer scheduling and cancellation with a blank agreed date' do
      session = new_session(:requested)
      get trainers_training_session_path(session)

      assert_response :success
      assert_select "form[action='#{schedule_trainers_training_session_path(session)}']"
      assert_select "form[action='#{cancel_trainers_training_session_path(session)}']"
      assert_select '#schedule_scheduled_for[required]'
      assert_select '#schedule_scheduled_for[value]', count: 0
      assert_select 'details:not([open]) summary', text: 'Cancel this unscheduled appointment'
      assert_select "form[action='#{cancel_trainers_training_session_path(session)}'][data-turbo-confirm]"
      assert_select '#schedule_appointment_time[aria-describedby=schedule_time_help]'
      assert_select 'h2#session-actions-heading', text: 'Session actions'
      assert_select "form[action='#{complete_trainers_training_session_path(session)}']", count: 0
    end

    test 'admin oversight is read-only and another trainer has no report or contact access' do
      sign_in_for_controller_test(@admin, bypass_mfa_enrollment: true)
      get trainers_training_session_path(@session)
      assert_response :success
      assert_includes response.body, 'This view is read-only.'
      assert_select "form[action='#{complete_trainers_training_session_path(@session)}']", count: 0
      assert_select '#preparation-heading'

      sign_in_for_controller_test(@other_trainer, bypass_mfa_enrollment: true)
      get trainers_training_session_path(@session)
      assert_response :not_found
      assert_not_includes response.body, @application.user.email
    end

    test 'historical author retains their report without current contact preparation or newer reports' do
      report = new_session(:completed, internal_notes: 'Own authored observations', constituent_summary: 'Own shared summary')
      application = report.application
      contact_email = application.user.email
      assert_predicate Applications::TrainerAssignment.unassign(application, actor: @admin), :success?
      assert_predicate Applications::TrainerAssignment.assign(application, @other_trainer, actor: @admin, funding_source: 'mat'), :success?
      newer = create(:training_session, :completed, application: application, trainer: @other_trainer,
                                                    internal_notes: 'NEW TRAINER REPORT SENTINEL', constituent_summary: 'New shared summary')
      cancelled = create(:training_session, :cancelled, application: application, trainer: @other_trainer,
                                                        cancellation_reason: 'NEW CANCELLATION SENTINEL')
      create(:notification, notifiable: report, recipient: application.user, action: 'training_completed', delivery_status: :error)

      get trainers_training_session_path(report)

      assert_response :success
      assert_includes response.body, 'Own authored observations'
      assert_includes response.body, 'Own shared summary'
      assert_includes response.body, 'read-only access to this authored report'
      assert_not_includes response.body, contact_email
      assert_not_includes response.body, newer.internal_notes
      assert_not_includes response.body, cancelled.cancellation_reason
      assert_select '#preparation-heading', count: 0
      assert_select '#activity-history-heading', count: 0
      assert_select "[aria-label='#{I18n.t('delivery_visibility.history')}']", count: 0
      assert_select '[aria-label="Training capacity"]', count: 0
      assert_select 'form[action*="training_sessions"]', count: 0
      assert_select "a[href='#{trainers_training_session_path(newer)}']", count: 0
      assert_select 'h2', text: 'Previous completed reports', count: 0

      assert_no_difference ['TrainingSession.count', 'Event.count'] do
        post schedule_additional_trainers_training_session_path(report), params: appointment_params(:scheduled_for, 2.days.from_now)
      end
      assert_redirected_to trainers_training_session_path(report)
      assert_equal I18n.t('trainers.training_sessions.flash.assigned_trainer_only'), flash[:alert]
      follow_redirect!
      assert_select '[data-testid=flash-alert][role=alert][aria-live=assertive]', text: I18n.t('trainers.training_sessions.flash.assigned_trainer_only')
    end

    test 'early visit completion stores deliberate shared content and actual occurrence separately from submission' do
      actual_time = 2.hours.ago.change(sec: 0)
      assert_difference "Event.where(action: 'training_completed').count", 1 do
        post complete_trainers_training_session_path(@session), params: completion_params.merge(appointment_params(:completed_at, actual_time))
      end

      assert_response :see_other
      assert_redirected_to trainers_training_session_path(@session, anchor: 'training-confirmation')
      @session.reload
      assert @session.status_completed?
      assert_equal actual_time, @session.completed_at
      assert_operator @session.report_submitted_at, :>, @session.completed_at
      assert_operator @session.scheduled_for, :>, @session.completed_at
      assert_equal 'Shared practice and next steps', @session.constituent_summary
      assert_equal 'es', @session.summary_locale
      assert_equal 'Private report observations', @session.internal_notes
      assert_equal @product.id, @session.product_trained_on_id
      assert_equal BigDecimal('1.25'), @session.duration_hours
      assert_equal @trainer.id, @application.reload.assigned_trainer_id
      event = Event.find_by!(action: 'training_completed', auditable: @session)
      assert_not_includes event.metadata.to_json, 'Private report observations'
      assert_not_includes event.metadata.to_json, 'Shared practice and next steps'
      follow_redirect!
      assert_select '#training-confirmation[autofocus]', text: /Training report submitted for/
      assert_select '#activity-history-heading + div td', text: /Product: #{Regexp.escape(@product.name)}/
      assert_select '#activity-history-heading + div td', text: /Product ID:/, count: 0
    end

    test 'invalid completion retains all independent fields then unchanged and corrected retries remain truthful' do
      attempted = completion_params.merge(**appointment_params(:completed_at, 1.day.from_now),
                                          duration_hours: '1.75', internal_notes: 'Attempted private notes',
                                          constituent_summary: 'Attempted authored summary')
      2.times do
        assert_no_difference 'Event.count' do
          post complete_trainers_training_session_path(@session), params: attempted
        end
        assert_response :unprocessable_content
        assert @session.reload.status_scheduled?
        assert_nil @session.report_submitted_at
        assert_completion_values(attempted)
        assert_select '#complete-errors[role=alert][tabindex="-1"][data-controller=error-summary]'
        assert_select '#complete_completed_at[aria-invalid=true]'
        assert_select '#complete_provider_choice_self[checked]'
        assert_select '#complete_provider_id[disabled]'
      end

      post complete_trainers_training_session_path(@session),
           params: attempted.merge(**appointment_params(:completed_at, 1.hour.ago), internal_notes: '')
      assert_response :see_other
      assert @session.reload.status_completed?
      assert_equal '', @session.internal_notes
      assert_equal 'Attempted authored summary', @session.constituent_summary
    end

    test 'completion preserves deliberately blank required inputs without substituting report language or product' do
      attempted = completion_params.merge(completed_at: '', product_trained_on_id: '', duration_hours: '',
                                          internal_notes: '', constituent_summary: '', summary_locale: '')
      post complete_trainers_training_session_path(@session), params: attempted

      assert_response :unprocessable_content
      assert_completion_values(attempted)
      assert_select_value '#complete_summary_locale', ''
      assert_select_value '#complete_product_trained_on_id', ''
      assert_equal 'Private preparation retained', @session.reload.internal_notes
      assert_nil @session.constituent_summary
    end

    test 'missing trained product links its association error to the submitted product control' do
      post complete_trainers_training_session_path(@session), params: completion_params.merge(product_trained_on_id: '')

      assert_response :unprocessable_content
      assert_select '#complete_product_trained_on_id[aria-invalid=true]'
      assert_select '#complete-errors a[href="#complete_product_trained_on_id"]'
      assert @session.reload.status_scheduled?
      assert_nil @session.product_trained_on_id
    end

    test 'completion with omitted private notes retains preparation and cannot accept a supplied submission timestamp' do
      post complete_trainers_training_session_path(@session), params: completion_params.except(:internal_notes).merge(report_submitted_at: 5.years.ago)

      assert_response :see_other
      @session.reload
      assert_equal 'Private preparation retained', @session.internal_notes
      assert_operator @session.report_submitted_at, :>, 1.minute.ago
    end

    test 'new appointments accept only scheduling fields and preserve invalid submitted date location and private notes' do
      session = new_session(:requested)
      attempted = { **appointment_params(:scheduled_for, 1.day.ago), location: 'Attempted community room', internal_notes: 'Attempted preparation' }
      2.times do
        post schedule_trainers_training_session_path(session), params: attempted
        assert_response :unprocessable_content
        assert_input_value '#schedule_scheduled_for', attempted[:scheduled_for]
        assert_input_value '#schedule_location', attempted[:location]
        assert_select '#schedule_internal_notes', text: attempted[:internal_notes]
        assert session.reload.status_requested?
      end
      agreed = 2.days.from_now
      post schedule_trainers_training_session_path(session), params: attempted.merge(**appointment_params(:scheduled_for, agreed), location: '', internal_notes: '', status: 'completed', constituent_summary: 'Forged summary')

      assert_response :see_other
      assert session.reload.status_scheduled?
      assert_equal '', session.location
      assert_equal '', session.internal_notes
      assert_nil session.constituent_summary
    end

    test 'requested cancellation records the named initiator and preserves private preparation' do
      session = new_session(:requested, internal_notes: 'Private scheduling history')
      assert_difference "Event.where(action: 'training_cancelled').count", 1 do
        post cancel_trainers_training_session_path(session), params: { cancellation_reason: 'Constituent requested cancellation', cancellation_initiator: 'constituent' }
      end

      assert_response :see_other
      assert session.reload.status_cancelled?
      assert session.cancellation_initiator_constituent?
      assert_equal 'Private scheduling history', session.internal_notes
      assert_equal @trainer.id, session.application.reload.assigned_trainer_id
      event = Event.find_by!(action: 'training_cancelled', auditable: session)
      assert_equal @trainer.id, event.user_id
      assert_equal 'constituent', event.metadata['cancellation_initiator']
      assert_not_includes event.metadata.to_json, session.cancellation_reason
    end

    test 'invalid cancellation preserves its reason and initiator for retry' do
      post cancel_trainers_training_session_path(@session), params: { cancellation_reason: '', cancellation_initiator: 'program' }
      assert_response :unprocessable_content
      assert_select '#cancel_cancellation_reason[aria-invalid=true]', text: ''
      assert_select '#cancel-errors a[href="#cancel_cancellation_reason"]'
      assert_select '#cancel_cancellation_initiator option[value=program][selected]'
      assert @session.reload.status_scheduled?

      post cancel_trainers_training_session_path(@session), params: { cancellation_reason: 'Program unavailable', cancellation_initiator: 'program' }
      assert_response :see_other
      assert @session.reload.cancellation_initiator_program?
    end

    test 'missing cancellation initiator and reschedule reason point the error summary to their controls' do
      post cancel_trainers_training_session_path(@session), params: { cancellation_reason: 'Participant requested cancellation', cancellation_initiator: '' }
      assert_response :unprocessable_content
      assert_select '#cancel_cancellation_initiator[aria-invalid=true]'
      assert_select '#cancel-errors a[href="#cancel_cancellation_initiator"]'
      assert_select '#cancel_cancellation_reason', text: 'Participant requested cancellation'
      assert @session.reload.status_scheduled?

      post reschedule_trainers_training_session_path(@session), params: { **appointment_params(:scheduled_for, 3.days.from_now), location: 'Attempted room', reschedule_reason: '' }
      assert_response :unprocessable_content
      assert_select '#reschedule_reschedule_reason[aria-invalid=true]'
      assert_select '#reschedule-errors a[href="#reschedule_reschedule_reason"]'
      assert_input_value '#reschedule_location', 'Attempted room'
      assert @session.reload.status_scheduled?

      post reschedule_trainers_training_session_path(@session), params: { **appointment_params(:scheduled_for, @session.scheduled_for), reschedule_reason: 'Same agreement submitted again' }
      assert_response :unprocessable_content
      assert_select '#reschedule_scheduled_for[aria-invalid=true]'
      assert_select '#reschedule-errors a[href="#reschedule_scheduled_for"]'
    end

    test 'new outcome validation uses the trainers supported viewer language' do
      @trainer.update!(locale: 'es')
      post no_show_trainers_training_session_path(@session), params: { no_show_notes: 'Demasiado pronto' }

      assert_response :unprocessable_content
      assert_includes response.body, 'Registre una ausencia solo después de la hora programada de la cita.'
      assert @session.reload.status_scheduled?
    end

    test 'passed appointments offer no-show and closing while an early no-show and stale terminal rewrite fail' do
      post no_show_trainers_training_session_path(@session), params: { no_show_notes: 'Too early' }
      assert_response :unprocessable_content
      assert @session.reload.status_scheduled?

      travel_to 2.days.from_now do
        sign_in_for_controller_test(@trainer, bypass_mfa_enrollment: true)
        get trainers_training_session_path(@session)
        assert_select 'details summary', text: 'Record no-show'
        assert_select 'details summary', text: 'Reschedule at constituent request'
        post no_show_trainers_training_session_path(@session), params: { no_show_notes: '' }
        assert_response :unprocessable_content
        assert_select '#no_show_no_show_notes', text: ''
        post no_show_trainers_training_session_path(@session), params: { no_show_notes: 'Private absence reason' }
        assert_response :see_other
      end
      assert @session.reload.status_no_show?
      assert_equal 'Private preparation retained', @session.internal_notes
      assert_no_difference 'Event.count' do
        post complete_trainers_training_session_path(@session), params: completion_params
      end
      assert_response :unprocessable_content
      assert @session.reload.status_no_show?
    end

    test 'rescheduling requires a different future agreed date and retains rejected submitted state' do
      attempted = { **appointment_params(:scheduled_for, @session.scheduled_for), location: 'Attempted new location', reschedule_reason: 'Constituent requested a change' }
      attempted[:scheduled_for] = ''
      2.times do
        post reschedule_trainers_training_session_path(@session), params: attempted
        assert_response :unprocessable_content
        assert_input_value '#reschedule_scheduled_for', ''
        assert_input_value '#reschedule_location', attempted[:location]
        assert_select '#reschedule_reschedule_reason', text: attempted[:reschedule_reason]
      end
      post reschedule_trainers_training_session_path(@session), params: attempted.merge(**appointment_params(:scheduled_for, 3.days.from_now), location: '')
      assert_response :see_other
      assert_equal '', @session.reload.location
      assert_equal 'Private preparation retained', @session.internal_notes
      assert_equal attempted[:reschedule_reason], @session.reschedule_reason
    end

    test 'additional appointments start only from the current latest completed outcome and preserve invalid fields' do
      assert_no_difference 'TrainingSession.count' do
        post schedule_additional_trainers_training_session_path(@session), params: appointment_params(:scheduled_for, 2.days.from_now)
      end
      assert_response :unprocessable_content
      report = new_session(:completed)
      get trainers_training_session_path(report)
      assert_select '#schedule_additional_scheduled_for[value]', count: 0
      attempted = { scheduled_for: '', location: 'Follow-on location', internal_notes: 'Follow-on private notes' }
      2.times do
        post schedule_additional_trainers_training_session_path(report), params: attempted
        assert_response :unprocessable_content
        assert_input_value '#schedule_additional_scheduled_for', ''
        assert_input_value '#schedule_additional_location', attempted[:location]
        assert_select '#schedule_additional_internal_notes', text: attempted[:internal_notes]
      end
      assert_difference 'TrainingSession.count', 1 do
        post schedule_additional_trainers_training_session_path(report), params: attempted.merge(**appointment_params(:scheduled_for, 3.days.from_now), internal_notes: '')
      end
      created = report.application.training_sessions.assigned_or_scheduled.sole
      assert_redirected_to trainers_training_session_path(created, anchor: 'training-confirmation')
      assert_equal '', created.internal_notes
      assert report.reload.status_completed?
      assert_no_difference ['TrainingSession.count', 'Event.count'] do
        post schedule_additional_trainers_training_session_path(report), params: appointment_params(:scheduled_for, 4.days.from_now)
      end
      assert_response :unprocessable_content
    end

    test 'a stale form overtaken by removal is denied after locked recheck without rendering contact details' do
      constructor = ::TrainingSessions::CompleteService.method(:new)
      remove_before_service = lambda do |*arguments|
        assert_predicate Applications::TrainerAssignment.unassign(@application, actor: @admin), :success?
        constructor.call(*arguments)
      end

      ::TrainingSessions::CompleteService.stub(:new, remove_before_service) do
        post complete_trainers_training_session_path(@session), params: completion_params
      end

      assert_redirected_to trainers_training_sessions_path
      assert_not_includes response.body, @application.user.email
      assert @session.reload.status_cancelled?
      assert_nil @session.constituent_summary
      assert_nil @application.reload.assigned_trainer_id
      assert_not Event.exists?(action: 'training_completed', auditable: @session)
    end

    test 'named routes reject another trainers session without changing either application' do
      before = @other_session.attributes
      assert_no_difference ['TrainingSession.count', 'Event.count'] do
        get equipment_choices_trainers_training_session_path(@other_session), params: { completed_at: completion_params[:completed_at] }
        assert_response :not_found
        post complete_trainers_training_session_path(@other_session), params: completion_params
        assert_response :not_found
        post cancel_trainers_training_session_path(@other_session), params: { cancellation_reason: 'Forged cancellation' }
        assert_response :not_found
      end
      assert_equal before, @other_session.reload.attributes
      assert @session.reload.status_scheduled?
    end

    test 'filtered lists preserve trainer isolation while admins can select a trainer' do
      completed = new_session(:completed, duration_hours: 2.5)
      get trainers_training_sessions_path(status: 'scheduled', scope: 'all', trainer_id: @other_trainer.id)
      assert_response :success
      assert_equal [@session.id], assigns(:training_sessions).pluck(:id)
      assert_equal 'mine', assigns(:current_scope)
      assert_nil assigns(:trainer_filter)

      get completed_trainers_training_sessions_path
      assert_response :success
      assert_equal [completed.id], assigns(:training_sessions).pluck(:id)
      assert_includes response.body, 'Duration: 2.5 hours'

      sign_in_for_controller_test(@admin, bypass_mfa_enrollment: true)
      get filtered_trainers_training_sessions_path(scope: 'all', status: 'scheduled')
      assert_response :success
      assert_includes assigns(:training_sessions).pluck(:id), @session.id
      assert_includes assigns(:training_sessions).pluck(:id), @other_session.id
      get filtered_trainers_training_sessions_path(scope: 'all', trainer_id: @trainer.id)
      assert_response :success
      assert_equal [@session.id, completed.id].sort, assigns(:training_sessions).pluck(:id).sort
      assert_equal @trainer.id, assigns(:trainer_filter).id
    end

    test 'status filters identify the selected filter as current without describing it as a page' do
      { nil => 'All', 'requested' => 'Needs Scheduling', 'scheduled' => 'Scheduled', 'completed' => 'Completed',
        'needs_followup' => 'Needs Follow-up', 'cancelled' => 'Needs Follow-up', 'no_show' => 'Needs Follow-up' }.each do |status, label|
        get trainers_training_sessions_path(status: status)

        assert_response :success
        assert_select '[role=group][aria-labelledby=training-status-filter-label]', count: 1 do
          assert_select 'a[aria-current=true]', text: label, count: 1
          assert_select 'a[aria-current=page]', count: 0
        end
      end
    end

    test 'follow-up lists exclude removed coverage and older outcomes superseded by an open session' do
      eligible = new_session(:cancelled)
      removed = new_session(:no_show)
      assert_predicate Applications::TrainerAssignment.unassign(removed.application, actor: @admin), :success?
      superseded = new_session(:cancelled)
      create(:training_session, :scheduled, application: superseded.application, trainer: @trainer)

      get needs_followup_trainers_training_sessions_path

      assert_response :success
      assert_equal [eligible.id], assigns(:training_sessions).pluck(:id)
      assert_not_includes assigns(:training_sessions), removed
      assert_not_includes assigns(:training_sessions), superseded
    end

    test 'all sessions distinguish historical outcomes from the latest follow-up' do
      previous = new_session(:cancelled)
      latest = create(:training_session, :no_show, application: previous.application, trainer: @trainer)
      get trainers_training_sessions_path

      assert_response :success
      assert_select 'a[href=?]', trainers_training_session_path(previous, scope: 'mine'), text: 'View training session'
      assert_select 'a[href=?]', trainers_training_session_path(latest, scope: 'mine', anchor: 'session-actions'), text: 'View follow-up options'
      get trainers_training_session_path(previous)
      assert_select '#follow_up_scheduled_for', count: 0
      get trainers_training_session_path(latest)
      assert_select '#follow_up_scheduled_for'
    end

    test 'only eligible staff can be credited and the assigned trainer keeps the session' do
      path = complete_trainers_training_session_path(@session)
      colleague = create(:admin, first_name: @admin.first_name, last_name: @admin.last_name)
      get trainers_training_session_path(@session)
      [@admin, colleague].each do |person|
        assert_select "#complete_provider_id option[value='#{person.id}']", text: "#{person.full_name} (Administrator) (#{person.id})"
      end
      [@trainer, @application.user].each { |person| assert_select "#complete_provider_id option[value='#{person.id}']", count: 0 }

      post path, params: completion_params.except(:provider_choice)
      assert_response :unprocessable_content
      assert_select '#complete-errors a[href="#complete_provider_choice"]'
      attempted = completion_params.merge(provider_choice: 'other', provider_id: @application.user.id)
      post path, params: attempted
      assert_response :unprocessable_content
      assert_select '#complete-errors a[href="#complete_provider_id"]'
      assert_select '#complete_provider_choice_other[checked]'
      assert_select '#complete_provider_id[required]:not([disabled])'
      assert_predicate @session.reload, :status_scheduled?

      post path, params: attempted.merge(provider_id: "#{@admin.id}x")
      assert_response :unprocessable_content
      assert_select '#complete-errors a[href="#complete_provider_id"]'

      post path, params: attempted.merge(provider_id: @admin.id)
      assert_response :see_other
      assert_equal @admin, @session.reload.provider
      assert_equal @trainer, @session.trainer
      assert_equal @trainer, @application.reload.assigned_trainer
      event = Event.find_by!(auditable: @session, action: 'training_completed')
      assert_equal @trainer, event.user
      assert_equal @admin.id, event.metadata['provider_id']
      follow_redirect!
      assert_select '#session-heading ~ dl dd', text: @admin.full_name
      assert_select '#schedule_additional_scheduled_for'
    end

    test 'ICC credits the actual provider without revealing or reusing their other trips' do
      travel_to Time.zone.local(2026, 12, 11, 15) do
        reset!
        sign_in_for_controller_test(@trainer, bypass_mfa_enrollment: true)
        start_icanconnect!
        application = approved_deafblind_application(assigned_trainer: @trainer)
        session = create(:training_session, :scheduled, application:, trainer: @trainer, funding_source: 'icanconnect', created_at: 4.hours.ago)
        TrainerBillingTerm.create!(trainer: @admin, effective_on: 3.days.ago.to_date, billing_method: 'hourly_with_mileage', labor_rate: '90')
        TrainerBillingTerm.create!(trainer: @trainer, effective_on: 3.days.ago.to_date, billing_method: 'inclusive_hourly', labor_rate: '50')
        MileageRate.create!(effective_on: 3.days.ago.to_date, dollars_per_mile: '0.725')
        trip = TrainingTrip.create!(trainer: @admin, service_date: Date.current, origin: 'Private', destination: 'Office',
                                    mileage: 4, mileage_rate: '0.725')
        visit = { provider_choice: 'other', provider_id: @admin.id,
                  actual_started_at: Date.current.iso8601, start_time: '1:00', start_period: 'PM',
                  completed_at: Date.current.iso8601, appointment_time: '2:30', appointment_period: 'PM' }
        get equipment_choices_trainers_training_session_path(session), params: visit
        assert_equal({ 'mileage' => true, 'travel_time' => false, 'trips' => [] }, response.parsed_body.fetch('travel'))
        path = complete_trainers_training_session_path(session)
        report = completion_params.merge(visit)
        post path, params: report.merge(trip_choice: trip.id)
        assert_response :unprocessable_content
        assert_predicate session.reload, :status_scheduled?
        assert_not_includes response.body, 'Private → Office'

        post path, params: report.merge(trip_choice: 'new', trip_origin: 'Office', trip_destination: 'Library', trip_mileage: '10')
        assert_response :see_other
        assert_equal @admin, session.reload.provider
        assert_equal @admin, session.training_trip.trainer
        assert_equal BigDecimal('135'), session.actual_service_cost
        assert_equal BigDecimal('7.25'), session.training_trip.mileage_cost
        assert Icanconnect::FilingWriter.separate_admin_required?(session, actor: @admin)
      end
    end

    test 'ICC visit captures actual times and snapshots the terms and mileage policy for that date' do
      travel_to Time.zone.local(2026, 12, 11, 15) do
        reset!
        sign_in_for_controller_test(@trainer, bypass_mfa_enrollment: true)
        start_icanconnect!
        application = approved_deafblind_application(assigned_trainer: @trainer)
        session = create(:training_session, :scheduled, application:, trainer: @trainer, funding_source: 'icanconnect',
                                                        created_at: 4.hours.ago, scheduled_for: 30.minutes.from_now, planned_minutes: 90)
        term = TrainerBillingTerm.create!(trainer: @trainer, effective_on: Date.yesterday, billing_method: 'hourly_with_mileage',
                                          labor_rate: '91.40', travel_hourly_rate: '28')
        TrainerBillingTerm.create!(trainer: @trainer, effective_on: Date.tomorrow, billing_method: 'fixed_visit', labor_rate: '500')
        MileageRate.create!(effective_on: Date.yesterday, dollars_per_mile: '0.725')
        MileageRate.create!(effective_on: Date.tomorrow, dollars_per_mile: '0.950')
        path = complete_trainers_training_session_path(session)

        get trainers_training_session_path(session)
        assert_input_value '#complete_actual_started_at', '2026-12-11'
        assert_input_value '#complete_start_time', '3:30'
        assert_select '#complete_start_period_pm[checked]'
        assert_input_value '#complete_completed_at', '2026-12-11'
        assert_input_value '#complete_appointment_time', '5:00'
        assert_select '#complete_appointment_period_pm[checked]'
        assert_select '#complete_duration_hours', count: 0
        assert_select 'fieldset[aria-describedby=training-used-equipment-help]', count: 0
        assert_no_match(/91\.40|0\.725/, response.body)
        attempted = completion_params.merge(actual_started_at: '2026-12-11', start_time: '1:00', start_period: 'PM',
                                            completed_at: '2026-12-11', appointment_time: '2:30', appointment_period: 'PM',
                                            trip_choice: 'new', trip_origin: 'Office', trip_destination: 'Library',
                                            trip_mileage: '21.5', trip_hours: '0.75', hourly_rate: '999')
        assert_no_difference 'TrainingTrip.count' do
          post path, params: attempted.merge(constituent_summary: '')
        end
        assert_response :unprocessable_content
        assert_input_value '#complete_actual_started_at', attempted[:actual_started_at]
        assert_input_value '#complete_trip_mileage', '21.5'

        assert_difference 'TrainingTrip.count' do
          post path, params: attempted
        end
        assert_redirected_to trainers_training_session_path(session, anchor: 'training-confirmation')
        assert_equal BigDecimal('137.10'), session.reload.actual_service_cost
        trip = session.training_trip
        assert_equal BigDecimal('15.59'), trip.mileage_cost
        assert_equal 21, trip.travel_time_cost
        term.update!(labor_rate: '105')
        assert_equal BigDecimal('137.10'), session.reload.actual_service_cost

        other = approved_deafblind_application(assigned_trainer: @trainer)
        next_session = create(:training_session, :scheduled, application: other, trainer: @trainer, funding_source: 'icanconnect', created_at: 4.hours.ago)
        assert_no_difference 'TrainingTrip.count' do
          post complete_trainers_training_session_path(next_session), params: attempted.merge(trip_choice: trip.id)
        end
        assert_redirected_to trainers_training_session_path(next_session, anchor: 'training-confirmation')
        assert_equal [session.id, next_session.id].sort, trip.training_sessions.ids.sort
      end
    end

    test 'ICC trip validation links translated errors to the relevant controls and retains the report' do
      travel_to Time.zone.local(2026, 12, 11, 15) do
        reset!
        @trainer.update!(locale: 'es')
        sign_in_for_controller_test(@trainer, bypass_mfa_enrollment: true)
        start_icanconnect!
        application = approved_deafblind_application(assigned_trainer: @trainer)
        session = create(:training_session, :scheduled, application:, trainer: @trainer, funding_source: 'icanconnect', created_at: 4.hours.ago)
        TrainerBillingTerm.create!(trainer: @trainer, effective_on: Date.yesterday, billing_method: 'hourly_with_mileage', labor_rate: 100)
        report = completion_params.merge(actual_started_at: '2026-12-11', start_time: '1:00', start_period: 'PM',
                                         completed_at: '2026-12-11', appointment_time: '2:30', appointment_period: 'PM',
                                         trip_choice: 'new', trip_origin: '', trip_destination: 'Biblioteca')
        assert_no_difference 'TrainingTrip.count' do
          post complete_trainers_training_session_path(session), params: report
        end

        assert_response :unprocessable_content
        assert_select '#complete-errors a[href="#complete_trip_origin"]', text: /Origen del viaje/
        assert_select '#complete_trip_origin[required][aria-required="true"][aria-invalid="true"][aria-describedby="complete-trip-origin-error"]'
        assert_select '#complete-trip-mileage-error', text: /Millas de trabajo son obligatorias para un viaje nuevo/
        assert_input_value '#complete_trip_destination', 'Biblioteca'
        assert_select '#complete_constituent_summary', text: report[:constituent_summary]

        post complete_trainers_training_session_path(session), params: report.merge(trip_choice: TrainingTrip.maximum(:id).to_i + 1)
        assert_response :unprocessable_content
        assert_select '#complete-errors a[href="#complete_trip_choice"]', text: /ya no está disponible/
        assert_select '#complete_trip_choice[aria-invalid="true"]'
      end
    end

    test 'ICC duration preview and saved report agree across Eastern daylight saving time' do
      travel_to Time.zone.local(2026, 3, 8, 12) do
        reset!
        sign_in_for_controller_test(@trainer, bypass_mfa_enrollment: true)
        start_icanconnect!
        application = approved_deafblind_application(assigned_trainer: @trainer)
        session = create(:training_session, :scheduled, application:, trainer: @trainer, funding_source: 'icanconnect',
                                                        created_at: Time.zone.local(2026, 3, 8))
        times = { actual_started_at: '2026-03-08', start_time: '1:30', start_period: 'AM',
                  completed_at: '2026-03-08', appointment_time: '3:30', appointment_period: 'AM', provider_choice: 'self' }
        get equipment_choices_trainers_training_session_path(session), params: times
        assert_response :success
        assert_equal 'Training time: 1 hour', response.parsed_body.fetch('duration')

        post complete_trainers_training_session_path(session), params: completion_params.merge(times)
        assert_redirected_to trainers_training_session_path(session, anchor: 'training-confirmation')
        assert_equal 1, session.reload.duration_hours
      end
    end

    test 'a fixed-fee ICC visit hides travel and rejects a submitted trip' do
      travel_to Time.zone.local(2026, 12, 11, 15) do
        reset!
        sign_in_for_controller_test(@trainer, bypass_mfa_enrollment: true)
        start_icanconnect!
        application = approved_deafblind_application(assigned_trainer: @trainer)
        session = create(:training_session, :scheduled, application:, trainer: @trainer, funding_source: 'icanconnect', created_at: 4.hours.ago)
        TrainerBillingTerm.create!(trainer: @trainer, effective_on: Date.yesterday, billing_method: 'fixed_visit', labor_rate: '125.50')
        get equipment_choices_trainers_training_session_path(session), params: { completed_at: '2026-12-11', appointment_time: '2:30', appointment_period: 'PM', provider_choice: 'self' }
        assert_equal({ 'mileage' => false, 'travel_time' => false, 'trips' => [] }, response.parsed_body.fetch('travel'))

        report = completion_params.merge(actual_started_at: '2026-12-11', start_time: '1:00', start_period: 'PM',
                                         completed_at: '2026-12-11', appointment_time: '2:30', appointment_period: 'PM')
        assert_no_difference 'TrainingTrip.count' do
          post complete_trainers_training_session_path(session), params: report.merge(trip_choice: 'new', trip_mileage: '8')
        end
        assert_response :unprocessable_content
        assert_select 'fieldset[data-training-visit-target="travel"][hidden][disabled]'

        post complete_trainers_training_session_path(session), params: report
        assert_redirected_to trainers_training_session_path(session, anchor: 'training-confirmation')
        assert_equal BigDecimal('125.50'), session.reload.actual_service_cost
        assert_equal BigDecimal('1.5'), session.duration_hours
        assert_nil session.mileage
      end
    end

    private

    def new_session(status, **attributes)
      application = create(:application, :approved, :with_all_proofs, application_date: Date.current, assigned_trainer: @trainer)
      create(:training_session, status, application: application, trainer: @trainer, **attributes)
    end

    def appointment_params(field, time)
      { field => time.to_date.iso8601, appointment_time: time.strftime('%-I:%M'), appointment_period: time.strftime('%p') }
    end

    def completion_params
      { **appointment_params(:completed_at, 1.hour.ago), provider_choice: 'self', product_trained_on_id: @product.id.to_s,
                                                         duration_hours: '1.25', constituent_summary: 'Shared practice and next steps', summary_locale: 'es',
                                                         internal_notes: 'Private report observations' }
    end

    def assert_input_value(selector, expected)
      assert_select selector do |nodes|
        assert_equal expected.to_s, nodes.sole['value'].to_s
      end
    end

    def assert_select_value(selector, expected)
      assert_select selector do |nodes|
        selected = nodes.sole.css('option[selected]').first || nodes.sole.css('option').first
        assert_equal expected.to_s, selected['value'].to_s
      end
    end

    def assert_completion_values(values)
      %i[completed_at duration_hours].each { |field| assert_input_value "#complete_#{field}", values[field] }
      %i[internal_notes constituent_summary].each { |field| assert_select "#complete_#{field}", text: values[field] }
      %i[product_trained_on_id summary_locale].each do |field|
        assert_select_value "#complete_#{field}", values[field].to_s
      end
    end
  end
end
