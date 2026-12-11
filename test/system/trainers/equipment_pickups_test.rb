# frozen_string_literal: true

require 'application_system_test_case'

module Trainers
  class EquipmentPickupsTest < ApplicationSystemTestCase
    test 'the pickup notice opens instructions while the plan is active' do
      admin = create(:admin)
      trainer = create(:trainer, locale: 'en')
      application = create(:application, :approved, :with_all_proofs, application_date: Date.current)
      item = create(:equipment_item, **ProgramContact.office_shipping_snapshot.symbolize_keys, application:, shipping_destination: :mat_office,
                                                                                               handoff_trainer: trainer, shipped_at: Date.yesterday, tracking_number: 'AT-MAT', mat_received_at: 1.hour.ago)
      handoff = Equipment::OfficeHandoff.new(item:, actor: admin)
      handoff.plan!(method: 'pickup', expected_version: item.lock_version)
      notice = Notification.find_by!(notifiable: application, recipient: trainer, action: 'equipment_pickup_ready')
      system_test_sign_in(trainer, bypass_mfa_enrollment: true)
      visit trainers_dashboard_path
      within '#trainer-summary-heading + ul + div' do
        assert_link 'Equipment to deliver (0)'
        find_link('Ready for pickup at MAT (1)').send_keys(:enter)
      end
      assert_selector '#ready-for-pickup:focus'
      assert_text "#{item.product.name} ##{item.id}"

      visit notifications_path(scope: 'all')
      assert_link 'Back to Dashboard', href: trainers_dashboard_path, exact: true
      assert_selector 'main', count: 1
      take_screenshot('trainer-pickup-notice', html: true, full: true)

      within "#notification_#{notice.id}" do
        find_link('Ready for pickup at MAT').send_keys(:enter)
      end
      assert_selector '#ready-for-pickup:focus'
      within '#ready-for-pickup' do
        assert_text ProgramContact.office_address
        assert_text "#{item.product.name} ##{item.id}"
        assert_no_text application.user.full_name
      end
      assert_no_link href: "mailto:#{application.user.email}"
      take_screenshot('trainer-pickup-instructions', html: true, full: true)

      page.current_window.resize_to(390, 844)
      assert_no_horizontal_overflow
      take_screenshot('trainer-pickup-instructions-narrow', html: true, full: true)

      handoff.cancel_plan!(expected_version: item.lock_version)
      visit notifications_path(scope: 'all')
      within "#notification_#{notice.id}" do
        assert_text 'Equipment pickup is no longer pending.'
        assert_no_link 'Ready for pickup at MAT'
      end
      take_screenshot('trainer-pickup-canceled-notice', html: true, full: true)
      visit trainers_dashboard_path
      assert_no_link 'Ready for pickup at MAT (1)'
    ensure
      page.current_window.resize_to(1200, 800)
    end
  end
end
