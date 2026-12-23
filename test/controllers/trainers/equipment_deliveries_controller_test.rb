# frozen_string_literal: true

require 'test_helper'

module Trainers
  class EquipmentDeliveriesControllerTest < ActionDispatch::IntegrationTest
    setup do
      ensure_system_audit_actor!
      @trainer = create(:trainer)
      @application = create(:application, :approved, :with_all_proofs, alternate_contact_email: 'alternate@example.test', assigned_trainer: @trainer)
      sign_in_for_controller_test(@trainer, bypass_mfa_enrollment: true)
    end

    test 'only eligible device assignments expose delivery contact after MAT hands off the device without granting application access' do
      direct = create(:equipment_item, application: @application, shipped_at: Date.yesterday, carrier: 'ups', tracking_number: 'DIRECT-DEVICE')
      visit = create(:training_session, application: @application, trainer: @trainer)
      handed_off = office_item(@trainer, handed_off_at: 1.day.ago)
      in_office = office_item(@trainer)
      other = office_item(create(:trainer), handed_off_at: 1.day.ago)
      delivered = office_item(@trainer, handed_off_at: 1.day.ago, delivered_on: Date.current)

      get trainers_equipment_deliveries_path

      assert_response :success
      assert_includes response.headers['Cache-Control'], 'no-store'
      [direct, in_office, other, delivered].each { |item| assert_select "#equipment_item_#{item.id}", count: 0 }
      assert_select "#equipment_item_#{handed_off.id}", text: /Handed to you by MAT/
      assert_select "a[href='mailto:#{@application.user.email}']"
      assert_select 'a[href=?]', trainers_training_session_path(visit, anchor: 'session-actions'), text: 'Schedule training'
      assert_select 'form[action*=equipment_deliveries]', count: 0
      assert_select "a[href='#{admin_application_path(@application)}']", count: 0
      assert_not_includes response.body, @application.alternate_contact_email
    end

    test 'equipment without current training coverage does not expose delivery contacts' do
      office_item(@trainer, handed_off_at: 1.day.ago)
      @application.update!(assigned_trainer: create(:trainer))

      get trainers_equipment_deliveries_path

      assert_response :success
      assert_select 'li[id^=equipment_item_]', count: 0
      assert_not_includes response.body, @application.user.email
    end

    test 'the pickup notice links to devices ready for this trainer without exposing constituent contacts' do
      other_trainer = create(:trainer)
      @application.update!(assigned_trainer: other_trainer)
      pickup = office_item(@trainer)
      other_pickup = office_item(other_trainer)
      staff_delivery = office_item(@trainer, trainer_handoff_method: :staff_delivery)
      inbound = office_item(@trainer, mat_received_at: nil, trainer_handoff_method: nil, trainer_handoff_planned_at: nil)
      notice = Notification.create!(notifiable: @application, recipient: @trainer, action: 'equipment_pickup_ready',
                                    metadata: { equipment_item_id: pickup.id, handoff_planned_at: pickup.trainer_handoff_planned_at.iso8601(6) })
      message = Nokogiri::HTML.fragment(notice.message(@trainer))
      assert_equal trainers_equipment_deliveries_path(anchor: 'ready-for-pickup'), message.at_css('a')['href']

      get trainers_equipment_deliveries_path

      assert_response :success
      assert_select '#ready-for-pickup h2', text: 'Ready for pickup at MAT'
      assert_select '#ready-for-pickup p', text: /#{Regexp.escape(ProgramContact.office_address)}/
      assert_select "#pickup_equipment_item_#{pickup.id}", text: /#{Regexp.escape(pickup.product.name)}/
      [other_pickup, staff_delivery, inbound].each { |item| assert_select "#pickup_equipment_item_#{item.id}", count: 0 }
      assert_not_includes response.body, @application.user.email
      assert_not_includes response.body, @application.user.full_name

      pickup.update!(trainer_handed_off_at: Time.current)
      assert_equal 'Equipment pickup is no longer pending.', notice.message(@trainer)
    end

    test 'an administrator follows their own pickup notice and sees generic copy for other pickups' do
      recipient = create(:admin)
      pickup = office_item(recipient)
      notice = Notification.create!(notifiable: @application, recipient:, action: 'equipment_pickup_ready',
                                    metadata: { equipment_item_id: pickup.id, handoff_planned_at: pickup.trainer_handoff_planned_at.iso8601(6) })

      own_message = Nokogiri::HTML.fragment(notice.message(recipient))
      other_message = Nokogiri::HTML.fragment(notice.message(create(:admin)))
      assert_equal trainers_equipment_deliveries_path(anchor: 'ready-for-pickup'), own_message.at_css('a')['href']
      assert_equal 'MAT equipment pickup', other_message.text
      assert_nil other_message.at_css('a')
    end

    test 'Spanish pickup copy stays generic before and after the recipient loses training access' do
      admin = create(:admin)
      recipient = create(:evaluator, locale: 'es')
      create(:role_capability, user: recipient, capability: 'can_train')
      item = office_item(recipient, trainer_handoff_method: nil, trainer_handoff_planned_at: nil)
      Equipment::OfficeHandoff.new(item:, actor: admin).plan!(method: 'pickup', expected_version: item.lock_version)
      notice = Notification.find_by!(notifiable: @application, recipient:, action: 'equipment_pickup_ready')
      mail = EquipmentShipmentMailer.pickup_ready(@application, notice).message
      body = decoded_text_part(mail)
      link = Nokogiri::HTML5(mail.html_part.decoded).at_css('a')
      assert_equal 'Ver su lista de equipos para recoger', link.text
      assert_includes body, link['href']

      assert_includes body, 'Hay equipo listo para recoger'
      assert_includes body, trainers_equipment_deliveries_path(locale: 'es', anchor: 'ready-for-pickup')
      assert_not_includes body, @application.user.full_name
      assert_not_includes body, @application.user.email
      assert_includes notice.message(recipient), 'Equipos listos para recoger en MAT'

      intent = Users::CapabilityWriter::Intent.revoke('can_train')
      result = Users::CapabilityWriter.call(actor: admin, user: recipient, intent:, operation_id: SecureRandom.uuid)
      assert result.changed?, result.message
      assert_equal 'La recogida del equipo ya no está pendiente.', notice.message(recipient.reload)
      assert_raises(ApplicationMailer::DeliverySkipped) { EquipmentShipmentMailer.pickup_ready(@application, notice.reload).message }
    end

    test 'a scheduled visit or an admin financial evidence edit cannot stand in for a completed report' do
      visit = create(:training_session, :scheduled, application: @application, trainer: @trainer)
      item = office_item(@trainer, handed_off_at: 1.day.ago)
      date = { delivered_on: Date.current }

      assert_raises(Equipment::Conflict) do
        Icanconnect::FilingWriter.new(actor: @trainer).update_evidence!(
          record: item, attributes: date, lock_version: item.lock_version, delivery_session: visit
        )
      end
      assert_raises(Equipment::Conflict) do
        Icanconnect::FilingWriter.new(actor: create(:admin)).update_evidence!(
          record: item, attributes: date, lock_version: item.lock_version
        )
      end
      assert_nil item.reload.delivered_on
    end

    private

    def office_item(trainer, handed_off_at: nil, delivered_on: nil, **overrides)
      address = ProgramContact::OFFICE_ADDRESS_FIELDS.transform_keys { |key| :"shipping_#{key}" }
      attributes = address.merge(application: @application, shipping_destination: :mat_office,
                                 shipped_at: Date.yesterday, tracking_number: 'OFFICE-DEVICE', handoff_trainer: trainer,
                                 mat_received_at: 1.day.ago, trainer_handoff_planned_at: 1.day.ago,
                                 trainer_handed_off_at: handed_off_at, trainer_handoff_method: :pickup, delivered_on:)
      create(:equipment_item, **attributes, **overrides)
    end
  end
end
