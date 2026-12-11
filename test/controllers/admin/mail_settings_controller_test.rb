# frozen_string_literal: true

require 'test_helper'

module Admin
  class MailSettingsControllerTest < ActionDispatch::IntegrationTest
    setup do
      @admin = create(:admin)
      sign_in_for_integration_test(@admin, bypass_mfa_enrollment: true)
    end

    test 'shows global and channel sending controls' do
      get admin_mail_settings_path, headers: default_headers

      assert_response :success
      assert_select 'h1', text: 'Mail Settings'
      assert_select 'nav[aria-label="Email administration"] a[href=?]', admin_mail_settings_path, text: 'Mail Settings'
      assert_select '#email-delivery [data-email-control]', EmailDelivery::CHANNEL_CONTROLS.size + 1
      assert_select '[data-email-control^="email.category."]', count: 0
    end

    test 'non-admin cannot access mail settings' do
      sign_out
      sign_in_for_integration_test(create(:constituent))

      get admin_mail_settings_path, headers: default_headers

      assert_redirected_to root_url
    end
  end
end
