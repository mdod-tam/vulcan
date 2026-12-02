# frozen_string_literal: true

require 'test_helper'

class SessionTest < ActiveSupport::TestCase
  setup do
    @user = create(:constituent)
  end

  test 'a new session gets a 44-character token and persists only its digest' do
    [nil, ''].each do |blank_token|
      session = @user.sessions.new(ip_address: '127.0.0.1', user_agent: 'Session test', session_token: blank_token)

      assert_no_queries { assert session.valid? }

      assert_match(/\A[1-9A-HJ-NP-Za-km-z]{44}\z/, session.session_token)
      token = session.session_token
      assert session.valid?
      assert_equal token, session.session_token
      session.save!
      stored = Session.find(session.id)
      assert_nil stored.session_token
      assert_equal Digest::SHA256.hexdigest(token), stored.session_token_digest
      assert_not_includes stored.attributes.values, token
      assert_equal stored, Session.for_token(token).take
    end
  end

  test 'an explicitly supplied token is digested before save' do
    session = @user.sessions.create!(ip_address: '127.0.0.1', user_agent: 'Session test', session_token: 'supplied-token')

    assert_equal Digest::SHA256.hexdigest('supplied-token'), session.reload.session_token_digest
  end

  test 'validating a stored session retains its digest without regenerating a raw token' do
    session = Session.find(create_session.id)
    original = session.session_token_digest

    assert session.valid?
    assert_nil session.session_token
    assert_equal original, session.session_token_digest

    session.session_token = ''
    assert_not session.valid?
    assert_equal '', session.session_token
  end

  test 'a duplicate token is rejected by the unique index rather than by validation' do
    existing = create_session
    duplicate = @user.sessions.new(ip_address: '127.0.0.2', user_agent: 'Other', session_token: existing.session_token)

    assert duplicate.valid?
    assert_raises(ActiveRecord::RecordNotUnique) { Session.transaction(requires_new: true) { duplicate.save! } }
  end

  test 'request metadata must be supplied and is not taken from Current' do
    Current.user_agent = 'Ambient agent'
    Current.ip_address = '203.0.113.9'

    session = @user.sessions.new

    assert_not session.valid?
    assert_includes session.errors.attribute_names, :user_agent
    assert_includes session.errors.attribute_names, :ip_address
  ensure
    Current.reset
  end

  test 'new sessions record activity and preserve the 24-hour absolute limit' do
    freeze_time do
      session = create_session

      assert_equal Time.current, session.last_active_at
      assert_equal 24.hours.from_now, session.expires_at
      assert_not session.expired?
    end
  end

  test 'idle expiry applies at two hours even before absolute expiry' do
    freeze_time do
      session = create_session

      travel 1.hour
      assert_not session.expired?
      travel 59.minutes
      assert_not session.expired?
      travel 1.minute

      assert session.expired?
      assert_not session.record_activity!
      assert_equal 2.hours.ago, session.reload.last_active_at
    end
  end

  test 'ordinary requests within a minute do not write activity' do
    freeze_time do
      session = create_session
      recorded_at = session.last_active_at

      travel 59.seconds

      assert_no_changes -> { session.reload.updated_at } do
        assert session.record_activity!
      end
      assert_equal recorded_at, session.reload.last_active_at
    end
  end

  test 'refreshing activity does not extend absolute expiry' do
    freeze_time do
      session = create_session
      expiry = session.expires_at

      travel 2.minutes
      assert session.record_activity!

      assert_equal Time.current, session.reload.last_active_at
      assert_equal expiry, session.expires_at
    end
  end

  test 'a stale session instance cannot revive an idle session' do
    freeze_time do
      session = create_session
      stale = Session.find(session.id)
      session.update!(last_active_at: (Session::IDLE_TIMEOUT + 1.minute).ago)

      travel 2.minutes

      assert_not stale.record_activity!
      assert_equal (Session::IDLE_TIMEOUT + 3.minutes).ago, session.reload.last_active_at
    end
  end

  test 'the original bearer cannot inherit MFA proof after the session reloads' do
    session = create_session
    original_token = session.session_token
    stale = Session.for_token(original_token).sole

    @user.with_lock { session.rotate_after_authentication!(user: @user, mfa_verified: true) }

    assert session.mfa_verified?(user: @user, token: session.session_token)
    assert_not stale.reload.mfa_verified?(user: @user, token: original_token)
  end

  test 'stored sessions require activity' do
    session = create_session
    assert_raises ActiveRecord::NotNullViolation do
      Session.transaction(requires_new: true) { session.update_column(:last_active_at, nil) }
    end
  end

  test 'activity never moves backwards when another request has refreshed it' do
    freeze_time do
      session = create_session
      stale = Session.find(session.id)
      travel 2.minutes
      assert session.record_activity!
      assert stale.record_activity!
      assert_equal Time.current, session.reload.last_active_at
    end
  end

  test 'idle expiry is checked again after acquiring the activity lock' do
    freeze_time do
      session = create_session
      travel 2.minutes
      delay_lock(session, Session::IDLE_TIMEOUT - 2.minutes)

      assert_not session.record_activity!
      assert_equal 2.hours.ago, session.reload.last_active_at
    end
  end

  test 'absolute expiry is checked again after acquiring the activity lock' do
    freeze_time do
      session = create_session
      session.update!(expires_at: 3.minutes.from_now)
      travel 2.minutes
      delay_lock(session, 2.minutes)

      assert_not session.record_activity!
      assert_equal 4.minutes.ago, session.reload.last_active_at
    end
  end

  private

  def create_session
    @user.sessions.create!(ip_address: '127.0.0.1', user_agent: 'Session test')
  end

  def delay_lock(session, duration)
    original_lock = session.method(:with_lock)
    advance_clock = -> { travel duration }
    session.define_singleton_method(:with_lock) do |&block|
      advance_clock.call
      original_lock.call(&block)
    end
  end
end
