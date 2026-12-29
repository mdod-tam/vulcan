# frozen_string_literal: true

require 'test_helper'

class AccountRecoveryControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = create(:user)
    @admin = create(:admin)
    @system_audit_actor = User.find_by(email: PublicAuditActor::SYSTEM_AUDIT_EMAIL) ||
                          create(:admin, email: PublicAuditActor::SYSTEM_AUDIT_EMAIL)
    @webauthn_credential = setup_webauthn_credential_for(@user)
  end

  test 'should get new recovery form' do
    get lost_security_key_path
    assert_response :success

    assert_select 'form'
    assert_select 'input[name=?]', 'contact'
    assert_select 'textarea' # details field
    # The submit control is either a button or an input.
    assert(css_select('button[type=submit]').any? || css_select('input[type=submit]').any?,
           'Form must have a submit button or input')
  end

  test 'recovery form uses request locale and recovery-specific copy' do
    get lost_security_key_path(locale: 'es')

    assert_response :success
    assert_select 'strong', I18n.t('portal_self_service.account_recovery.note_label', locale: :es)
    assert_includes response.body, I18n.t('portal_self_service.account_recovery.contact_hint', locale: :es)
    assert_select 'label[for=account-recovery-contact]', I18n.t('portal_self_service.account_recovery.contact', locale: :es)
    assert_select 'textarea[aria-describedby=account-recovery-details-hint]'
    assert_select '#account-recovery-details-hint', I18n.t('portal_self_service.account_recovery.details_hint', locale: :es)
    assert_select 'input[name=?][value=?]', 'locale', 'es'
    assert_not_includes response.body, I18n.t('portal_self_service.contact_hint', locale: :es)
  end

  test 'should create recovery request for existing user' do
    assert_difference('RecoveryRequest.count', 1) do
      post request_security_key_reset_path, params: {
        contact: @user.email,
        details: 'I lost my security key during travel'
      }
    end

    assert_redirected_to account_recovery_confirmation_path

    recovery_request = RecoveryRequest.last
    assert_equal @user.id, recovery_request.user_id
    assert_equal 'pending', recovery_request.status
    assert_equal 'I lost my security key during travel', recovery_request.details
    assert_not_nil recovery_request.ip_address
    assert_not_nil recovery_request.user_agent
  end

  test 'recovery submission locks only the requester, not every admin recipient' do
    locked_user = @user.reload
    User.expects(:lock_for_merge_integrity!).with(@user.id).returns({ @user.id => locked_user })

    assert_difference('RecoveryRequest.count', 1) do
      post request_security_key_reset_path, params: {
        contact: @user.email,
        details: 'Verify the narrow merge-integrity lock boundary'
      }
    end
  end

  test 'recovery request preserves request locale through confirmation' do
    assert_difference('RecoveryRequest.count', 1) do
      post request_security_key_reset_path, params: {
        contact: @user.email,
        details: 'I lost my security key during travel',
        locale: 'es'
      }
    end

    assert_redirected_to account_recovery_confirmation_path(locale: 'es')

    follow_redirect!
    assert_select 'h1', I18n.t('portal_self_service.account_recovery.confirmation_title', locale: :es)
    assert_includes response.body, I18n.t('portal_self_service.account_recovery.confirmation_body', locale: :es)
  end

  test 'should create recovery request for email-backed user via phone contact' do
    assert @user.real_email?
    assert @user.real_phone?

    assert_difference('RecoveryRequest.count', 1) do
      post request_security_key_reset_path, params: {
        contact: @user.phone,
        details: 'Lost key; submitting phone on file for email-backed account'
      }
    end

    assert_redirected_to account_recovery_confirmation_path

    recovery_request = RecoveryRequest.last
    assert_equal @user.id, recovery_request.user_id
    assert_equal 'pending', recovery_request.status
    assert_equal 'Lost key; submitting phone on file for email-backed account', recovery_request.details
  end

  test 'stale requests cannot be approved and do not prevent a new recovery request' do
    stale = create(:recovery_request, user: @user, status: 'pending', created_at: 25.hours.ago)
    assert_not stale.pending?
    assert_difference('RecoveryRequest.count', 1) do
      post request_security_key_reset_path, params: { contact: @user.email, details: 'Lost key' }
    end
    assert_equal 'expired', stale.reload.status
    assert @user.recovery_requests.pending.sole.pending?
  end

  test 'coalesces duplicate pending recovery requests without duplicate admin notifications' do
    create(:recovery_request, user: @user, status: 'pending')

    assert_no_difference('RecoveryRequest.count') do
      assert_no_difference -> { Notification.where(action: 'security_key_recovery_requested').count } do
        post request_security_key_reset_path, params: {
          contact: @user.phone,
          details: 'Repeat while pending'
        }
      end
    end

    assert_redirected_to account_recovery_confirmation_path
  end

  test 'allows new recovery request after prior request is resolved' do
    create(:recovery_request, :approved, user: @user)

    assert_difference('RecoveryRequest.count', 1) do
      post request_security_key_reset_path, params: {
        contact: @user.email,
        details: 'New request after approval'
      }
    end

    assert_redirected_to account_recovery_confirmation_path
    assert_equal 'pending', RecoveryRequest.order(:created_at).last.status
  end

  test 'rate limits new recovery requests per user and ip' do
    old_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    limit = 2
    set_auth_rate_limit_policy('account_recovery_rate_limit_ip', 10)
    set_auth_rate_limit_policy('account_recovery_rate_limit_contact_ip', 10)
    set_auth_rate_limit_policy('account_recovery_rate_limit_user_ip', limit)
    set_auth_rate_limit_policy('account_recovery_rate_period', 1)

    limit.times do |i|
      RecoveryRequest.where(user: @user).update_all(status: 'approved', resolved_at: Time.current, resolved_by_id: @admin.id)

      assert_difference('RecoveryRequest.count', 1) do
        post request_security_key_reset_path, params: {
          contact: @user.email,
          details: "Attempt #{i}"
        }
      end
    end

    RecoveryRequest.where(user: @user).update_all(status: 'approved', resolved_at: Time.current, resolved_by_id: @admin.id)

    assert_no_difference('RecoveryRequest.count') do
      post request_security_key_reset_path, params: {
        contact: @user.email,
        details: 'Over limit'
      }
    end

    assert_equal 1, Event.where(action: 'security_key_recovery_request_rate_limited', auditable: @user).count
    event = @user.audit_events.find_by!(action: 'security_key_recovery_request_rate_limited')
    assert_equal @system_audit_actor, event.user
    assert_equal @user, event.auditable
    assert_equal 'public_unauthenticated', event.metadata['public_audit_actor']
    assert_budget_prefix_present('auth_rate_limit:account_recovery:user_ip:')
    assert_budget_prefix_absent('security_key_recovery:')
  ensure
    Rails.cache = old_cache
  end

  test 'rate limits unmatched recovery contacts without storing raw identifier' do
    old_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    contact = "unknown-#{SecureRandom.hex(4)}@example.com"
    User.expects(:system_user).never
    set_auth_rate_limit_policy('account_recovery_rate_limit_ip', 10)
    set_auth_rate_limit_policy('account_recovery_rate_limit_contact_ip', 2)
    set_auth_rate_limit_policy('account_recovery_rate_limit_user_ip', 10)
    set_auth_rate_limit_policy('account_recovery_rate_period', 1)

    2.times do
      assert_no_difference('RecoveryRequest.count') do
        post request_security_key_reset_path, params: {
          contact: contact,
          details: 'Unknown repeated recovery'
        }
      end
    end

    assert_difference -> { Event.where(action: 'security_key_recovery_unmatched_rate_limited').count }, 1 do
      assert_no_difference('RecoveryRequest.count') do
        post request_security_key_reset_path, params: {
          contact: contact,
          details: 'Unknown over limit'
        }
      end
    end

    event = Event.where(action: 'security_key_recovery_unmatched_rate_limited').last
    assert_equal @system_audit_actor, event.user
    assert_equal 'contact_ip', event.metadata['rate_limit_scope']
    assert event.metadata['request_ip_digest'].present?
    assert event.metadata['submitted_contact_digest'].present?
    assert_not_includes event.metadata.values.join(' '), contact
    assert_budget_prefix_present('auth_rate_limit:account_recovery:contact_ip:')
    assert_budget_prefix_absent('security_key_recovery')
  ensure
    Rails.cache = old_cache
  end

  test 'missing system actor preserves recovery throttling without attributing the attempt to the account holder' do
    old_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    Current.set(user: @system_audit_actor) do
      @system_audit_actor.update!(email: 'unconfigured-audit@example.test')
    end
    set_auth_rate_limit_policy('account_recovery_rate_limit_ip', 10)
    set_auth_rate_limit_policy('account_recovery_rate_limit_contact_ip', 10)
    set_auth_rate_limit_policy('account_recovery_rate_limit_user_ip', 1)
    set_auth_rate_limit_policy('account_recovery_rate_period', 1)
    post request_security_key_reset_path, params: { contact: @user.email, details: 'Lost key' }

    logs = capture_rails_logs do
      assert_no_difference ['RecoveryRequest.count', 'User.count'] do
        assert_no_difference -> { Event.where(action: 'security_key_recovery_request_rate_limited').count } do
          post request_security_key_reset_path, params: { contact: @user.email, details: 'Repeated request' }
        end
      end
    end

    assert_redirected_to account_recovery_confirmation_path
    assert_includes logs, '"event":"public_audit_failure"'
    assert_includes logs, '"reason":"system_audit_actor_missing"'
    assert_includes logs, '"purpose":"security_key_recovery_request_rate_limited"'
    assert_predicate PublicAuditActor, :recent_failure?
    assert_not_includes logs, @user.email
  ensure
    Rails.cache = old_cache
  end

  test 'should not create recovery request for phone-only record' do
    phone = '410-555-0210'
    create_paper_no_email_constituent(phone: phone, phone_type: 'text',
                                      first_name: 'Phone', last_name: 'OnlyRecovery')

    assert_no_difference('RecoveryRequest.count') do
      post request_security_key_reset_path, params: {
        contact: phone,
        details: 'Lost key'
      }
    end

    assert_redirected_to account_recovery_confirmation_path
  end

  test 'should still redirect to confirmation page for non-existent user' do
    assert_no_difference('RecoveryRequest.count') do
      post request_security_key_reset_path, params: {
        contact: 'nonexistent@example.com',
        details: 'Test details'
      }
    end

    # The same confirmation response prevents email enumeration.
    assert_redirected_to account_recovery_confirmation_path
  end

  test 'should create record-only admin notification when request created' do
    assert_no_enqueued_jobs only: EmailDelivery::MailDeliveryJob do
      assert_difference -> { Notification.where(action: 'security_key_recovery_requested', recipient: @admin).count }, 1 do
        post request_security_key_reset_path, params: {
          contact: @user.email,
          details: 'Test notification'
        }
      end
    end

    notification = Notification.where(action: 'security_key_recovery_requested', recipient: @admin).last
    assert_equal RecoveryRequest.last, notification.notifiable
    assert_equal @user, notification.actor
    assert_equal RecoveryRequest.last.id, notification.metadata['recovery_request_id']
    assert_equal @user.mfa_account_name, notification.metadata['requester_identifier']
    assert_nil notification.delivery_status
  end

  test 'should not create admin notification for non-existent user' do
    assert_no_difference -> { Notification.where(action: 'security_key_recovery_requested').count } do
      post request_security_key_reset_path, params: {
        contact: 'nonexistent@example.com',
        details: 'Test notification'
      }
    end
  end

  test 'should render confirmation page' do
    get account_recovery_confirmation_path
    assert_response :success

    assert_select 'h1', I18n.t('portal_self_service.account_recovery.confirmation_title')
    assert_includes response.body, I18n.t('portal_self_service.account_recovery.confirmation_body')
    assert_no_match(/check your email/i, response.body)
    assert_select 'a[href=?]', sign_in_path
  end

  test 'does not leave pending recovery request when admin notification raises' do
    NotificationService.expects(:create_and_deliver!)
                       .once
                       .raises(StandardError.new('notification failed'))

    assert_no_difference('RecoveryRequest.count') do
      post request_security_key_reset_path, params: {
        contact: @user.email,
        details: 'Notification exception should roll back pending request'
      }
    end

    assert_equal 1, Event.where(action: 'security_key_recovery_request_failed', auditable: @user).count
    event = @user.audit_events.find_by!(action: 'security_key_recovery_request_failed')
    assert_equal @system_audit_actor, event.user
    assert_equal @user, event.auditable
    assert_equal 'public_unauthenticated', event.metadata['public_audit_actor']
    assert_redirected_to account_recovery_confirmation_path
  end

  test 'does not leave pending recovery request when admin notification returns nil' do
    NotificationService.expects(:create_and_deliver!)
                       .once
                       .returns(nil)

    assert_no_difference('RecoveryRequest.count') do
      post request_security_key_reset_path, params: {
        contact: @user.email,
        details: 'Notification nil return should roll back pending request'
      }
    end

    assert_redirected_to account_recovery_confirmation_path
  end

  test 'handles RecordNotUnique during create as coalesced duplicate pending' do
    RecoveryRequest.any_instance.stubs(:save!).raises(ActiveRecord::RecordNotUnique.new('duplicate pending key'))

    assert_no_difference('RecoveryRequest.count') do
      post request_security_key_reset_path, params: {
        contact: @user.email,
        details: 'Concurrent duplicate pending'
      }
    end

    assert_redirected_to account_recovery_confirmation_path
  end

  test 'should handle missing contact parameter' do
    assert_no_difference('RecoveryRequest.count') do
      post request_security_key_reset_path, params: {
        details: 'Missing contact parameter test'
      }
    end

    assert_redirected_to account_recovery_confirmation_path
  end

  test 'does not require authentication for recovery actions' do
    get lost_security_key_path
    assert_response :success

    post request_security_key_reset_path, params: {
      contact: @user.email,
      details: 'Unauthenticated access test'
    }
    assert_redirected_to account_recovery_confirmation_path

    get account_recovery_confirmation_path
    assert_response :success
  end

  private

  def setup_webauthn_credential_for(user)
    WebAuthn.configure do |config|
      config.allowed_origins = ['https://example.com']
    end
    fake_client = WebAuthn::FakeClient.new('https://example.com')

    credential_options = WebAuthn::Credential.options_for_create(user: { id: user.id, name: user.email })

    credential_hash = fake_client.create(challenge: credential_options.challenge)

    user.webauthn_credentials.create!(
      external_id: credential_hash['id'],
      public_key: 'dummy_public_key_for_testing',
      nickname: 'Test Key',
      sign_count: 0
    )
  end

  def set_auth_rate_limit_policy(key, value)
    policy = Policy.find_or_initialize_by(key: key)
    if policy.new_record?
      policy.value = value
      policy.save!
    else
      policy.update_column(:value, value)
    end
  end

  def assert_budget_prefix_present(prefix)
    assert budget_keys.any? { |key| key.start_with?(prefix) }, "Expected budget prefix #{prefix.inspect}"
  end

  def assert_budget_prefix_absent(prefix)
    assert budget_keys.none? { |key| key.start_with?(prefix) }, "Expected no budget prefix #{prefix.inspect}"
  end

  def budget_keys
    AuthRateLimitCounter.pluck(:key)
  end
end
