# frozen_string_literal: true

require 'application_system_test_case'

module Admin
  class DeliveryVisibilityTest < ApplicationSystemTestCase
    setup do
      @admin = create(:admin)
      @application = create(:application, :in_progress)
      @notification = create(:notification, recipient: @admin, actor: @admin, notifiable: @application,
                                            action: 'disability_certification_requested', created_at: 70.minutes.ago, metadata: { 'channel' => 'email' })
      @attempt = EmailDeliveryAttempt.create!(notification: @notification, origin: @application, application: @application,
                                              correlation_id: SecureRandom.uuid, destination: 'provider-with-long-name@example.test',
                                              recipient_key: EmailDeliveryAttempt.recipient_key('provider-with-long-name@example.test'),
                                              server_id: 'default', mail_action: 'CertifyingProfessionalMailer#request_certification',
                                              attempted_at: 1.hour.ago, accepted_at: 1.hour.ago, delivered_at: 50.minutes.ago,
                                              bounced_at: 40.minutes.ago, bounce_category: 'HardBounce', feedback_at: 40.minutes.ago)
    end

    test 'notification details work by keyboard in English and Spanish at narrow width' do
      sign_in(@admin, bypass_mfa_enrollment: true)
      visit notifications_path
      within("#notification_#{@notification.id}") do
        assert_text 'Bounced'
        assert_selector "summary[aria-label*='notification ##{@notification.id}']"
        open_details_with_keyboard(find('summary'))
        assert_text 'Permanent delivery failure'
        assert_text 'p***@example.test'
        assert_text 'Sent on'
        assert_no_text 'provider-with-long-name'
      end
      capture_delivery_screen('delivery-notification-keyboard-en')
      @admin.update!(locale: :es)
      page.current_window.resize_to(390, 844)
      visit notifications_path
      within("#notification_#{@notification.id}") do
        assert_selector "summary[aria-label*='notificación n.º #{@notification.id}']"
        open_details_with_keyboard(find('summary'))
        assert_text 'Rechazado'
        assert_text 'Fallo permanente de entrega'
        assert_text 'Enviado el'
      end
      assert_no_selector '.translation_missing'
      capture_delivery_screen('delivery-notification-mobile-es')
    ensure
      page.current_window.resize_to(1200, 800)
    end

    test 'application attention links to independent request lifecycle and delivery history' do
      @application.update_columns(certifying_professional_name: nil, certifying_professional_email: nil)
      form = create(:secure_request_form, application: @application, recipient: @application.user, sent_at: 70.minutes.ago)
      @attempt.update!(origin: form, delivery_owner: form.delivery_owner, recipient: form.recipient)
      sign_in(@admin, bypass_mfa_enrollment: true)
      visit admin_applications_path
      within("#application_#{@application.id}") do
        assert_link 'Delivery needs attention',
                    href: admin_application_path(@application, anchor: "secure_request_form_#{form.id}",
                                                               open_provider_info_requests: true)
        capture_delivery_screen('delivery-application-attention')
        click_link 'Delivery needs attention'
      end
      assert_current_path admin_application_path(@application), ignore_query: true
      assert_equal "secure_request_form_#{form.id}", URI.parse(page.current_url).fragment
      assert_selector "tr#secure_request_form_#{form.id} [data-delivery-status='bounced']"
      target_bounds = find("#secure_request_form_#{form.id}").evaluate_script('this.getBoundingClientRect().toJSON()')
      assert_operator target_bounds['bottom'], :>, 0
      assert_operator target_bounds['top'], :<, page.evaluate_script('window.innerHeight')
      assert_selector '[data-delivery-status="bounced"]', minimum: 1
      request_details = find('#secure-request-forms-section')
      open_details_with_keyboard(request_details.find('summary')) unless request_details[:open]
      open_details_with_keyboard(find('#secure-request-forms-section [data-delivery-status="bounced"] summary'))
      assert_text 'Requested on'
      assert_text 'Bounced'
      assert_predicate form.reload, :active?
      capture_delivery_screen('delivery-application-request-history')
    end

    test 'certification rejection attention opens the affected attempt alongside newer local delivery' do
      @application.update!(disability_certification_status: :rejected)
      @attempt.update!(bounced_at: nil)
      notification = create(:notification, notifiable: @application, action: 'disability_certification_rejected')
      attempt = EmailDeliveryAttempt.create!(notification: notification, origin: @application, application: @application,
                                             correlation_id: SecureRandom.uuid, destination: 'provider@example.test',
                                             recipient_key: EmailDeliveryAttempt.recipient_key('provider@example.test'),
                                             server_id: '23', mail_action: 'CertifyingProfessionalMailer#certification_rejected',
                                             attempted_at: 5.minutes.ago, bounced_at: 4.minutes.ago, bounce_category: 'HardBounce')
      create(:notification, notifiable: @application, action: 'disability_certification_requested', delivery_status: :queued)

      sign_in(@admin, bypass_mfa_enrollment: true)
      visit admin_applications_path
      within("#application_#{@application.id}") do
        assert_link 'Delivery needs attention', href: admin_application_path(@application, anchor: "email_delivery_attempt_#{attempt.id}")
        click_link 'Delivery needs attention'
      end
      target = find("#email_delivery_attempt_#{attempt.id}:focus")
      assert_equal "email_delivery_attempt_#{attempt.id}", URI.parse(page.current_url).fragment
      within(target) do
        assert_text 'Bounced'
        open_details_with_keyboard(find('summary'))
        assert_text 'Permanent delivery failure'
      end
      assert_text 'Waiting to send'
      capture_delivery_screen('delivery-certification-rejection-target')
    end

    private

    def capture_delivery_screen(label)
      @screenshot_artifact_label = label
      page.execute_script('window.scrollTo(0, 0)')
      increment_unique
      # rubocop:disable Lint/Debugger -- Required browser evidence artifacts.
      page.save_screenshot(image_path, full: true)
      page.save_page(image_path.sub(/\.png\z/, '.html'))
      # rubocop:enable Lint/Debugger
      write_screenshot_sidecar(image_path, label: label, html_saved: true)
      puts screenshot_log_message(image_path)
    ensure
      @screenshot_artifact_label = nil
    end

    def open_details_with_keyboard(summary)
      # Cuprite's element.send_keys clicks first, which would toggle details twice.
      summary.execute_script('this.focus()')
      assert summary.matches_css?(':focus')
      page.driver.browser.keyboard.type(:enter)
    end
  end
end
