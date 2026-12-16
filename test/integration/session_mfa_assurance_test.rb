# frozen_string_literal: true

require 'test_helper'

class SessionMfaAssuranceTest < ActionDispatch::IntegrationTest
  PASSWORD = 'password1234'

  test 'factor enrollment in one browser leaves both password-only sessions restricted until each verifies' do
    staff = create(:admin)

    freeze_time do
      first = password_sign_in(staff)
      second = password_sign_in(staff)
      [first, second].each do |browser|
        browser.assert_redirected_to setup_two_factor_authentication_path
        browser.get admin_dashboard_path
        browser.assert_redirected_to setup_two_factor_authentication_path
      end
      assert_equal 2, staff.sessions.count

      second.get new_credential_two_factor_authentication_path(type: 'totp')
      metadata = second.request.session.fetch(TwoFactorAuth::SESSION_KEYS.fetch(:metadata))
      totp = ROTP::TOTP.new(metadata.with_indifferent_access.fetch(:secret))
      second.post create_credential_two_factor_authentication_path(type: 'totp'), params: { code: totp.now }
      second.assert_redirected_to credential_success_two_factor_authentication_path(type: 'totp')

      step_up = new_reauthentication_path(return_to: admin_dashboard_path)
      first.get admin_dashboard_path
      first.assert_redirected_to step_up
      first.follow_redirect!
      first.assert_select 'h1', text: I18n.t('reauthentication.title')
      first.get session_activity_path, as: :json
      first.assert_response :forbidden
      assert_equal({ 'error' => 'mfa_required', 'redirect_url' => step_up }, first.response.parsed_body)
      first.get edit_password_path
      first.assert_redirected_to new_reauthentication_path(return_to: edit_password_path)

      travel 30.seconds
      reauthenticate(second, totp)
      second.get admin_dashboard_path
      second.assert_response :success

      first.get admin_dashboard_path
      first.assert_redirected_to step_up
      assert_equal 1, staff.sessions.where(mfa_verified_security_version: staff.reload.security_version).count

      travel 30.seconds
      reauthenticate(first, totp)
      first.get admin_dashboard_path
      first.assert_response :success
    end
  end

  test 'a session with MFA must verify again after a capability grant or a role change' do
    staff = create(:trainer)
    operator = create(:admin)
    totp = ROTP::TOTP.new(ROTP::Base32.random)
    staff.totp_credentials.create!(secret: totp.secret, nickname: 'Authenticator', last_used_at: 1.minute.ago)

    freeze_time do
      browser = password_sign_in(staff)
      browser.assert_redirected_to verify_method_two_factor_authentication_path(type: 'totp')
      browser.post process_verification_two_factor_authentication_path(type: 'totp'), params: { code: totp.now }
      browser.get trainers_dashboard_path
      browser.assert_response :success

      grant = Users::CapabilityWriter.call(actor: operator, user: staff, operation_id: SecureRandom.uuid,
                                           intent: Users::CapabilityWriter::Intent.grant('can_evaluate'), **freshly_authenticated_session(operator))
      assert_predicate grant, :changed?
      browser.get evaluators_dashboard_path
      browser.assert_redirected_to new_reauthentication_path(return_to: evaluators_dashboard_path)

      travel 30.seconds
      reauthenticate(browser, totp, destination: evaluators_dashboard_path)
      browser.get evaluators_dashboard_path
      browser.assert_response :success

      result = Users::CapabilityWriter.call(actor: operator, user: staff, operation_id: SecureRandom.uuid,
                                            intent: Users::CapabilityWriter::Intent.change_role(Users::Administrator),
                                            **freshly_authenticated_session(operator))
      assert_predicate result, :changed?
      browser.get admin_dashboard_path
      browser.assert_redirected_to new_reauthentication_path(return_to: admin_dashboard_path)

      travel 30.seconds
      reauthenticate(browser, totp)
      browser.get admin_dashboard_path
      browser.assert_response :success
    end
  end

  private

  def password_sign_in(user)
    open_session.tap { |browser| browser.post sign_in_path, params: { email: user.email, password: PASSWORD } }
  end

  def reauthenticate(browser, totp, destination: admin_dashboard_path)
    browser.post reauthentication_path,
                 params: { password: PASSWORD, factor_type: 'totp', code: totp.now, return_to: destination }
    browser.assert_redirected_to destination
  end
end
