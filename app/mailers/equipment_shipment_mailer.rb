# frozen_string_literal: true

class EquipmentShipmentMailer < ApplicationMailer
  helper EquipmentHelper

  def shipped(application, notice)
    item = shipment_item!(application, notice)

    contact = Applications::ContactContext.new(application: application)
    unless item.ship_to_constituent? && contact.email_owner&.id == notice.recipient_id &&
           notice.metadata['contact_key'] == Equipment::ShipmentNotice.contact_key(contact)
      raise DeliverySkipped.new(reason: :delivery_identity_changed)
    end

    @corrected = notice.metadata['corrected']
    @locale = normalize_locale(contact.email_locale) || I18n.default_locale
    @greeting = copy(:greeting, name: contact.email_owner.first_name)
    @intro = shipment_intro(application, contact.email_owner, item)
    @help = copy(:help, email: ProgramContact.support_email)
    @signature = copy(:signature)
    address = record_delivery_contact(contact.email, recipient: application.user, owner: contact.email_owner)
    tracking_message(item, address, copy(@corrected ? :corrected_subject : :subject))
  end

  def pickup_ready(application, notice)
    trainer = notice.recipient
    item = Equipment::OfficeHandoff.pickup_for_notice(trainer, application_id: application.id, metadata: notice.metadata)
    unless item && trainer.real_email? && notice.metadata['contact_key'] == Equipment::ShipmentNotice.trainer_contact_key(trainer)
      raise DeliverySkipped.new(reason: :delivery_identity_changed)
    end

    @locale = resolve_template_locale(recipient: trainer)
    pickup_url = trainers_equipment_deliveries_url(locale: @locale, anchor: 'ready-for-pickup')
    body = [copy(:greeting, name: trainer.first_name),
            copy(:pickup_intro, address: ProgramContact.office_address),
            [copy(:pickup_link), pickup_url].join("\n"),
            copy(:pickup_help, email: ProgramContact.support_email), copy(:signature)].join("\n\n")
    options = { to: recipient_email_for(trainer, own_email: true), subject: copy(:pickup_subject), message_stream: 'notifications' }
    mail_with_text_body(options, body, links: { pickup_url: pickup_url }, locale: @locale)
  end

  private

  def shipment_item!(application, notice)
    item = application.equipment_items.active.find_by(id: notice.metadata['equipment_item_id'])
    return item if application.status_approved? && item&.shipped_at? && notice.metadata['package_key'] == Equipment::ShipmentNotice.package_key(item)

    raise DeliverySkipped.new(reason: :delivery_identity_changed)
  end

  def tracking_message(item, address, subject)
    @tracking_item = item
    @carrier = EquipmentItem::CARRIERS[item.carrier] unless item.carrier == 'other'
    mail(to: address, subject: subject, message_stream: 'notifications') do |format|
      format.text { render plain: [@greeting, @intro, tracking_line(item), @help, @signature].join("\n\n") }
      format.html { render :shipped }
    end
  end

  def tracking_line(item)
    carrier = EquipmentItem::CARRIERS[item.carrier] unless item.carrier == 'other'
    tracking = [item.tracking_number, ("(#{carrier})" if carrier)].compact.join(' ')
    "#{copy(:tracking_label)} — #{tracking}"
  end

  def shipment_intro(application, recipient, item)
    values = { date: I18n.l(item.shipped_at, format: :long, locale: @locale), name: application.user.first_name }
    key = recipient.id == application.user_id ? :intro : :guardian_intro
    copy(@corrected ? "corrected_#{key}" : key, **values)
  end

  def copy(key, **variables)
    I18n.t("equipment_shipping.#{key}", locale: @locale, **variables)
  end
end
