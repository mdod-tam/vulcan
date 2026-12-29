# frozen_string_literal: true

require 'test_helper'

class PublicAuditActorTest < ActiveSupport::TestCase
  setup do
    Rails.stubs(:cache).returns(ActiveSupport::Cache::MemoryStore.new)
  end

  test 'returns configured system audit actor without creating system user' do
    admin = ensure_system_audit_actor!

    User.expects(:system_user).never

    assert_equal admin, PublicAuditActor.system_audit_actor
  end

  test 'returns nil when configured system audit actor is absent' do
    User.where(email: PublicAuditActor::SYSTEM_AUDIT_EMAIL).update_all(email: 'unconfigured-audit-actor@example.test')
    create(:admin, email: 'other-admin@example.com')

    User.expects(:system_user).never

    assert_nil PublicAuditActor.system_audit_actor
  end

  test 'log_audit skips event when configured system audit actor is absent' do
    User.where(email: PublicAuditActor::SYSTEM_AUDIT_EMAIL).update_all(email: 'unconfigured-audit-actor@example.test')

    signals = []
    subscriber = ->(*args) { signals << args.last }
    ActiveSupport::Notifications.subscribed(subscriber, 'system_audit_actor_missing') do
      assert_no_difference ['Event.count', 'Notification.count', 'User.count'] do
        assert_nil PublicAuditActor.log_audit(action: 'auth_rate_limit_exceeded', metadata: { scope: 'ip' })
      end
    end
    assert_equal [{ purpose: 'auth_rate_limit_exceeded' }], signals
    assert_predicate PublicAuditActor, :recent_failure?
  end

  test 'failed public audit writes alert operators without publishing exception text or metadata' do
    ensure_system_audit_actor!
    AuditEventService.stubs(:log).raises(ActiveRecord::StatementInvalid, 'private exception data')
    signals = []
    subscriber = ->(*args) { signals << args.last }
    logs = capture_rails_logs do
      ActiveSupport::Notifications.subscribed(subscriber, 'public_audit_write_failed') do
        assert_nil PublicAuditActor.log_audit(action: 'auth_rate_limit_exceeded', metadata: { token: 'private metadata' })
      end
    end
    assert_equal [{ purpose: 'auth_rate_limit_exceeded', error_class: 'ActiveRecord::StatementInvalid' }], signals
    assert_includes logs, '"event":"public_audit_failure"'
    assert_includes logs, '"reason":"public_audit_write_failed"'
    assert_not_includes logs, 'private'
    assert_predicate PublicAuditActor, :recent_failure?
    travel 61.minutes do
      assert_not_predicate PublicAuditActor, :recent_failure?
    end
  end

  test 'an unavailable alert cache cannot change optional or mandatory audit outcomes' do
    PublicAuditActor.stubs(:system_audit_actor).returns(nil)
    Rails.cache.stubs(:write).raises(ActiveRecord::ConnectionNotEstablished)
    logs = capture_rails_logs do
      assert_nil PublicAuditActor.log_audit(action: 'auth_rate_limit_exceeded')
      assert_raises(PublicAuditActor::MissingSystemActor) { PublicAuditActor.system_audit_actor! }
    end
    assert_includes logs, '"reason":"system_audit_actor_missing"'
    assert_includes logs, 'Public audit alert unavailable'
  end

  test 'an intentionally deduplicated event does not raise an operational alert' do
    admin = ensure_system_audit_actor!
    2.times { PublicAuditActor.log_audit(action: 'auth_rate_limit_exceeded', auditable: admin) }
    assert_equal 1, admin.events.where(action: 'auth_rate_limit_exceeded', auditable: admin).count
    assert_not_predicate PublicAuditActor, :recent_failure?
  end

  test 'a failed optional database insert leaves the surrounding transaction usable' do
    admin = ensure_system_audit_actor!
    invalid = ->(**) { Event.connection.execute('SELECT 1 / 0') }
    Event.transaction do
      AuditEventService.stub(:log, invalid) do
        assert_nil PublicAuditActor.log_audit(action: 'auth_rate_limit_exceeded')
      end
      assert User.exists?(admin.id)
    end
    assert_predicate PublicAuditActor, :recent_failure?
  end

  test 'log_audit attributes to configured system audit actor when present' do
    admin = ensure_system_audit_actor!

    assert_difference 'Event.count', 1 do
      event = PublicAuditActor.log_audit(
        action: 'auth_rate_limit_exceeded',
        metadata: { scope: 'ip' }
      )

      assert_equal admin, event.user
      assert_equal PublicAuditActor::PUBLIC_AUDIT_ACTOR_METADATA, event.metadata['public_audit_actor']
      assert_equal 'ip', event.metadata['scope']
      assert_not_predicate PublicAuditActor, :recent_failure?
    end
  end
end
