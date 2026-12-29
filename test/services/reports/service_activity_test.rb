# frozen_string_literal: true

require 'test_helper'

module Reports
  class ServiceActivityTest < ActiveSupport::TestCase
    test 'the evaluator gets visit and device credit while the admin gets submission credit' do
      admin = create(:admin)
      provider = create(:evaluator)
      create(:evaluation, :completed, evaluator: admin, provider:)
      report = ServiceActivity.new(Period.new(3))

      assert_equal({ provider.full_name => 1 }, report.appointments.fetch(:visits_by_staff))
      assert_equal [provider.full_name], report.devices.fetch(:recommended).map(&:first).uniq
      assert_equal [admin.full_name], report.timing.fetch(:reports_by_month).keys
    end

    test 'outstanding counts separate assignment, booking, and report work' do
      approved = create(:application, :approved, :with_all_proofs)
      approved.update!(training_requested_at: 4.months.ago, evaluation_requested_at: 4.months.ago)
      waiting_for_date = create(:application, :approved, :with_all_proofs, assigned_trainer: create(:trainer))
      waiting_for_date.update!(training_requested_at: 1.day.ago)

      constituent = create(:constituent)
      previous_date = (Policy.waiting_period_years + 1).years.ago.to_date
      previous_application = create(:application, :approved, :with_all_proofs, user: constituent, application_date: previous_date)
      current_application = create(:application, :approved, :with_all_proofs, user: constituent, application_date: Date.current)
      create(:evaluation, application: previous_application, evaluation_date: nil)
      create(:evaluation, application: current_application, evaluation_date: nil)
      create(:evaluation, :pending)
      create(:evaluation, :completed)
      create(:training_session, :requested)
      create(:training_session, :scheduled)
      create(:training_session, :completed)

      report = ServiceActivity.new(Period.new(3))

      assert_equal(
        {
          evaluations: { unassigned: 1, awaiting_date: 1, awaiting_report: 1 },
          training: { unassigned: 1, awaiting_date: 2, awaiting_report: 1 }
        },
        report.outstanding
      )
    end

    test 'rejection removes applications from every outstanding appointment count' do
      appointments = [
        create(:evaluation, evaluation_date: nil),
        create(:evaluation, status: :scheduled),
        create(:training_session, :requested),
        create(:training_session, :scheduled)
      ]
      report = ServiceActivity.new(Period.new(3))
      pending_counts = { unassigned: 0, awaiting_date: 1, awaiting_report: 1 }
      assert_equal({ evaluations: pending_counts, training: pending_counts }, report.outstanding)

      admin = create(:admin)
      appointments.each { |appointment| appointment.application.reject!(user: admin) }

      empty_counts = { unassigned: 0, awaiting_date: 0, awaiting_report: 0 }
      assert_equal({ evaluations: empty_counts, training: empty_counts }, report.outstanding)
    end

    test 'uses appointment, report, and booking dates for their own measures' do
      travel_to Time.zone.local(2026, 8, 20, 12) do
        appointment = create(:evaluation, :completed, appointment_completed_at: Time.zone.local(2026, 6, 29),
                                                      report_submitted_at: Time.zone.local(2026, 7, 3))
        admin = create(:admin)
        Event.create!(user: admin, auditable: appointment.application, action: 'evaluator_assigned',
                      metadata: { operation_id: appointment.assignment_operation_id }, created_at: Time.zone.local(2026, 5, 31))
        Event.create!(user: appointment.evaluator, auditable: appointment, action: 'evaluation_scheduled', created_at: Time.zone.local(2026, 6, 2))

        report = ServiceActivity.new(Period.new(3))
        name = appointment.evaluator.full_name
        assert_equal [1, 0, 0], report.appointments.fetch(:visits_by_month)
        assert_equal({ name => 1 }, report.appointments.fetch(:visits_by_staff))
        assert_equal({ name => [0, 1, 0] }, report.timing.fetch(:reports_by_month))
        assert_equal [[name, 4.0, 1]], report.timing.fetch(:report_delays)
        assert_equal 2.0, report.timing.fetch(:evaluation_booking)
        assert_nil report.timing.fetch(:training_booking)
        assert_equal appointment.recommended_products.size, report.devices.fetch(:recommended).sum(&:last)
      end
    end

    test 'counts repeat training only for a recorded unit covered earlier with the same person' do
      travel_to Time.zone.local(2026, 8, 20, 12) do
        equipment = create(:equipment_item)
        other_unit = create(:equipment_item, application: equipment.application, product: equipment.product)
        trainer = create(:trainer)
        provider = create(:trainer)
        first = create(:training_session, :completed, application: equipment.application, trainer:, provider:, product_trained_on: equipment.product,
                                                      completed_at: Time.zone.local(2026, 5, 10))
        first.equipment_items << equipment
        first.training_session_equipment_items.delivered_during_visit.create!(equipment_item: other_unit)
        repeat_session = create(:training_session, :completed, application: equipment.application, trainer:, provider:, product_trained_on: equipment.product,
                                                               completed_at: Time.zone.local(2026, 7, 10), duration_hours: 1.5)
        repeat_session.equipment_items << equipment
        repeat_session.training_session_equipment_items.delivered_during_visit.create!(
          equipment_item: create(:equipment_item, application: equipment.application)
        )
        new_session = create(:training_session, :completed, application: equipment.application, trainer:, provider:, product_trained_on: equipment.product,
                                                            completed_at: Time.zone.local(2026, 7, 11), duration_hours: 2)
        new_session.equipment_items << other_unit

        report = ServiceActivity.new(Period.new(3))
        assert_equal [0, 3.5, 0], report.appointments.fetch(:hours_by_month)
        assert_equal({ provider.full_name => 3.5 }, report.appointments.fetch(:hours_by_staff))
        assert_equal [[provider.full_name, equipment.product.name, 2]], report.devices.fetch(:trained)
        assert_equal [[provider.full_name, equipment.product.name, 1]], report.devices.fetch(:repeat_training)
      end
    end
  end
end
