# frozen_string_literal: true

require 'test_helper'

module Admin
  module Icanconnect
    class FilingPrepsControllerTest < ActionDispatch::IntegrationTest
      include IcanconnectTestSupport

      setup do
        start_icanconnect!
        @admin = create(:admin)
        @order, @unit = icc_order_with_unit
        sign_in_as(@admin, bypass_mfa_enrollment: true)
      end

      test 'invalid dates keep the filing page and date controls available' do
        get admin_icanconnect_filing_prep_path, params: { from: 'invalid', through: Date.current.iso8601 }
        assert_response :unprocessable_content
        assert_select 'h1', 'iCanConnect filing preparation'
        assert_select '[role="alert"]', 'Choose valid start and end dates.'
        assert_select 'input[name="from"]'
        assert_select 'input[name="through"]'
      end

      test 'device activity stays visible when the filing period matches no costs' do
        yesterday = Date.yesterday.iso8601
        get admin_icanconnect_filing_prep_path, params: { from: yesterday, through: yesterday, category: 'training' }
        assert_response :success
        assert_select 'p', text: /No costs match these filters/
        assert_select 'section[aria-labelledby="icc-device-activity-heading"] dl' do
          assert_select 'dt', count: 5
          assert_select 'dt', 'Past 30 days'
          assert_select 'dd', text: '1', count: 5
        end
      end

      test 'invalid export filters render the HTML review page without generating an export' do
        %i[csv zip].each do |format|
          [{ from: 'invalid' }, { category: 'unknown' }, { view: 'unknown' }, { from: Date.tomorrow.iso8601, through: Date.current.iso8601 }].each do |filters|
            assert_no_difference -> { Event.where(action: 'export_generated').count } do
              get admin_icanconnect_filing_prep_path(format: format), params: filters
            end
            assert_response :unprocessable_content
            assert_equal 'text/html', response.media_type
            assert_select 'h1', 'iCanConnect filing preparation'
            assert_select '[role="alert"]'
            assert_select 'input[name="from"]'
            assert_select 'input[name="through"]'
          end
        end
      end

      test 'worksheet filters to delivered ICC devices and completed ICC training' do
        application = @unit.application
        _, incoming = icc_order_with_unit(application:)
        incoming.update!(delivered_on: nil)
        completed = create(:training_session, :completed, application:, funding_source: 'icanconnect', funding_service_on: Date.current)
        pending = create(:training_session, :requested, application:, funding_source: 'icanconnect', created_at: Time.current)
        mat = create(:training_session, :completed, application:, funding_source: 'mat', funding_service_on: Date.current)

        get admin_icanconnect_filing_prep_path(format: :csv),
            params: { category: 'equipment_and_training', delivered_or_completed: '1' }

        assert_response :success
        keys = CSV.parse(response.body, headers: true)['LocalRecord']
        assert_equal ["EquipmentItem:#{@unit.id}", "TrainingSession:#{completed.id}"].sort, keys.sort
        assert_not_includes keys, "EquipmentItem:#{incoming.id}"
        assert_not_includes keys, "TrainingSession:#{pending.id}"
        assert_not_includes keys, "TrainingSession:#{mat.id}"
      end

      test 'another admin must mark an admin trainers visit and trip as filed' do
        trip = TrainingTrip.create!(trainer: @admin, service_date: Date.current, origin: 'Office', destination: 'Library',
                                    mileage: 10, mileage_rate: '0.725', vendor_invoice_number: 'TRIP-1')
        visit = create(:training_session, :completed, application: @unit.application, trainer: @admin,
                                                      completed_at: Time.current, product_trained_on: @unit.product, training_trip: trip,
                                                      funding_source: 'icanconnect', funding_service_on: Date.current,
                                                      fixed_visit_fee: 125, vendor_invoice_number: 'VISIT-1')
        visit.used_equipment_links.create!(equipment_item: @unit)
        [visit, trip].each { |record| record.financial_document.attach(icc_blob) }
        period = { from: Date.current.iso8601, through: Date.current.iso8601 }
        get admin_icanconnect_filing_prep_path, params: period
        assert_response :success
        [visit, trip].each do |record|
          assert ::Icanconnect::FilingPrep.row(record).ready?
          assert_select "tr:has(input[value='#{record.class.name}:#{record.id}'])" do
            assert_select 'input[type=checkbox][disabled][aria-describedby]'
            assert_select 'p', 'Another administrator must mark this cost as filed.'
          end

          rows = { '0' => filing_selection(@unit).merge('selected' => '1'), '1' => filing_selection(record).merge('selected' => '1') }
          assert_no_difference -> { Event.where(action: 'icc_cost_marked_claimed').count } do
            patch admin_icanconnect_filing_prep_path, params: period.merge(rows: rows,
                                                                           claim_period: 'Test period', external_reference: 'FILED-1')
          end
          assert_response :unprocessable_content
          assert_select '[role="alert"]', /Another administrator must mark your own training visits and trips/
          assert_select 'input[type=checkbox][checked]', count: 1
          assert_select "tr:has(input[value='EquipmentItem:#{@unit.id}']) input[type=checkbox][checked]:not([disabled])"
          assert_select 'input[name="claim_period"][value="Test period"]'
          assert_select 'input[name="external_reference"][value="FILED-1"]'
          assert_not @unit.reload.icc_claimed?
          assert_not record.reload.icc_claimed?
        end

        other_admin = create(:admin)
        reset!
        sign_in_as(other_admin, bypass_mfa_enrollment: true)
        rows = { '0' => filing_selection(visit).merge('selected' => '1'), '1' => filing_selection(trip).merge('selected' => '1') }
        patch admin_icanconnect_filing_prep_path, params: period.merge(rows: rows, claim_period: 'Test period', external_reference: 'FILED-1')
        assert_response :redirect
        [visit, trip].each { |record| assert_equal other_admin, record.reload.icc_claimed_by }
      end

      test 'missing filing reference keeps unchanged selected costs for a corrected retry' do
        rows = [@unit, @order].each_with_index.to_h do |record, index|
          [index.to_s, filing_selection(record).merge('selected' => '1')]
        end
        attributes = { from: Date.current.iso8601, through: Date.current.iso8601, rows: rows, claim_period: 'Test period', external_reference: '' }
        patch admin_icanconnect_filing_prep_path, params: attributes
        assert_response :unprocessable_content
        assert_select 'input[type="checkbox"][checked]', count: 2
        assert_select 'input[name="claim_period"][value="Test period"]'
        assert_not @unit.reload.icc_claimed?
        patch admin_icanconnect_filing_prep_path, params: attributes.merge(external_reference: 'FILED-1')
        assert_response :redirect
        assert @unit.reload.icc_claimed?
        assert @order.reload.icc_claimed?
      end

      test 'stale costs require reselecting while unchanged selections remain checked' do
        _other_order, unchanged = icc_order_with_unit(application: @unit.application)
        rows = [@unit, unchanged].each_with_index.to_h do |record, index|
          [index.to_s, filing_selection(record).merge('selected' => '1')]
        end
        @unit.update!(serial_number: 'CHANGED-AFTER-REVIEW')
        patch admin_icanconnect_filing_prep_path, params: {
          from: Date.current.iso8601, through: Date.current.iso8601, rows: rows, claim_period: 'Test period', external_reference: 'FILED-1'
        }
        assert_response :unprocessable_content
        assert_select '[role="status"]', 'Some costs were unchecked. Review the costs available to select before trying again.'
        assert_select "tr:has(input[value='EquipmentItem:#{@unit.id}']) input[type='checkbox'][checked]", count: 0
        assert_select "tr:has(input[value='EquipmentItem:#{unchanged.id}']) input[type='checkbox'][checked]", count: 1
        assert_not @unit.reload.icc_claimed?
        assert_not unchanged.reload.icc_claimed?
      end
    end
  end
end
