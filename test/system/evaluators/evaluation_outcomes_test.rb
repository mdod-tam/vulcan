# frozen_string_literal: true

require 'application_system_test_case'

module Evaluators
  class EvaluationOutcomesTest < ApplicationSystemTestCase
    include EvaluatorSystemAssertions

    setup do
      @evaluator = create(:evaluator)
      @product = create(:product, name: 'Outcome Trial Device')
      @evaluation = create(:evaluation, evaluator: @evaluator, status: :scheduled, evaluation_date: 2.days.from_now)
      @evaluation.update!(products_tried: [], recommended_product_ids: [])
      system_test_sign_in(@evaluator, bypass_mfa_enrollment: true)
    end

    test 'an empty recommendation is rejected and can become an explicit no suitable product decision' do
      visit evaluators_evaluation_path(@evaluation)
      fill_report
      assert_selector '#recommendation-outcome-group input[type=radio]:not(:checked)', count: 3
      assert_no_selector '#catalog-recommendations-group'
      within '#complete-evaluation-form' do
        click_button 'Submit completed report'
      end
      assert_no_selector '#submit-report-errors'
      assert_equal 'scheduled', @evaluation.reload.status
      page.execute_script('document.getElementById("complete-evaluation-form").noValidate = true')
      within '#complete-evaluation-form' do
        click_button 'Submit completed report'
      end
      assert_single_action_error('submit-report-errors')
      within '#complete-evaluation-form' do
        assert_field 'Internal report notes', with: 'Appointment observations recorded.'
        assert_field 'Location', with: 'Accessible library meeting room'
      end
      assert_equal 'scheduled', @evaluation.reload.status
      take_screenshot('recommendations-empty-restored', html: true, full: true)

      within '#complete-evaluation-form' do
        choose 'No suitable equipment was found'
        fill_in 'Recommendations for the applicant or guardian', with: 'Arrange a specialist assessment; no suitable product was found.'
        click_button 'Submit completed report'
      end
      assert_text 'Evaluation submitted successfully.'
      assert_equal 'no_suitable_product', @evaluation.reload.recommendation_outcome
      assert_equal 1, Event.where(action: 'evaluation_completed', auditable: @evaluation).count
      assert_no_selector '#reschedule-evaluation-form'
      take_screenshot('recommendations-no-suitable-completed', html: true, full: true)
    end

    test 'a trial without a rating and mixed recommendations survive rejection and correction' do
      visit evaluators_evaluation_path(@evaluation)
      fill_report(appointment_time: 1.day.from_now.strftime('%Y-%m-%dT%H:%M'))
      within '#complete-evaluation-form' do
        find("#trial-#{@product.id}").check
        assert_no_selector '[name*=reaction]', visible: :all
        replace_product_selection('recommended_product_ids', @product)
        choose 'Ship to the constituent'
        fill_in 'Recommendations for the applicant or guardian', with: 'Also recommend a non-catalog visual alert device.'
        click_button 'Submit completed report'
      end
      assert_single_action_error('submit-report-errors')
      2.times do |attempt|
        within '#complete-evaluation-form' do
          assert_selector "#trial-#{@product.id}:checked"
          assert_field 'Recommendations for the applicant or guardian', with: 'Also recommend a non-catalog visual alert device.'
          click_button 'Submit completed report' if attempt.zero?
        end
      end
      take_screenshot('recommendations-mixed-restored', html: true, full: true)
      page.current_window.resize_to(390, 844)
      assert_operator page.evaluate_script('document.documentElement.scrollWidth'), :<=, 390
      take_screenshot('recommendations-mixed-restored-narrow', html: true, full: true)
      page.current_window.resize_to(1200, 800)
      within '#complete-evaluation-form' do
        fill_appointment(1.hour.ago.strftime('%Y-%m-%dT%H:%M'))
        click_button 'Submit completed report'
      end
      assert_text 'Evaluation submitted successfully.'
      assert_equal({ 'product_id' => @product.id.to_s }, @evaluation.reload.products_tried.sole)
      assert_equal [@product.id], @evaluation.recommended_product_ids
      assert_equal 'catalog_products', @evaluation.recommendation_outcome
      assert_equal 'Also recommend a non-catalog visual alert device.', @evaluation.recommendation_notes
      assert_equal [@product.id], @evaluation.application.equipment_needs.pluck(:product_id)
      assert_text 'Outcome Trial Device'
      take_screenshot('recommendations-mixed-completed', html: true, full: true)
    ensure
      page.current_window.resize_to(1200, 800)
    end

    test 'a product archived after the report form opens can be replaced without losing the draft' do
      replacement = create(:product, name: 'Available replacement device')
      details = 'Preserve the additional recommendation context.'
      visit evaluators_evaluation_path(@evaluation)
      fill_report
      within '#complete-evaluation-form' do
        replace_product_selection('products_tried_inputs', @product)
        replace_product_selection('recommended_product_ids', @product)
        choose 'Ship to the constituent'
        fill_in 'Recommendations for the applicant or guardian', with: details
      end
      @product.archive!

      within '#complete-evaluation-form' do
        click_button 'Submit completed report'
      end
      assert_single_action_error('submit-report-errors')
      assert_text 'Recommended products must contain confirmed available models'
      assert_equal 'submit-report-errors', page.evaluate_script('document.activeElement.id')
      within '#complete-evaluation-form' do
        assert_selector "input[name='evaluation[recommended_product_ids][]'][value='#{@product.id}']:checked"
        assert_text 'This product is unavailable. Uncheck it before submitting the report.'
        assert_selector "#trial-#{@product.id}:checked"
        assert_field 'Internal report notes', with: 'Appointment observations recorded.'
        assert_field 'Recommendations for the applicant or guardian', with: details
      end
      assert_equal 'scheduled', @evaluation.reload.status
      assert_nil @evaluation.report_submitted_at
      assert_empty @evaluation.application.equipment_needs
      assert_equal 0, Event.where(action: 'evaluation_completed', auditable: @evaluation).count
      take_screenshot('recommendations-archived-product-rejected', html: true, full: true)

      within '#complete-evaluation-form' do
        replace_product_selection('recommended_product_ids', replacement)
        choose 'Ship to the constituent'
        click_button 'Submit completed report'
      end
      assert_text 'Evaluation submitted successfully.'
      assert_equal 'completed', @evaluation.reload.status
      assert_equal [replacement.id], @evaluation.recommended_product_ids
      assert_equal [{ 'product_id' => @product.id.to_s }], @evaluation.products_tried
      assert_equal 'Appointment observations recorded.', @evaluation.notes
      assert_equal details, @evaluation.recommendation_notes
      assert_equal [replacement.id], @evaluation.application.equipment_needs.pluck(:product_id)
      assert_equal 1, Event.where(action: 'evaluation_completed', auditable: @evaluation).count
      assert_text 'Outcome Trial Device'
      take_screenshot('recommendations-archived-product-replaced', html: true, full: true)
    end

    test 'choosing an outcome hides inactive draft products and omits them on submit' do
      visit evaluators_evaluation_path(@evaluation)
      fill_report
      within '#complete-evaluation-form' do
        replace_product_selection('products_tried_inputs', @product)
        replace_product_selection('recommended_product_ids', @product)
        choose 'Ship to the constituent'
        fill_in 'Recommendations for the applicant or guardian', with: 'No suitable device for this applicant.'
        choose 'No suitable equipment was found'
        assert_no_selector '#catalog-recommendations-group'
        choose 'Equipment from the MAT catalog'
        assert_selector "input[name='evaluation[recommended_product_ids][]'][value='#{@product.id}']:checked"
        assert_checked_field 'Ship to the constituent'
        choose 'No suitable equipment was found'
        click_button 'Submit completed report'
      end
      assert_text 'Evaluation submitted successfully.'
      assert_equal 'no_suitable_product', @evaluation.reload.recommendation_outcome
      assert_empty @evaluation.recommended_product_ids
      assert_nil @evaluation.shipping_destination
      assert_equal [{ 'product_id' => @product.id.to_s }], @evaluation.products_tried
    end

    test 'trials and recommendations remain usable without JavaScript through rejection' do
      browser = page.driver.browser
      browser.disable_javascript
      visit evaluators_evaluation_path(@evaluation)
      fill_report(appointment_time: 1.day.from_now.strftime('%Y-%m-%dT%H:%M'))
      within '#complete-evaluation-form' do
        replace_product_selection('products_tried_inputs', @product)
        replace_product_selection('recommended_product_ids', @product)
        fill_in 'Recommendations for the applicant or guardian', with: 'An additional non-catalog recommendation.'
        click_button 'Submit completed report'
      end
      assert_single_action_error('submit-report-errors')
      assert_selector "#trial-#{@product.id}:checked"
      assert_checked_field 'Equipment from the MAT catalog'
      take_screenshot('recommendations-restored-without-js', html: true, full: true)
      within '#complete-evaluation-form' do
        fill_appointment(1.hour.ago.strftime('%Y-%m-%dT%H:%M'))
        choose 'Ship to the constituent'
        click_button 'Submit completed report'
      end
      assert_text 'Evaluation submitted successfully.'
      assert_equal [{ 'product_id' => @product.id.to_s }], @evaluation.reload.products_tried
      assert_equal [@product.id], @evaluation.recommended_product_ids
    ensure
      browser&.page&.command('Emulation.setScriptExecutionDisabled', value: false)
    end

    test 'an outside catalog report records recommendations and optional catalog trials' do
      visit evaluators_evaluation_path(@evaluation)
      fill_report
      within '#complete-evaluation-form' do
        choose 'Equipment outside the MAT catalog'
        fill_in 'Recommendations for the applicant or guardian', with: 'Recommend a specialist hearing clinic assessment.'
        replace_product_selection('products_tried_inputs', @product)
        click_button 'Submit completed report'
      end
      assert_text 'Evaluation submitted successfully.'
      assert_equal 'outside_catalog', @evaluation.reload.recommendation_outcome
      assert_equal({ @product.id.to_s => { 'selected' => '1' } }, @evaluation.products_tried_inputs)
      assert_empty @evaluation.recommended_product_ids
      assert_text 'Outcome Trial Device'
      take_screenshot('recommendations-external-completed', html: true, full: true)
    end

    test 'a restored external report can add and remove catalog recommendations and clear details' do
      visit evaluators_evaluation_path(@evaluation)
      fill_report(appointment_time: 1.day.from_now.strftime('%Y-%m-%dT%H:%M'))
      within '#complete-evaluation-form' do
        choose 'Equipment outside the MAT catalog'
        fill_in 'Recommendations for the applicant or guardian', with: 'Restored recommendation context.'
        click_button 'Submit completed report'
      end
      assert_single_action_error('submit-report-errors')
      within '#complete-evaluation-form' do
        replace_product_selection('recommended_product_ids', @product)
        choose 'Ship to the constituent'
        assert_selector '#complete_evaluation_recommendation_notes:not([required])[aria-required="false"]'
        choose 'Equipment outside the MAT catalog'
        assert_selector '#complete_evaluation_recommendation_notes[required][aria-required="true"]'
        replace_product_selection('recommended_product_ids', @product)
        choose 'Ship to the constituent'
        replace_product_selection('products_tried_inputs', @product)
        fill_in 'Recommendations for the applicant or guardian', with: ''
        fill_appointment(1.hour.ago.strftime('%Y-%m-%dT%H:%M'))
        click_button 'Submit completed report'
      end
      assert_text 'Evaluation submitted successfully.'
      assert_equal 'catalog_products', @evaluation.reload.recommendation_outcome
      assert_equal '', @evaluation.recommendation_notes
      assert_equal [@product.id], @evaluation.recommended_product_ids
      take_screenshot('recommendations-catalog-completed', html: true, full: true)
    end

    test 'report internal notes remain readable while later supplemental notes are added and extended' do
      visit evaluators_evaluation_path(@evaluation)
      fill_report
      within '#complete-evaluation-form' do
        assert_text 'The applicant or guardian will receive this text exactly as written.'
        assert_text 'Visible only to the assigned evaluator and administrators.'
        take_screenshot('evaluation-report-note-audiences', html: true, full: true)
        fill_in 'Internal report notes', with: 'wanted iphone specifically'
        choose 'Equipment outside the MAT catalog'
        fill_in 'Recommendations for the applicant or guardian', with: 'Review a model outside the catalog.'
        click_button 'Submit completed report'
      end

      assert_text 'Evaluation submitted successfully.'
      assert_selector '#report-internal-notes', text: 'wanted iphone specifically'
      assert_no_selector 'section[aria-labelledby="working-notes-heading"]'
      within '#supplemental-notes-form' do
        assert_field 'Supplemental internal notes', with: ''
      end
      report = @evaluation.reload.attributes.except('post_completion_notes', 'updated_at', 'lock_version')
      take_screenshot('evaluation-report-internal-notes-preserved', html: true, full: true)

      within '#supplemental-notes-form' do
        fill_in 'Supplemental internal notes', with: 'Follow-up observation.'
        click_button 'Add Note'
      end
      assert_text 'Evaluation updated successfully.'
      supplement = "Follow-up observation.\nA later update."
      within '#supplemental-notes-form' do
        assert_field 'Supplemental internal notes', with: 'Follow-up observation.'
        fill_in 'Supplemental internal notes', with: supplement
        click_button 'Update Note'
      end

      assert_text 'Evaluation updated successfully.'
      page.refresh
      assert_selector '#report-internal-notes', text: 'wanted iphone specifically'
      assert_field 'Supplemental internal notes', with: supplement
      assert_equal supplement, @evaluation.reload.post_completion_notes
      assert_nil @evaluation.working_notes
      assert_equal report, @evaluation.attributes.except('post_completion_notes', 'updated_at', 'lock_version')
      take_screenshot('evaluation-supplemental-internal-notes-appended', html: true, full: true)
    end

    test 'working notes remain separate and editable through rejection replacement refresh and clearing' do
      requested = create(:evaluation, evaluator: @evaluator, status: :requested, evaluation_date: nil)
      original_notes = requested.notes
      visit evaluators_evaluation_path(requested)
      failed_event = Event.new
      failed_event.errors.add(:base, 'Audit record unavailable')
      AuditEventService.stub(:log, ->(**) { raise ActiveRecord::RecordInvalid, failed_event }) do
        within '#working-notes-form' do
          fill_in 'working_evaluation_working_notes', with: 'Reached voicemail; try again tomorrow.'
          click_button 'Save working notes'
        end
        assert_selector '#save-working-notes-errors'
        assert_single_action_error('save-working-notes-errors')
      end
      assert_field 'working_evaluation_working_notes', with: 'Reached voicemail; try again tomorrow.'
      assert_nil requested.reload.working_notes
      take_screenshot('working-notes-restored', html: true, full: true)

      within '#working-notes-form' do
        fill_in 'working_evaluation_working_notes', with: 'Contact person confirmed the appointment arrangements.'
        click_button 'Save working notes'
      end
      assert_text 'Working notes saved.'
      page.refresh
      assert_field 'working_evaluation_working_notes', with: 'Contact person confirmed the appointment arrangements.'
      assert_equal 'requested', requested.reload.status
      assert_nil requested.evaluation_date
      assert_equal original_notes, requested.notes
      take_screenshot('working-notes-saved', html: true, full: true)

      within '#working-notes-form' do
        fill_in 'working_evaluation_working_notes', with: ''
        click_button 'Save working notes'
      end
      assert_text 'Working notes saved.'
      assert_nil requested.reload.working_notes
      assert_equal 'requested', requested.status
      take_screenshot('working-notes-cleared', html: true, full: true)

      completed = create(:evaluation, :completed, evaluator: @evaluator, working_notes: 'Preparation notes retained.')
      visit evaluators_evaluation_path(completed)
      assert_no_selector '#working-notes-form'
      assert_selector 'section[aria-labelledby="working-notes-heading"]', text: 'Preparation notes retained.'
      assert_selector '#supplemental-notes-form'
      take_screenshot('working-notes-completed-readonly', html: true, full: true)

      original_report = completed.notes
      note_errors = ActiveModel::Errors.new(completed)
      note_errors.add(:post_completion_notes, 'could not be saved. Try again.')
      begin
        Evaluation.any_instance.stubs(:errors).returns(note_errors)
        Evaluation.any_instance.stubs(:update!).raises(ActiveRecord::RecordInvalid.new(completed))
        within '#supplemental-notes-form' do
          fill_in 'Supplemental internal notes', with: 'Attempted supplemental follow-up.'
          click_button 'Add Note'
        end
        assert_selector '#supplemental-notes-errors'
        assert_single_action_error('supplemental-notes-errors')
        assert_field 'Supplemental internal notes', with: 'Attempted supplemental follow-up.'
        assert_nil completed.reload.post_completion_notes
        assert_equal original_report, completed.notes
        assert_equal 'supplemental-notes-errors', page.evaluate_script('document.activeElement.id')
        assert_selector '#supplemental_evaluation_post_completion_notes[aria-invalid=true]'
        assert_selector '#supplemental_evaluation_post_completion_notes[aria-describedby~="supplemental-notes-post-completion-notes-error"]'
        page.driver.browser.keyboard.type(:tab)
        page.driver.browser.keyboard.type(:enter)
        assert_equal 'supplemental_evaluation_post_completion_notes', page.evaluate_script('document.activeElement.id')
        take_screenshot('supplemental-notes-restored', html: true, full: true)
      ensure
        Evaluation.any_instance.unstub(:update!)
        Evaluation.any_instance.unstub(:errors)
      end

      within '#supplemental-notes-form' do
        fill_in 'Supplemental internal notes', with: 'Confirmed supplemental next steps.'
        click_button 'Add Note'
      end
      assert_text 'Evaluation updated successfully.'
      page.refresh
      assert_field 'Supplemental internal notes', with: 'Confirmed supplemental next steps.'
      assert_equal 'Confirmed supplemental next steps.', completed.reload.post_completion_notes
      take_screenshot('supplemental-notes-saved', html: true, full: true)

      within '#supplemental-notes-form' do
        fill_in 'Supplemental internal notes', with: ''
        click_button 'Update Note'
      end
      assert_text 'Evaluation updated successfully.'
      assert_equal '', completed.reload.post_completion_notes
      assert_equal original_report, completed.notes
      assert_equal 'Preparation notes retained.', completed.working_notes
      assert_equal 'completed', completed.status
      take_screenshot('supplemental-notes-cleared', html: true, full: true)
    end

    test 'keyboard report errors focus their summary and recommendation group with sufficient button contrast' do
      visit evaluators_evaluation_path(@evaluation)
      fill_report
      within '#complete-evaluation-form' do
        replace_product_selection('products_tried_inputs', @product)
        replace_product_selection('recommended_product_ids')
      end
      styles = page.evaluate_script(<<~JS)
        (() => {
          const style = getComputedStyle(document.querySelector('#complete-evaluation-form input[type=submit]'));
          return {foreground: style.color, background: style.backgroundColor};
        })()
      JS
      assert_operator color_contrast(styles.fetch('foreground'), styles.fetch('background')), :>=, 4.5
      page.execute_script('document.getElementById("complete-evaluation-form").noValidate = true')
      find_by_id('complete_evaluation_notes').send_keys(:tab)
      assert_equal 'Submit completed report', page.evaluate_script('document.activeElement.value')
      page.driver.browser.keyboard.type(:enter)
      assert_selector '#submit-report-errors'
      assert_single_action_error('submit-report-errors')
      take_screenshot('report-error-summary-focused', html: true, full: true)
      assert_equal 'submit-report-errors', page.evaluate_script('document.activeElement.id')
      assert_selector '#catalog-recommendations-group[aria-invalid=true]'
      assert_selector '#catalog-recommendations-group[aria-describedby="submit-report-recommended-product-ids-error"]'
      page.driver.browser.keyboard.type(:tab)
      assert_equal '#catalog-recommendations-group', page.evaluate_script('document.activeElement.getAttribute("href")')
      page.driver.browser.keyboard.type(:enter)
      assert_equal 'catalog-recommendations-group', page.evaluate_script('document.activeElement.id')
    end

    test 'the narrow list provides keyboard scrolling and exposes a pointer action without page overflow' do
      page.current_window.resize_to(320, 812)
      visit evaluators_evaluations_path(status: 'scheduled')
      assert_selector 'main [role=region][tabindex="0"]'
      geometry = page.evaluate_script(<<~JS)
        (() => {
          const viewport = window.innerWidth;
          return {
            viewport, clientWidth: document.documentElement.clientWidth, scrollWidth: document.documentElement.scrollWidth,
            overflowing: Array.from(document.querySelectorAll('body *')).filter(element => {
              const rect = element.getBoundingClientRect();
              return rect.width > 0 && rect.right > viewport &&
                (!element.closest('[role=region]') || getComputedStyle(element).position === 'absolute');
            }).slice(0, 12).map(element => ({
              tag: element.tagName, id: element.id, classes: element.className,
              right: element.getBoundingClientRect().right, clientWidth: element.clientWidth, scrollWidth: element.scrollWidth,
              position: getComputedStyle(element).position
            }))
          };
        })()
      JS
      take_screenshot('evaluation-list-narrow-overflow-diagnostic', html: true, full: true) if geometry.fetch('scrollWidth') > 320
      assert_operator geometry.fetch('scrollWidth'), :<=, 320, geometry.inspect
      24.times do
        page.driver.browser.keyboard.type(:tab)
        break if page.evaluate_script('document.activeElement.getAttribute("role")') == 'region'
      end
      assert_equal 'region', page.evaluate_script('document.activeElement.getAttribute("role")')
      assert_equal 'auto', page.evaluate_script('getComputedStyle(document.activeElement).overflowX')
      24.times do
        page.driver.browser.keyboard.type(:right)
        break if action_visible_in_scroll_region?
      end
      take_screenshot('evaluation-list-narrow-scroll-action', html: true, full: true)
      assert action_visible_in_scroll_region?
      assert_current_path evaluators_evaluations_path(status: 'scheduled')
      click_link 'Enter evaluation report'
      assert_selector '#report-heading:focus'
      within '#main-content > div:first-child' do
        click_link 'Back to filtered evaluations'
      end
      assert_selector '#evaluations-list-heading', text: 'Scheduled Evaluations'
    ensure
      page.current_window.resize_to(1200, 800)
    end

    private

    def fill_report(appointment_time: 1.hour.ago.strftime('%Y-%m-%dT%H:%M'))
      within '#complete-evaluation-form' do
        fill_appointment(appointment_time)
        fill_in 'Location', with: 'Accessible library meeting room'
        fill_in 'Internal report notes', with: 'Appointment observations recorded.'
      end
    end

    def action_visible_in_scroll_region?
      page.evaluate_script(<<~JS)
        (() => {
          const region = document.querySelector('main [role=region]'), link = region.querySelector('tbody a');
          const container = region.getBoundingClientRect(), action = link.getBoundingClientRect();
          return action.left >= container.left && action.right <= container.right;
        })()
      JS
    end

    def color_contrast(foreground, background)
      luminances = [foreground, background].map do |color|
        channels = color.scan(/[\d.]+/).first(3).map do |channel|
          value = channel.to_f / 255
          value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055)**2.4
        end
        channels.zip([0.2126, 0.7152, 0.0722]).sum { |channel, weight| channel * weight }
      end
      brighter, darker = luminances.sort.reverse
      (brighter + 0.05) / (darker + 0.05)
    end
  end
end
