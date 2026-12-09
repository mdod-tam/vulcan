# frozen_string_literal: true

require 'test_helper'

module Admin
  class EmailDeliveryControlsControllerTest < ActionDispatch::IntegrationTest
    setup do
      @admin = create(:admin)
      sign_in_for_integration_test(@admin, bypass_mfa_enrollment: true)
    end

    test 'turning a category off cancels its pending mail and leaves other categories on' do
      patch admin_email_delivery_control_path, headers: default_headers.merge('HTTP_REFERER' => admin_email_templates_url),
                                               params: { control: 'email.category.proof', enabled: false,
                                                         expected_enabled: true, operation_id: 'op-1' }

      assert_redirected_to admin_email_templates_path
      assert_match 'Proof is now off', flash[:notice]
      proof = FeatureFlag.find_by!(name: 'email.category.proof')
      assert_not proof.enabled
      assert_equal 1, proof.delivery_generation
      assert FeatureFlag.find_by!(name: 'email.category.voucher').enabled
    end

    test 'mail settings contains only global and channel controls' do
      get admin_mail_settings_path

      assert_response :success
      assert_select '#email-delivery [data-email-control]',
                    count: EmailDelivery::CHANNEL_CONTROLS.size + 1
      assert_select '#communication-categories', count: 0
    end

    test 'turning the master control off keeps each category setting' do
      patch admin_email_delivery_control_path, headers: default_headers,
                                               params: { control: EmailDelivery::ALL_CONTROL, enabled: false, operation_id: 'op-1' }

      assert_match 'Global sending is now off', flash[:notice]
      assert_not FeatureFlag.find_by!(name: EmailDelivery::ALL_CONTROL).enabled
      assert FeatureFlag.where(name: EmailDelivery::CONTROL_NAMES - [EmailDelivery::ALL_CONTROL]).all?(&:enabled)
    end

    test 'each channel confirmation describes the work it stops' do
      get admin_mail_settings_path

      { 'email' => /Email recovery/, 'sms' => /Sign-in and recovery texts will stop/,
        'letter' => /Letters awaiting download will be canceled/ }.each do |channel, effect|
        name = EmailDelivery::CHANNEL_CONTROLS.fetch(channel)
        assert_select "[data-email-control='#{name}'] form[data-turbo-confirm]" do |forms|
          assert_match effect, forms.sole['data-turbo-confirm']
        end
      end
    end

    test 'an unknown control name is refused without changes' do
      assert_no_difference('Event.count') do
        patch admin_email_delivery_control_path, headers: default_headers,
                                                 params: { control: 'vouchers_enabled', enabled: true, operation_id: 'op-1' }
      end

      assert_match 'Unknown email control', flash[:alert]
    end

    test 'a non-admin cannot change email controls' do
      sign_out
      sign_in_for_integration_test(create(:constituent))

      patch admin_email_delivery_control_path, headers: default_headers,
                                               params: { control: 'email.global', enabled: false, operation_id: 'op-1' }

      assert FeatureFlag.find_by!(name: 'email.global').enabled
    end

    %w[email.global email.category.proof].each do |name|
      test "a missing #{name} control reports misconfiguration without offering a toggle" do
        load_seeded_email_templates('application_notifications_proof_approved') if name == 'email.category.proof'
        FeatureFlag.find_by!(name: name).destroy!
        get(name == 'email.category.proof' ? admin_email_templates_path : admin_mail_settings_path)

        assert_select "[data-email-control='#{name}']" do
          label = name == EmailDelivery::GLOBAL_CONTROL ? 'Email - Configuration error' : 'Configuration error'
          assert_select 'span', text: label
          assert_select 'form', count: 0
          assert_select 'button', count: 0
        end

        assert_no_difference ['FeatureFlag.count', 'Event.count'] do
          patch admin_email_delivery_control_path, headers: default_headers,
                                                   params: { control: name, enabled: true, operation_id: SecureRandom.uuid }
        end

        assert_redirected_to admin_mail_settings_path(anchor: 'email-delivery')
        assert_match 'could not be changed', flash[:alert]
        assert_not FeatureFlag.exists?(name: name)
      end
    end
  end
end
