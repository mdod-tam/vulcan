# frozen_string_literal: true

require 'application_system_test_case'

module Admin
  class EquipmentCorrectionsTest < ApplicationSystemTestCase
    test 'staff correct invalid shipment details and ship one of two identical devices' do
      item = create(:equipment_item)
      sibling = create(:equipment_item, application: item.application, product: item.product, purchase_order: item.purchase_order)
      system_test_sign_in(create(:admin), bypass_mfa_enrollment: true)
      install_stimulus_error_reporting
      visit admin_application_path(item.application)
      within("#equipment-item-#{item.id}") { click_link 'Correct device or shipping details' }
      assert_no_button 'Use MAT address'
      select 'MAT office', from: 'Ship to'
      assert_field 'equipment_item[shipping_address_1]', with: '301 W. Preston Street'
      assert_field 'equipment_item[shipping_zip_code]', with: '21201'
      take_screenshot('equipment-correction-mat-address-filled', html: true, full: true)
      visit edit_admin_equipment_item_path(item)
      fill_in 'Date shipped', with: '13/45/2026'
      fill_in 'Tracking number', with: 'OriginalPackage'
      fill_in 'Serial number', with: 'ShipmentSerial'
      fill_in 'IMEI (15 digits)', with: '123456789012345'
      select 'UPS', from: 'Carrier'
      fill_in 'Correction reason', with: 'Record individual device shipment'
      click_button 'Save equipment correction'
      assert_text 'Date shipped is invalid'
      assert_selector '#equipment-item-errors:focus'
      assert_selector '#equipment_item_shipped_at[aria-invalid=true][aria-describedby="equipment-ship-date-error"]'
      assert_field 'Date shipped', with: '13/45/2026'
      assert_field 'Tracking number', with: 'OriginalPackage'
      assert_field 'Serial number', with: 'ShipmentSerial'
      assert_field 'IMEI (15 digits)', with: '123456789012345'
      assert_select 'Carrier', selected: 'UPS'
      take_screenshot('equipment-shipment-invalid-retry', html: true, full: true)
      assert_no_difference -> { item.events.count } do
        click_button 'Save equipment correction'
        assert_text 'Date shipped is invalid'
        assert_selector '#equipment-item-errors:focus'
      end
      fill_in 'Date shipped', with: ''
      fill_in 'Tracking number', with: 'ReplacementPackage'
      fill_in 'Serial number', with: 'ReplacementSerial'
      fill_in 'IMEI (15 digits)', with: '987654321012345'
      select 'FedEx', from: 'Carrier'
      fill_in 'Correction reason', with: 'Replace restored device identifiers'
      click_button 'Save equipment correction'
      assert_text 'Equipment item updated.'
      assert_equal %w[ReplacementPackage ReplacementSerial 987654321012345 fedex awaiting_shipment],
                   [item.reload.tracking_number, item.serial_number, item.imei, item.carrier, item.queue_status]
      visit edit_admin_equipment_item_path(item)
      fill_in 'Date shipped', with: (Date.current + 1.day).strftime('%m/%d/%Y')
      fill_in 'Correction reason', with: 'Verify restored identity values can be cleared'
      click_button 'Save equipment correction'
      assert_text 'cannot be in the future'
      fill_in 'Date shipped', with: ''
      fill_in 'Tracking number', with: ''
      fill_in 'Serial number', with: ''
      fill_in 'IMEI (15 digits)', with: ''
      select 'Not recorded', from: 'Carrier'
      fill_in 'Correction reason', with: 'Clear restored fields after invalid date'
      click_button 'Save equipment correction'
      assert_text 'Equipment item updated.'
      assert_equal [nil, nil, nil, nil, 'awaiting_shipment'], [item.reload.tracking_number, item.serial_number, item.imei, item.carrier, item.queue_status]
      take_screenshot('equipment-identifiers-cleared-after-retry', html: true, full: true)
      visit edit_admin_equipment_item_path(item)
      fill_in 'Date shipped', with: Date.current.strftime('%m/%d/%Y')
      fill_in 'Tracking number', with: 'OriginalPackage'
      select 'UPS', from: 'Carrier'
      fill_in 'Correction reason', with: 'Record individual device shipment'
      click_button 'Save equipment correction'
      assert_text 'Equipment item updated.'
      within("#equipment-item-#{item.id}") do
        assert_text 'Shipment recorded'
        assert_link 'Track package'
      end
      assert_nil sibling.reload.shipped_at
      assert_equal Date.current, item.reload.shipped_at
      visit admin_purchase_order_path(item.purchase_order)
      assert_text 'Partially shipped'
      original_window = page.current_window
      original_url = page.current_url
      tracking_link = within("#equipment-item-#{item.id}") do
        find('summary', text: 'View tracking and actions').click
        find_link('Track package')
      end
      tracking_url = tracking_link[:href]
      assert_equal 'https://www.ups.com/track?loc=en_US&tracknum=OriginalPackage', tracking_url
      assert_equal '_blank', tracking_link[:target]
      assert_equal 'noopener noreferrer', tracking_link[:rel]
      assert_equal 'no-referrer', tracking_link[:referrerpolicy]
      assert_equal 'Track package with UPS (opens in a new tab)', tracking_link[:'aria-label']
      begin
        # Isolate native new-tab behavior from carrier scripts, downloads, and availability.
        page.execute_script('arguments[0].href = arguments[1]', tracking_link, URI.join(original_url, root_path).to_s)
        tracking_window = window_opened_by { tracking_link.click }
        within_window(tracking_window) { assert_selector 'main' }
        assert_equal original_window, page.current_window
        assert_equal original_url, page.current_url
        assert_text 'Partially shipped'
        assert_equal Date.current, item.reload.shipped_at
      ensure
        tracking_window&.close
        page.execute_script('arguments[0].href = arguments[1]', tracking_link, tracking_url)
      end
      take_screenshot('equipment-single-device-shipped', html: true, full: true)
    end

    test 'shared PO and shipped device corrections review scope and retain equipment return filters' do
      item = create(:equipment_item, shipped_at: Date.current, tracking_number: 'OriginalPackage', carrier: 'usps')
      sibling = create(:equipment_item, application: item.application, product: item.product, purchase_order: item.purchase_order)
      replacement = create(:product, name: 'Corrected physical model')
      system_test_sign_in(create(:admin), bypass_mfa_enrollment: true)
      install_stimulus_error_reporting
      visit edit_admin_purchase_order_correction_path(item.purchase_order)
      observe_correction_submissions
      original_number = item.purchase_order.number
      fill_in 'PO number', with: 'Corrected PO'
      fill_in 'Correction reason', with: 'Correct the shared header reference'
      assert_no_difference('Event.count') do
        find_button('Review correction').double_click
        assert_text 'Review purchase order changes'
      end
      assert_correction_submission(0, review: true)
      assert_selector '#equipment-correction-impact-heading:focus', text: 'Review purchase order changes'
      assert_equal 1, page.evaluate_script('window.equipmentCorrectionEvents.streams')
      assert_equal original_number, item.purchase_order.reload.number
      assert_text '2 devices across 1 application, including 1 shipped device'
      assert_selector '.bg-warning-50 th[scope=row]', text: 'PO number', count: 1
      assert_selector '.bg-warning-50 th[scope=row]', count: 1
      check 'I reviewed these changes for every device and application in this PO.'
      take_screenshot('equipment-shared-po-impact', html: true, full: true)
      assert_difference -> { item.purchase_order.events.count }, 1 do
        find_button('Save purchase order correction').double_click
        assert_text 'Purchase order corrected.'
      end
      assert_correction_submission(1, review: false, confirmed: true)
      assert_current_path admin_purchase_order_path(item.purchase_order)
      assert_no_selector '#equipment-correction'
      assert_equal 'Corrected PO', sibling.reload.purchase_order.number
      take_screenshot('equipment-shared-po-corrected', html: true, full: true)
      return_context = { tab: 'shipped', product_id: item.product_id.to_s }
      visit edit_admin_equipment_item_path(item, return_context: return_context)
      observe_correction_submissions
      fill_in 'Tracking number', with: 'CorrectedPackage'
      fill_in 'Correction reason', with: 'Correct the individual parcel reference'
      assert_no_difference('Event.count') do
        find_button('Review correction').double_click
        assert_selector 'tbody tr', text: /Tracking number\s+OriginalPackage\s+CorrectedPackage/
      end
      assert_correction_submission(0, review: true)
      assert_selector '#equipment-correction-impact-heading:focus', text: 'Changes'
      assert_equal 1, page.evaluate_script('window.equipmentCorrectionEvents.streams')
      assert_equal 'OriginalPackage', item.reload.tracking_number
      assert_selector '.bg-warning-50 th[scope=row]', text: 'Tracking number', count: 1
      assert_selector '.bg-warning-50 th[scope=row]', count: 1
      reviewed_token = find('input[name=impact_token]', visible: false).value
      assert_no_field 'Tracking number'
      assert_no_link 'Reload latest record'
      assert_unchecked_field 'Email updated tracking'
      check 'Email updated tracking'
      assert_no_difference 'Event.count' do
        click_button 'Back to edit'
        assert_field 'Tracking number', with: 'CorrectedPackage'
      end
      assert_correction_submission(1, review: false, back_to_edit: true)
      assert_selector '#equipment-correction-title:focus'
      assert_field 'Correction reason', with: 'Correct the individual parcel reference'
      assert_no_selector 'input[name=impact_token]', visible: :all
      take_screenshot('equipment-correction-back-to-edit', html: true, full: true)
      fill_in 'Tracking number', with: 'ReviewedAgainPackage'
      select replacement.catalog_label, from: 'Device model'
      select 'FedEx', from: 'Carrier'
      fill_in 'IMEI (15 digits)', with: '123456789012345'
      find_button('Review correction').double_click
      assert_selector '.bg-warning-50 tbody tr', text: /Carrier\s+USPS\s+FedEx/
      assert_correction_submission(2, review: true)
      assert_selector '#equipment-correction-impact-heading:focus'
      assert_equal 3, page.evaluate_script('window.equipmentCorrectionEvents.streams')
      assert_not_equal reviewed_token, find('input[name=impact_token]', visible: false).value
      assert_selector '.bg-warning-50 th[scope=row]', text: 'IMEI (15 digits)'
      assert_selector '.bg-warning-50 th[scope=row]', count: 4
      assert_no_selector '#equipment-disposition, select[name=operation]'
      assert_no_text 'Shipped devices affected'
      assert_unchecked_field 'Email updated tracking'
      assert_button 'Save correction'
      take_screenshot('equipment-shipped-correction-review', html: true, full: true)
      check 'Email updated tracking'
      assert_difference -> { Notification.where(action: 'equipment_shipment_notice').count }, 1 do
        find_button('Save correction').double_click
        assert_text 'Equipment item updated.'
      end
      assert_correction_submission(3, review: false, confirmed: true)
      assert_current_path admin_equipment_index_path(return_context)
      assert_no_selector '#equipment-correction'
      assert_equal Date.current, item.reload.shipped_at
      assert_equal replacement.id, item.product_id
      assert_equal 'ReviewedAgainPackage', item.tracking_number
      assert_equal 'fedex', item.carrier
      assert_equal '123456789012345', item.imei
      assert_nil sibling.reload.shipped_at
      visit edit_admin_equipment_item_path(item)
      fill_in 'Date shipped', with: ''
      fill_in 'Correction reason', with: 'Shipment date was entered in error'
      click_button 'Review correction'
      assert_selector '.bg-warning-50 th[scope=row]', text: 'Date shipped'
      assert_selector '.bg-warning-50 tbody tr', text: /Date shipped\s+#{Date.current.strftime('%m/%d/%Y')}\s+Cleared/
      assert_no_field 'Email updated tracking'
      click_button 'Save correction'
      assert_text 'Equipment item updated.'
      assert_nil item.reload.shipped_at
      assert_equal 'awaiting_shipment', item.queue_status
      within("#equipment-item-#{item.id}") { find('summary', text: 'Equipment correction history').click }
      assert_text 'Shipment date was entered in error'
      take_screenshot('equipment-shipment-date-corrected', html: true, full: true)
    end

    test 'detached devices reorder through a bid with the same physical identity' do
      item = create(:equipment_item, tracking_number: 'RecordedPackage')
      system_test_sign_in(create(:admin), bypass_mfa_enrollment: true)
      install_stimulus_error_reporting
      visit edit_admin_equipment_item_path(item)
      fill_in 'Tracking number', with: 'CorrectedPackage'
      fill_in 'Correction reason', with: 'Correct the package reference'
      click_button 'Save equipment correction'
      assert_text 'Equipment item updated.'
      visit edit_admin_equipment_item_path(item)
      within '#equipment-disposition' do
        find('summary', text: 'Remove from PO for reorder').click
        fill_in 'Reason for this action', with: 'Previous order no longer applies'
      end
      take_screenshot('equipment-reorder-action', html: true, full: true)
      dismiss_confirm('Remove from PO for reorder?') { click_button 'Remove from PO for reorder' }
      assert_field 'Reason for this action', with: 'Previous order no longer applies'
      assert item.reload.purchase_order_id?
      accept_confirm('Remove from PO for reorder?') { click_button 'Remove from PO for reorder' }
      assert_text 'Equipment item updated.'
      assert_nil item.reload.purchase_order_id
      assert_equal 'CorrectedPackage', item.tracking_number
      visit new_admin_bid_group_path(item_ids: [item.id])
      fill_in 'Bid number', with: 'REBID-BROWSER-DEVICE'
      click_button 'Reserve selected products under this bid'
      assert_text 'REBID-BROWSER-DEVICE'
      click_link 'Enter PO details for this bid'
      fill_in 'New PO number', with: 'REORDER-BROWSER-PO'
      click_button 'Save PO details'
      assert_text 'Award and unsent PO recorded.'
      assert_equal 'REORDER-BROWSER-PO', item.reload.purchase_order.number
      assert_equal 'CorrectedPackage', item.tracking_number
      assert_nil item.shipped_at
      take_screenshot('equipment-detached-device-rebid-awarded', html: true, full: true)
    end

    test 'staff can fix a duplicate serial number on the same model' do
      item = create(:equipment_item)
      create(:equipment_item, product: item.product, serial_number: 'SHARED-SERIAL')
      system_test_sign_in(create(:admin), bypass_mfa_enrollment: true)
      visit edit_admin_equipment_item_path(item)
      assert_no_field 'Reason for accepting a possible duplicate serial number'
      fill_in 'Serial number', with: 'SHARED-SERIAL'
      fill_in 'Correction reason', with: 'Record the verified physical serial'
      click_button 'Save equipment correction'
      assert_text 'is already assigned to active equipment item'
      assert_field 'Serial number', with: 'SHARED-SERIAL'
      assert_nil item.reload.serial_number
      fill_in 'Serial number', with: 'VERIFIED-SERIAL'
      click_button 'Save equipment correction'
      assert_text 'Equipment item updated.'
      assert_equal 'VERIFIED-SERIAL', item.reload.serial_number
    end

    test 'shared header invalid date and membership changes preserve the draft until explicit refresh' do
      order = create(:purchase_order)
      item = create(:equipment_item, purchase_order: order)
      create(:equipment_item, purchase_order: order)
      system_test_sign_in(create(:admin), bypass_mfa_enrollment: true)
      visit edit_admin_purchase_order_correction_path(order)
      fill_in 'PO number', with: 'CORRECTED-HEADER'
      fill_in 'Date PO sent', with: '13/45/2026'
      fill_in 'Correction reason', with: 'Correct actual header reference and sending date'
      click_button 'Review correction'
      check 'I reviewed these changes for every device and application in this PO.'
      click_button 'Save purchase order correction'
      assert_text 'Date PO sent is invalid'
      assert_field 'Date PO sent', with: '13/45/2026'
      assert_field 'PO number', with: 'CORRECTED-HEADER'
      fill_in 'Date PO sent', with: (Date.current - 1.day).strftime('%m/%d/%Y')
      click_button 'Review changed values'
      create(:equipment_item, purchase_order: order)
      check 'I reviewed these changes for every device and application in this PO.'
      click_button 'Save purchase order correction'
      assert_text 'Refresh'
      assert_field 'PO number', with: 'CORRECTED-HEADER'
      assert_not_equal 'CORRECTED-HEADER', order.reload.number
      take_screenshot('equipment-shared-header-membership-stale', html: true, full: true)
      click_link 'Refresh purchase order and discard this draft'
      fill_in 'PO number', with: 'CORRECTED-HEADER'
      fill_in 'Correction reason', with: 'Reviewed the complete current membership'
      click_button 'Review correction'
      check 'I reviewed these changes for every device and application in this PO.'
      click_button 'Save purchase order correction'
      assert_text 'Purchase order corrected.'
      assert_equal 'CORRECTED-HEADER', item.reload.purchase_order.number
    end

    test 'stale item forms reject unchanged retries until staff explicitly refresh' do
      item = create(:equipment_item)
      other_admin = create(:admin)
      system_test_sign_in(create(:admin), bypass_mfa_enrollment: true)
      install_stimulus_error_reporting
      visit edit_admin_equipment_item_path(item)
      fill_in 'Tracking number', with: 'Stale browser draft'
      fill_in 'Correction reason', with: 'Older device form'
      Equipment::Correction.new(actor: other_admin).update_item!(item: item, attributes: { tracking_number: 'Other administrator package' },
                                                                 expected_version: 0, reason: 'Another staff member corrected this device')
      2.times do
        assert_no_difference -> { item.events.count } do
          click_button 'Save equipment correction'
          assert_text 'Equipment changed. Refresh and review your selection.'
        end
        assert_field 'Tracking number', with: 'Stale browser draft'
        assert_equal '0', find_by_id('expected_version', visible: false).value
      end
      assert_equal 'Other administrator package', item.reload.tracking_number
      take_screenshot('equipment-stale-item-unchanged-retry', html: true, full: true)
      assert_text 'Reloading clears your draft.'
      click_link 'Reload latest record'
      assert_field 'Tracking number', with: 'Other administrator package'
      assert_equal '1', find_by_id('expected_version', visible: false).value
      assert_no_link 'Reload latest record'
    end

    test 'expired correction reviews retain drafts and recover through a fresh review' do
      item = create(:equipment_item, shipped_at: Date.current, tracking_number: 'OriginalPackage')
      create(:equipment_item, application: item.application, purchase_order: item.purchase_order)
      context = { tab: 'shipped', product_id: item.product_id.to_s }
      scenarios = [
        { kind: 'item', record: item, path: edit_admin_equipment_item_path(item, return_context: context),
          field: 'Tracking number', attribute: :tracking_number, value: 'RecoveredPackage',
          save: 'Save correction', notice: 'Equipment item updated.' },
        { kind: 'header', record: item.purchase_order, path: edit_admin_purchase_order_correction_path(item.purchase_order, return_context: context),
          field: 'PO number', attribute: :number, value: 'RECOVERED-PO',
          confirmation: 'I reviewed these changes for every device and application in this PO.', save: 'Save purchase order correction', notice: 'Purchase order corrected.' }
      ]
      system_test_sign_in(create(:admin), bypass_mfa_enrollment: true)
      install_stimulus_error_reporting

      scenarios.each do |scenario|
        visit scenario[:path]
        fill_in scenario[:field], with: scenario[:value]
        fill_in 'Correction reason', with: 'Correct the recorded reference'
        click_button 'Review correction'
        assert_selector '#equipment-correction-impact-heading:focus'
        token = find('input[name=impact_token]', visible: false).value
        fences = correction_form_versions
        recorded = scenario[:record].reload.attributes

        travel 31.minutes do
          check scenario[:confirmation] if scenario[:confirmation]
          assert_no_difference 'Event.count' do
            click_button scenario[:save]
            assert_text 'This correction review is no longer valid. Review the current values again before saving.'
          end
          assert_selector '[role=alert]:focus'
          assert_no_selector 'input[name=impact_token]', visible: :all
          assert_no_selector 'input[name=confirmed_impact]', visible: :all
          assert_no_button scenario[:save]
          assert_button 'Review correction', disabled: false
          assert_field scenario[:field], with: scenario[:value]
          assert_field 'Correction reason', with: 'Correct the recorded reference'
          assert_equal fences, correction_form_versions
          context.each { |key, value| assert_selector "input[name='return_context[#{key}]'][value='#{value}']", visible: :all }
          assert_equal recorded, scenario[:record].reload.attributes
          take_screenshot("equipment-#{scenario[:kind]}-review-expired", html: true, full: true)

          click_button 'Review correction'
          assert_selector '#equipment-correction-impact-heading:focus'
          assert_not_equal token, find('input[name=impact_token]', visible: false).value
          assert_equal fences, correction_form_versions
          if scenario[:confirmation]
            assert_unchecked_field scenario[:confirmation]
            check scenario[:confirmation]
          end
          take_screenshot("equipment-#{scenario[:kind]}-review-renewed", html: true, full: true)
          assert_no_difference -> { Notification.where(action: 'equipment_shipment_notice').count } do
            assert_difference 'Event.count', 1 do
              click_button scenario[:save]
              assert_text scenario[:notice]
            end
          end
          assert_equal scenario[:value], scenario[:record].reload.public_send(scenario[:attribute])
          take_screenshot("equipment-#{scenario[:kind]}-review-recovered", html: true, full: true)
        end
      end
    end

    private

    def correction_form_versions
      all('#equipment-correction input[type=hidden]', visible: :all).filter_map do |input|
        name = input[:name]
        [name, input.value] if name == 'expected_version' || name.start_with?('item_versions[')
      end.to_h
    end

    def observe_correction_submissions
      page.execute_script(<<~JS)
        window.equipmentCorrectionObserver?.abort();
        window.equipmentCorrectionObserver = new AbortController();
        const options = {signal: window.equipmentCorrectionObserver.signal};
        window.equipmentCorrectionEvents = {submissions: [], streams: 0};
        document.addEventListener('turbo:submit-start', event => {
          if (!event.target.closest('#equipment-correction')) return;
          const submission = event.detail.formSubmission, submitter = submission.submitter;
          window.equipmentCorrectionEvents.submissions.push({
            disabled: submitter.disabled,
            label: submitter.matches('input') ? submitter.value : submitter.textContent.trim(),
            review: submission.body.get('review'),
            backToEdit: submission.body.get('back_to_edit') === '1',
            confirmed: submission.body.get('confirmed_impact') === '1'
          });
        }, options);
        document.addEventListener('turbo:before-stream-render', event => {
          if (event.target.getAttribute('target') === 'equipment-correction') {
            window.equipmentCorrectionEvents.streams += 1;
          }
        }, options);
      JS
    end

    def assert_correction_submission(index, review:, confirmed: false, back_to_edit: false)
      submissions = page.evaluate_script('window.equipmentCorrectionEvents.submissions')
      assert_equal index + 1, submissions.size
      label = { [true, false] => 'Reviewing...', [false, true] => 'Returning...' }.fetch([review, back_to_edit], 'Saving...')
      assert_equal({ 'disabled' => true, 'label' => label, 'backToEdit' => back_to_edit,
                     'review' => review ? '1' : nil, 'confirmed' => confirmed }, submissions.fetch(index))
    end
  end
end
