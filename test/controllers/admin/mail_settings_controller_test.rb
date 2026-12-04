# frozen_string_literal: true

require 'test_helper'

module Admin
  class MailSettingsControllerTest < ActionDispatch::IntegrationTest
    setup do
      @admin = create(:admin)
      sign_in_for_integration_test(@admin, bypass_mfa_enrollment: true)
    end

    test 'shows mail settings page with global, channel, and topic controls' do
      get admin_mail_settings_path, headers: default_headers

      assert_response :success
      assert_select 'h1', text: 'Mail Settings'
      assert_select '#email-delivery h3', text: 'Sending is on'
      assert_select '#email-delivery [data-email-control=?]', EmailDelivery::GLOBAL_CONTROL
      assert_select '#email-delivery [data-email-control]', EmailDelivery::CONTROL_NAMES.size
      assert_select '#email-delivery #bulk-template-actions', count: 0
    end

    test 'non-admin cannot access mail settings' do
      sign_out
      sign_in_for_integration_test(create(:constituent))

      get admin_mail_settings_path, headers: default_headers

      assert_response :redirect
    end
  end
end
