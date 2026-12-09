# frozen_string_literal: true

require 'application_system_test_case'

module Evaluators
  class CatalogSelectionTest < ApplicationSystemTestCase
    include EvaluatorSystemAssertions

    test 'assigned evaluator discovers another group and retries a report without losing choices or shipping confirmation' do
      evaluator = create(:evaluator)
      product = create(:product, name: 'Braille Report Device', eligible_disability_groups: ['deafblind'])
      evaluation = create(:evaluation, evaluator: evaluator, status: :scheduled, evaluation_date: 2.days.from_now)
      evaluation.update!(products_tried: [], recommended_product_ids: [])
      system_test_sign_in(evaluator, bypass_mfa_enrollment: true)
      visit evaluators_evaluation_path(evaluation)
      within '#complete-evaluation-form' do
        assert_selector "#trial-#{product.id}-reaction[disabled]", visible: :all
        assert_no_selector "input[name='evaluation[recommended_product_ids][]'][value='#{product.id}']"
        check 'Show all active products'
        find("input[name='evaluation[recommended_product_ids][]'][value='#{product.id}']").check
        find_by_id('report-program-group-deafblind').check
        find("#trial-#{product.id}").check
        select 'Neutral', from: "trial-#{product.id}-reaction"
        fill_in 'Appointment date and time', with: 1.day.from_now.strftime('%Y-%m-%dT%H:%M')
        fill_in 'Location', with: 'Accessible library'
        fill_in 'Report internal notes', with: 'Report observations retained after retry.'
        choose 'Ship to the constituent'
        fill_in 'Care of', with: 'Confirmed household recipient'
        fill_in 'Address 1', with: '456 Confirmed Avenue'
        check 'Use this confirmed address for equipment shipments'
        click_button 'Submit completed report'
      end
      assert_selector '#submit-report-errors'
      within '#complete-evaluation-form' do
        assert_selector '#report-program-group-deafblind:checked'
        assert_no_text '(invalid group)'
        assert_selector "#trial-#{product.id}:checked"
        assert_selector :select, 'Satisfaction with Braille Report Device', selected: 'Neutral'
        assert_field 'Report internal notes', with: 'Report observations retained after retry.'
        assert_checked_field 'Ship to the constituent'
        assert_field 'Address 1', with: '456 Confirmed Avenue'
        assert_checked_field 'Use this confirmed address for equipment shipments'
        assert_selector '#complete_evaluation_shipping_address_1[required]'
      end
      take_screenshot('catalog-groups-trial-shipping-restored', html: true, full: true)
      page.current_window.resize_to(390, 844)
      assert_operator page.evaluate_script('document.documentElement.scrollWidth'), :<=, 390
      take_screenshot('catalog-groups-trial-shipping-restored-narrow', html: true, full: true)
      page.current_window.resize_to(1200, 800)
      within '#complete-evaluation-form' do
        find("#trial-#{product.id}").uncheck
        assert_selector "#trial-#{product.id}-reaction[disabled]", visible: :all
        find("#trial-#{product.id}").check
        assert_selector :select, 'Satisfaction with Braille Report Device', selected: 'Neutral'
        choose 'Route through MAT office'
        assert_text ProgramContact.office_address
        assert_no_field 'Use this confirmed address for equipment shipments'
        choose 'Ship to the constituent'
        assert_field 'Address 1', with: '456 Confirmed Avenue'
        assert_unchecked_field 'Use this confirmed address for equipment shipments'
        assert_no_selector '#complete_evaluation_shipping_address_1[required]'
        check 'Use this confirmed address for equipment shipments'
        fill_in 'Address 1', with: '458 Confirmed Avenue'
        assert_unchecked_field 'Use this confirmed address for equipment shipments'
        assert_no_selector '#complete_evaluation_shipping_address_1[required]'
        take_screenshot('evaluation-edited-address-needs-confirmation', html: true, full: true)
        check 'Use this confirmed address for equipment shipments'
        fill_in 'Appointment date and time', with: 1.hour.ago.strftime('%Y-%m-%dT%H:%M')
        click_button 'Submit completed report'
      end
      assert_text 'Evaluation submitted successfully.'
      assert_equal %w[deaf deafblind], evaluation.application.reload.program_disability_groups
      assert_equal '458 Confirmed Avenue', evaluation.application.shipping_address_1
      assert_equal [product.id], evaluation.reload.recommended_product_ids
      assert_equal 'completed', evaluation.status
      assert_selector '[data-testid="evaluation-shipping-summary"]', text: 'Ship to the constituent'
      take_screenshot('catalog-confirmed-report-completed', html: true, full: true)
    ensure
      page.current_window.resize_to(1200, 800)
    end

    test 'an edited direct address does not need confirmation to submit an evaluation' do
      evaluation, product = visit_shipping_report
      within '#complete-evaluation-form' do
        replace_product_selection('recommended_product_ids', product)
        choose 'Ship to the constituent'
        check 'Use this confirmed address for equipment shipments'
        fill_in 'Address 1', with: ''
        assert_unchecked_field 'Use this confirmed address for equipment shipments'
        click_button 'Submit completed report'
      end

      assert_text 'Evaluation submitted successfully.'
      assert_predicate evaluation.reload, :ship_to_constituent?
      assert_not evaluation.application.reload.shipping_ready?
      assert_nil evaluation.application.shipping_address_1
    end

    test 'office guidance is visible before a selection and the route survives validation' do
      evaluation, product = visit_shipping_report
      within '#complete-evaluation-form' do
        assert_no_selector '#report-shipping-destination'
        replace_product_selection('recommended_product_ids', product)
        within '#report-shipping-destination' do
          assert_selector 'input[type=radio]', count: 2
          assert_text 'All equipment shipments require a signature.'
          assert_no_text ProgramContact.office_address
        end

        choose 'Route through MAT office'
        assert_text ProgramContact.office_address
        assert_no_selector '#complete_evaluation_shipping_address_1'
        take_screenshot('evaluation-shipping-mat-office', html: true, full: true)

        replace_product_selection('recommended_product_ids')
        assert_no_selector '#report-shipping-destination'
        replace_product_selection('recommended_product_ids', product)
        assert_checked_field 'Route through MAT office'
        fill_in 'Appointment date and time', with: 1.day.from_now.strftime('%Y-%m-%dT%H:%M')
        click_button 'Submit completed report'
      end

      assert_single_action_error('submit-report-errors')
      assert_checked_field 'Route through MAT office'
      assert_text ProgramContact.office_address
      take_screenshot('evaluation-shipping-mat-office-retry', html: true, full: true)
      assert_nil evaluation.reload.shipping_destination
    end

    test 'catalog report can be sent to the MAT office without confirming a home address' do
      evaluation, product = visit_shipping_report
      within '#complete-evaluation-form' do
        replace_product_selection('recommended_product_ids', product)
        choose 'Route through MAT office'
        click_button 'Submit completed report'
      end

      assert_text 'Evaluation submitted successfully.'
      assert_selector '[data-testid="evaluation-shipping-summary"]', text: ProgramContact.office_address
      assert_predicate evaluation.reload, :ship_to_mat_office?
      assert_equal ProgramContact.office_shipping_snapshot, evaluation.application.reload.shipping_snapshot
      take_screenshot('evaluation-shipping-mat-office-completed', html: true, full: true)

      system_test_sign_in(create(:admin), bypass_mfa_enrollment: true)
      install_stimulus_error_reporting
      visit edit_admin_application_equipment_needs_path(evaluation.application)
      assert_text 'Shipping destination · MAT office'
      assert_no_field 'Ship to'
      take_screenshot('purchasing-inherited-mat-destination', html: true, full: true)
    end

    private

    def visit_shipping_report
      evaluator = create(:evaluator)
      product = create(:product, name: 'Equipment Shipping Report Device')
      evaluation = create(:evaluation, evaluator: evaluator, status: :scheduled)
      evaluation.update!(products_tried: [], recommended_product_ids: [])
      system_test_sign_in(evaluator, bypass_mfa_enrollment: true)
      visit evaluators_evaluation_path(evaluation)
      within '#complete-evaluation-form' do
        replace_product_selection('products_tried_inputs', product)
        fill_in 'Appointment date and time', with: 1.hour.ago.strftime('%Y-%m-%dT%H:%M')
        fill_in 'Location', with: 'Accessible library'
        fill_in 'Report internal notes', with: 'Evaluation and shipping plan discussed.'
      end
      [evaluation, product]
    end
  end
end
