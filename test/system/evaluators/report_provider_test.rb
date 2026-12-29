# frozen_string_literal: true

require 'application_system_test_case'

module Evaluators
  class ReportProviderTest < ApplicationSystemTestCase
    include EvaluatorSystemAssertions

    test 'assigned administrator records a requested evaluation for someone else through validation retry' do
      admin = create(:admin)
      provider = create(:evaluator, first_name: 'Jordan', last_name: 'Lee')
      product = create(:product, name: 'Consultation Device')
      replacement = create(:product, name: 'Corrected Consultation Device')
      evaluation = create(:evaluation, evaluator: admin, status: :requested, evaluation_date: nil, location: nil)
      system_test_sign_in(admin, bypass_mfa_enrollment: true)
      visit evaluators_evaluation_path(evaluation)
      assert_selector '#schedule-evaluation-form'
      assert_selector '#complete-evaluation-form'
      take_screenshot('evaluation-provider-requested', html: true, full: true)

      invalid_time = 1.day.from_now.strftime('%Y-%m-%dT%H:%M')
      within '#complete-evaluation-form' do
        select 'Jordan Lee (Evaluator)', from: 'Evaluator’s name'
        fill_appointment(invalid_time)
        fill_in 'Internal report notes', with: 'Recommendations supplied in the evaluator.'
        replace_product_selection('products_tried_inputs')
        replace_product_selection('recommended_product_ids', product)
        choose 'Ship to the constituent'
        assert_selector '#complete_evaluation_location:not([required])[aria-required="false"]'
        click_button 'Submit completed report'
      end

      assert_single_action_error('submit-report-errors')
      within '#complete-evaluation-form' do
        assert_field 'complete_evaluation_provider_id', with: provider.id.to_s
        assert_appointment(invalid_time)
        assert_field 'Internal report notes', with: 'Recommendations supplied in the evaluator.'
        assert_selector "input[name='evaluation[recommended_product_ids][]'][value='#{product.id}']:checked"
        assert_no_selector "input[name^='evaluation[products_tried_inputs]'][type='checkbox']:checked"
        click_button 'Submit completed report'
      end
      assert_single_action_error('submit-report-errors')
      assert_equal 'requested', evaluation.reload.status
      page.current_window.resize_to(390, 844)
      take_screenshot('evaluation-provider-restored-mobile', html: true, full: true)
      page.current_window.resize_to(1200, 800)

      actual_time = 2.days.ago.strftime('%Y-%m-%dT%H:%M')
      within '#complete-evaluation-form' do
        choose 'Equipment outside the MAT catalog'
        assert_selector '#complete_evaluation_recommendation_notes[required][aria-required="true"]'
        fill_in 'Recommendations for the applicant or guardian', with: 'Restored consultation context for an external model.'
        assert_field 'Recommendations for the applicant or guardian', with: 'Restored consultation context for an external model.'
        replace_product_selection('recommended_product_ids', product)
        choose 'Ship to the constituent'
        assert_selector '#complete_evaluation_recommendation_notes:not([required])[aria-required="false"]'
        fill_in 'Recommendations for the applicant or guardian', with: ''
        replace_product_selection('products_tried_inputs', product)
        assert_selector "#trial-#{product.id}:checked"
        replace_product_selection('products_tried_inputs')
        fill_in 'Other Attendees', with: 'Specialist consultation interpreter'
        fill_in 'Other Attendees', with: ''
        fill_appointment(actual_time)
        fill_in 'Internal report notes', with: 'Corrected written recommendation from the evaluator.'
        replace_product_selection('recommended_product_ids', replacement)
        choose 'Ship to the constituent'
      end
      take_screenshot('evaluation-provider-corrected-inputs', html: true, full: true)
      within '#complete-evaluation-form' do
        click_button 'Submit completed report'
      end

      assert_text 'Evaluation submitted successfully.'
      assert_text 'Evaluation by'
      assert_text provider.full_name
      assert_no_selector '#complete-evaluation-form'
      assert_equal 'completed', evaluation.reload.status
      assert_nil evaluation.evaluation_date
      assert_equal Time.zone.parse(actual_time), evaluation.appointment_completed_at
      assert evaluation.report_submitted_at.present?
      assert_empty evaluation.products_tried
      assert_empty evaluation.attendees
      assert_equal '', evaluation.recommendation_notes
      assert_equal [replacement.id], evaluation.recommended_product_ids
      assert_equal 'Corrected written recommendation from the evaluator.', evaluation.notes
      assert_equal [replacement.id], evaluation.application.equipment_needs.pluck(:product_id)
      take_screenshot('evaluation-provider-completed', html: true, full: true)
    ensure
      page.current_window.resize_to(1200, 800)
    end

    test 'scheduled administrator can switch the restored provider without weakening direct report requirements' do
      admin = create(:admin)
      provider = create(:evaluator, first_name: 'Jordan', last_name: 'Lee')
      product = create(:product, name: 'Source Switch Device')
      evaluation = create(:evaluation, evaluator: admin, status: :scheduled)
      system_test_sign_in(admin, bypass_mfa_enrollment: true)
      visit evaluators_evaluation_path(evaluation)

      within '#complete-evaluation-form' do
        choose 'Someone else'
        select 'Jordan Lee (Evaluator)', from: 'Evaluator’s name'
        take_screenshot('evaluation-someone-else', html: true, full: true)
        fill_appointment(1.day.from_now.strftime('%Y-%m-%dT%H:%M'))
        fill_in 'Location', with: ''
        fill_in 'Internal report notes', with: 'Jordan tested a captioning device.'
        replace_product_selection('recommended_product_ids', product)
        choose 'Ship to the constituent'
        replace_product_selection('products_tried_inputs')
        click_button 'Submit completed report'
      end
      assert_single_action_error('submit-report-errors')

      within '#complete-evaluation-form' do
        choose 'I did'
        assert_selector '#complete_evaluation_provider_id[disabled]:not([required])', visible: :all
        assert_selector '#complete_evaluation_location[required][aria-required="true"]'
        fill_in 'Location', with: 'Assessment office'
        fill_appointment(1.hour.ago.strftime('%Y-%m-%dT%H:%M'))
        click_button 'Submit completed report'
      end
      assert_single_action_error('submit-report-errors')
      assert_selector '#submit-report-errors', text: "Products tried can't be blank"
      assert_checked_field 'I did'
      take_screenshot('evaluation-provider-direct-restored', html: true, full: true)

      within '#complete-evaluation-form' do
        replace_product_selection('products_tried_inputs', product)
        assert_selector "#trial-#{product.id}:checked"
      end
      take_screenshot('evaluation-provider-direct-trial-selected-full', html: true, full: true)

      within '#complete-evaluation-form' do
        replace_product_selection('products_tried_inputs')
        assert_no_selector "input[name^='evaluation[products_tried_inputs]'][type='checkbox']:checked"
        choose 'Someone else'
        select 'Jordan Lee (Evaluator)', from: 'Evaluator’s name'
        fill_in 'Location', with: ''
        assert_selector '#complete_evaluation_location:not([required])[aria-required="false"]'
        assert_field 'Internal report notes', with: 'Jordan tested a captioning device.'
        click_button 'Submit completed report'
      end
      assert_text 'Evaluation submitted successfully.'
      assert_equal provider, evaluation.reload.provider
      assert_equal admin, evaluation.evaluator
      assert_empty evaluation.products_tried
      assert_equal '', evaluation.location
      take_screenshot('evaluation-provider-outside-completed', html: true, full: true)
    end
  end
end
