# frozen_string_literal: true

require 'test_helper'

class MfaEnrollmentPolicyTest < ActionDispatch::IntegrationTest
  test 'requires admins to enroll MFA before accessing application pages' do
    admin = create(:admin)
    sign_in_for_integration_test(admin, bypass_mfa_enrollment: false)

    get admin_dashboard_path

    assert_redirected_to setup_two_factor_authentication_path
  end

  test 'requires trainers to enroll MFA before accessing application pages' do
    trainer = create(:trainer, locale: 'es')
    sign_in_for_integration_test(trainer, bypass_mfa_enrollment: false)

    get trainers_dashboard_path

    assert_redirected_to setup_two_factor_authentication_path
    assert_equal I18n.t('credential_setup.enrollment_needed', locale: :es), flash[:alert]
  end

  test 'requires evaluators to enroll MFA before accessing application pages' do
    evaluator = create(:evaluator)
    sign_in_for_integration_test(evaluator, bypass_mfa_enrollment: false)

    get evaluators_dashboard_path

    assert_redirected_to setup_two_factor_authentication_path
  end

  test 'requires vendors to enroll MFA before accessing application pages' do
    vendor = create(:vendor)
    sign_in_for_integration_test(vendor, bypass_mfa_enrollment: false)

    get vendor_portal_dashboard_path

    assert_redirected_to setup_two_factor_authentication_path
  end

  test 'allows required-role users without MFA to access MFA setup' do
    admin = create(:admin)
    sign_in_for_integration_test(admin, bypass_mfa_enrollment: false)

    get setup_two_factor_authentication_path

    assert_response :success
  end

  test 'forced password change notice uses global translation during MFA setup access' do
    admin = create(:admin, force_password_change: true)
    sign_in_for_integration_test(admin, bypass_mfa_enrollment: false)

    get setup_two_factor_authentication_path

    assert_redirected_to edit_password_path
    assert_equal I18n.t('controllers.application.check_password_change_required.password_security_change'),
                 flash[:notice]
    assert_no_match(/Translation missing/, flash[:notice])
  end

  test 'does not offer skip link to required-role users during MFA setup' do
    admin = create(:admin)
    sign_in_for_integration_test(admin, bypass_mfa_enrollment: false)

    get setup_two_factor_authentication_path

    assert_response :success
    assert_select 'p', text: I18n.t('credential_setup.required')
    assert_select 'a', text: I18n.t('credential_setup.later'), count: 0
  end

  test 'does not offer skip link to required-role temp-session users during MFA setup' do
    admin = create(:admin)
    admin.totp_credentials.create!(
      secret: ROTP::Base32.random_base32,
      nickname: 'Authenticator App',
      last_used_at: Time.current
    )

    post sign_in_path, params: {
      email: admin.email,
      password: 'password1234'
    }
    assert_redirected_to verify_method_two_factor_authentication_path(type: 'totp')

    get setup_two_factor_authentication_path(force: 'true')

    assert_response :success
    assert_select 'p', text: I18n.t('credential_setup.required')
    assert_select 'a', text: I18n.t('credential_setup.later'), count: 0
  end

  test 'adding a backup from the profile does not suggest setup is still required' do
    admin = create(:admin)
    create(:webauthn_credential, user: admin)
    sign_in_for_integration_test(admin, bypass_mfa_enrollment: false)

    get setup_two_factor_authentication_path(force: true)

    assert_response :success
    assert_select 'h1', text: I18n.t('credential_setup.backup')
    assert_select 'a[href=?]', new_credential_two_factor_authentication_path(type: 'webauthn'), count: 0
    assert_select 'a[href=?]', new_credential_two_factor_authentication_path(type: 'totp')
    assert_select 'a[href=?]', new_credential_two_factor_authentication_path(type: 'sms')
    assert_select 'a[href=?]', edit_profile_path(anchor: 'sign-in-methods'), text: I18n.t('credential_setup.manage')
    assert_select 'a', text: I18n.t('credential_setup.later'), count: 0
  end

  test 'backup setup links to profile when every sign-in method is already set up' do
    user = create(:constituent)
    create(:webauthn_credential, user: user)
    user.totp_credentials.create!(secret: ROTP::Base32.random, nickname: 'Authenticator')
    user.sms_credentials.create!(phone_number: '410-555-0147', verified_at: Time.current)
    sign_in_for_integration_test(user, bypass_mfa_enrollment: false)

    get setup_two_factor_authentication_path(force: true)

    assert_response :success
    assert_select 'h1', text: I18n.t('credential_setup.enabled')
    assert_select 'section[aria-labelledby="choose-2fa-heading"] article', count: 0
    assert_select 'a[href=?]', edit_profile_path(anchor: 'sign-in-methods'), text: I18n.t('credential_setup.manage')
  end

  test 'offers skip link to constituents during optional MFA setup' do
    constituent = create(:constituent)
    sign_in_for_integration_test(constituent, bypass_mfa_enrollment: false)

    get setup_two_factor_authentication_path

    assert_response :success
    assert_select 'a', text: I18n.t('credential_setup.later')
  end

  test 'allows constituents without MFA to access their dashboard' do
    constituent = create(:constituent)
    sign_in_for_integration_test(constituent, bypass_mfa_enrollment: false)

    get constituent_portal_dashboard_path

    assert_response :success
  end

  test 'keeps required-role users with pending SMS setup out of application pages' do
    admin = create(:admin)
    post sign_in_path, params: { contact: admin.email, password: 'password1234' }
    assert_redirected_to setup_two_factor_authentication_path

    assert_no_difference('SmsCredential.count') do
      post create_credential_two_factor_authentication_path(type: 'sms'), params: {
        phone_number: '555-123-4567'
      }
    end
    assert_redirected_to verify_pending_sms_credential_two_factor_authentication_path

    get admin_dashboard_path

    assert_redirected_to setup_two_factor_authentication_path
  end

  test 'keeps required-role users with legacy unverified SMS rows out of application pages' do
    admin = create(:admin)
    admin.sms_credentials.create!(
      phone_number: '555-123-4567',
      last_sent_at: Time.current
    )
    sign_in_for_integration_test(admin, bypass_mfa_enrollment: false)

    get admin_dashboard_path

    assert_redirected_to setup_two_factor_authentication_path
  end
end
