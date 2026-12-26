# frozen_string_literal: true

module EmailStatusHelper
  def application_delivery_attention_path(application, attempt)
    origin = attempt.origin_type == 'Application' ? attempt : attempt.origin
    options = { anchor: dom_id(origin) }
    options[:open_provider_info_requests] = true if origin.is_a?(SecureRequestForm) && origin.kind_provider_info_request?
    admin_application_path(application.id, **options)
  end

  def delivery_visibility(record, locale: I18n.locale, diagnostics: true)
    attempts = record.email_delivery_attempts.sort_by(&:id)
    return ''.html_safe if attempts.empty? && record.is_a?(Notification) && DeliveryStatusPresenter.new(record).status == 'unknown'

    attempts = [nil] if attempts.empty?
    attempts += [nil] if attempts.compact.any? && record.is_a?(Notification) && record.local_delivery_outcome?
    safe_join(attempts.map do |attempt|
      render 'shared/delivery/status', presenter: DeliveryStatusPresenter.new(record, attempt: attempt, locale: locale), diagnostics: diagnostics
    end)
  end

  def delivery_status_badge(notification)
    presenter = DeliveryStatusPresenter.new(notification, attempt: notification.email_delivery_attempts.max_by(&:id))
    badge(presenter.label, presenter.badge_variant)
  end

  def delivery_status_text(notification, locale: I18n.locale)
    DeliveryStatusPresenter.new(notification, attempt: notification.email_delivery_attempts.max_by(&:id), locale: locale).label
  end

  def format_email_status(notification) = delivery_visibility(notification)
end
