# frozen_string_literal: true

require 'application_system_test_case'

module Evaluators
  class EvaluationLifecycleTest < ApplicationSystemTestCase
    include EvaluatorSystemAssertions
    include EvaluationSystemTestSetup

    test 'Spanish scheduling focuses the invalid time and accepts a corrected time and period' do
      @evaluator.update!(locale: 'es')
      @evaluation.update!(status: :requested, evaluation_date: nil)
      visit evaluators_evaluation_path(@evaluation, scope: 'mine', status: 'requested')
      day = Date.new(Date.current.year + 1, 3, 7).next_occurring(:sunday)
      within '#schedule-evaluation-form' do
        find_field(type: 'date').set(day.iso8601)
        assert_unchecked_field 'AM'
        assert_unchecked_field 'PM'
        fill_in 'evaluation[appointment_time]', with: '2:30'
        page.driver.browser.keyboard.type(:tab)
        assert_selector '#schedule_evaluation_appointment_period_am:focus'
        page.driver.browser.keyboard.type(:space)
        assert_checked_field 'AM'
        fill_in 'Lugar', with: 'Biblioteca'
        click_button 'Programar evaluación'
      end

      assert_selector '#schedule-errors a', text: /se adelanta el reloj/
      take_screenshot('evaluator-clock-change-es', html: true, full: true)
      find('#schedule-errors a').click
      assert_selector '#schedule_evaluation_appointment_time:focus'
      within '#schedule-evaluation-form' do
        assert_checked_field 'AM'
        assert_field 'Lugar', with: 'Biblioteca'
        fill_in 'evaluation[appointment_time]', with: '2:45'
        page.driver.browser.keyboard.type(:tab, :right)
        assert_selector '#schedule_evaluation_appointment_period_pm:checked:focus'
        page.driver.browser.keyboard.type(:tab)
        assert_selector '#schedule_evaluation_location:focus'
        click_button 'Programar evaluación'
      end

      assert_selector '#appointment-confirmation:focus', text: /se programó correctamente.*14:45/m
      assert_equal Time.zone.local(day.year, 3, day.day, 14, 45), @evaluation.reload.evaluation_date
      take_screenshot('evaluator-confirmed-es', html: true, full: true)
    end

    test 'requested evaluation schedules reschedules and completes through recoverable report errors' do
      @evaluation.update!(status: :requested, evaluation_date: nil)
      past_time = 1.hour.ago.strftime('%Y-%m-%dT%H:%M')
      visit evaluators_evaluation_path(@evaluation, scope: 'mine', status: 'requested')
      assert_link 'Back to filtered evaluations', href: evaluators_evaluations_path(scope: 'mine', status: 'requested')
      assert_selector 'label[for="schedule_evaluation_evaluation_date"] .text-danger-600', text: '*'
      assert_selector '#schedule_evaluation_evaluation_date[required]'

      within '#schedule-evaluation-form' do
        fill_appointment(past_time)
        fill_in 'Location', with: ''
        fill_in 'Scheduling notes (optional)', with: 'Call the contact person before arrival'
        click_button 'Schedule evaluation'
      end

      assert_text 'Failed to schedule evaluation:'
      assert_single_action_error('schedule-errors')
      within '#schedule-evaluation-form' do
        assert_appointment(past_time)
        assert_field 'Location', with: ''
        assert_field 'Scheduling notes (optional)', with: 'Call the contact person before arrival'
      end
      take_screenshot('evaluator-schedule-restored', html: true, full: true)

      future_time = 3.days.from_now.strftime('%Y-%m-%dT%H:%M')
      within '#schedule-evaluation-form' do
        fill_appointment(future_time)
        fill_in 'Location', with: 'Library'
        fill_in 'Scheduling notes (optional)', with: 'Confirmed directly with the contact person'
        click_button 'Schedule evaluation'
      end

      assert_selector '#appointment-confirmation:focus', text: 'Evaluation scheduled successfully.'
      assert_selector '#appointment-confirmation', text: @evaluation.constituent.full_name
      take_screenshot('evaluator-schedule-confirmation', html: true, full: true)
      assert_equal 'scheduled', @evaluation.reload.status
      within '#reschedule-evaluation-form' do
        fill_appointment(past_time)
        fill_in 'Location', with: ''
        fill_in 'Reason for Rescheduling', with: 'A different time is needed'
        click_button 'Reschedule Evaluation'
      end

      assert_text 'Failed to reschedule evaluation:'
      assert_single_action_error('reschedule-errors')
      within '#reschedule-evaluation-form' do
        assert_appointment(past_time)
        assert_field 'Location', with: ''
        assert_field 'Reason for Rescheduling', with: 'A different time is needed'
      end

      within '#reschedule-evaluation-form' do
        fill_appointment(4.days.from_now.strftime('%Y-%m-%dT%H:%M'))
        fill_in 'Location', with: 'Another Library'
        fill_in 'Reason for Rescheduling', with: 'Contact person confirmed the new time'
        click_button 'Reschedule Evaluation'
      end

      assert_text 'Evaluation rescheduled successfully.'
      assert_equal 'Another Library', @evaluation.reload.location
      assert_equal 'Contact person confirmed the new time', @evaluation.reschedule_reason

      original_date = @evaluation.evaluation_date
      appointment_time = 1.day.from_now.strftime('%Y-%m-%dT%H:%M')
      visit evaluators_evaluation_path(@evaluation)

      within '#complete-evaluation-form' do
        fill_appointment(appointment_time)
        fill_in 'Location', with: 'Retry Library'
        fill_in 'Other Attendees', with: 'Interpreter, Family friend'
        fill_in 'Internal report notes', with: 'Detailed report observations'
        replace_product_selection('products_tried_inputs', @product)
        choose 'Equipment outside the MAT catalog'
        fill_in 'Recommendations for the applicant or guardian', with: 'Non-catalog recommendation retained during retry.'
        click_button 'Submit completed report'
      end

      2.times do |attempt|
        assert_text 'Failed to submit evaluation:'
        assert_single_action_error('submit-report-errors')
        within '#complete-evaluation-form' do
          assert_appointment(appointment_time)
          assert_field 'Location', with: 'Retry Library'
          assert_field 'Other Attendees', with: 'Interpreter, Family friend'
          assert_field 'Internal report notes', with: 'Detailed report observations'
          assert_selector "input#trial-#{@product.id}:checked"
          assert_no_selector "input[name='evaluation[recommended_product_ids][]']:checked"
          click_button 'Submit completed report' if attempt.zero?
        end
      end
      take_screenshot('evaluator-report-restored', html: true, full: true)
      assert_equal 'scheduled', @evaluation.reload.status

      corrected_time = 2.hours.ago.strftime('%Y-%m-%dT%H:%M')
      within '#complete-evaluation-form' do
        fill_appointment(corrected_time)
        fill_in 'Location', with: 'Corrected Library'
        fill_in 'Other Attendees', with: ''
        fill_in 'Internal report notes', with: 'Corrected report observations'
        replace_product_selection('products_tried_inputs', @replacement_product)
        replace_product_selection('recommended_product_ids', @replacement_product)
        choose 'Ship to the constituent'
      end
      within '#complete-evaluation-form' do
        click_button 'Submit completed report'
      end

      assert_text 'Evaluation submitted successfully.'
      assert_text 'Appointment completed'
      assert_text 'Report submitted'
      assert_text 'Internal report notes'
      assert_no_selector '#complete-evaluation-form'
      assert_equal 'completed', @evaluation.reload.status
      assert_equal original_date, @evaluation.evaluation_date
      assert_equal 'Corrected report observations', @evaluation.notes
      assert_equal [], @evaluation.attendees
      assert_equal [@replacement_product.id], @evaluation.recommended_product_ids
      assert_equal({ @replacement_product.id.to_s => { 'selected' => '1' } }, @evaluation.products_tried_inputs)
      assert_equal Time.zone.parse(corrected_time), @evaluation.appointment_completed_at
      take_screenshot('evaluator-report-completed', html: true, full: true)
    end
  end
end
