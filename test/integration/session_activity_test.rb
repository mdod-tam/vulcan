# frozen_string_literal: true

require 'test_helper'

class SessionActivityTest < ActionDispatch::IntegrationTest
  setup do
    Current.reset
    @user = create(:constituent)
  end

  %i[admin constituent vendor evaluator trainer].each do |role|
    test "fully signed-in #{role} receives session activity controls" do
      user = create(role)
      credential = user.totp_credentials.create!(secret: ROTP::Base32.random_base32, nickname: 'Authenticator', last_used_at: 1.minute.ago) unless role == :constituent
      post sign_in_path, params: { email: user.email, password: 'password1234' }
      if credential
        assert_redirected_to verify_method_two_factor_authentication_path(type: 'totp')
        post process_verification_two_factor_authentication_path(type: 'totp'), params: { code: ROTP::TOTP.new(credential.secret).now }
      else
        assert_not user.second_factor_enabled?, 'Constituents may use the warning without optional MFA'
      end
      assert cookies[:session_token].present?

      get(role == :vendor ? edit_vendor_portal_profile_path : edit_profile_path)

      assert_response :success
      assert_select '[data-controller~="session-activity"]', count: 1
      assert_select '[data-controller~="session-activity"] > [role="status"].sr-only', text: '', count: 1
      assert_select '[hidden] [role="status"]', count: 0
      assert_select '[data-session-activity-target="notice"][hidden]', count: 1
    end
  end

  %i[vendor evaluator trainer].each do |role|
    test "#{role} session activity does not mount before required MFA enrollment" do
      user = create(role)
      post sign_in_path, params: { email: user.email, password: 'password1234' }
      assert_redirected_to setup_two_factor_authentication_path

      get setup_two_factor_authentication_path

      assert_response :success
      assert_select '[data-controller~="session-activity"]', count: 0
    end
  end

  test 'constituent session activity does not mount during a required password change' do
    @user.update!(force_password_change: true)
    post sign_in_path, params: { email: @user.email, password: 'password1234' }
    assert cookies[:session_token].present?

    get edit_password_path

    assert_response :success
    assert_select '[data-controller~="session-activity"]', count: 0
  end

  # rubocop:disable-next Style/FormatStringToken -- Rails I18n tokens are retained for the browser countdown.
  {
    en: { label: 'Sign-in time remaining', button: 'Keep working', singular: 'Your session expires in %{minutes} minute.',
          plural: 'Your session expires in %{minutes} minutes.',
          expired: 'Your session expired. Sign in again.',
          expired_with_unsaved_text: 'Your session expired. Copy any unsaved text before signing in again.' },
    es: { label: 'Tiempo restante de la sesión', button: 'Seguir trabajando', singular: 'Su sesión vence en %{minutes} minuto.',
          plural: 'Su sesión vence en %{minutes} minutos.',
          expired: 'Su sesión ha expirado. Vuelva a iniciar sesión.',
          expired_with_unsaved_text: 'Su sesión ha expirado. Copie el texto sin guardar antes de volver a iniciar sesión.' }
  }.each do |locale, copy|
    test "session activity renders #{locale} copy and countdown templates for the signed-in viewer" do
      @user.update!(locale: locale)
      post sign_in_path, params: { email: @user.email, password: 'password1234' }

      get edit_profile_path

      assert_response :success
      assert_select '[data-controller~="session-activity"]' do |controllers|
        assert_equal locale.to_s, controllers.first['lang']
        serialized_messages = controllers.first['data-session-activity-messages-value']
        assert serialized_messages.present?, 'Countdown copy must come from the selected server locale'
        messages = JSON.parse(serialized_messages)
        assert_includes messages.fetch('idle_one'), copy.fetch(:singular)
        assert_includes messages.fetch('idle_other'), copy.fetch(:plural)
        %i[expired expired_with_unsaved_text].each { |key| assert_equal copy.fetch(key), messages.fetch(key.to_s) }
        %w[absolute refresh_failed].each { |key| assert messages.fetch(key).present? }
      end
      assert_select '[data-session-activity-target="notice"][aria-label=?]', copy.fetch(:label)
      assert_select 'button[data-session-activity-target="renew"]', text: copy.fetch(:button)
    end
  end

  test 'admin session activity does not mount before required MFA enrollment' do
    admin = create(:admin)
    post sign_in_path, params: { email: admin.email, password: 'password1234' }
    assert_redirected_to setup_two_factor_authentication_path
    assert cookies[:session_token].present?

    get setup_two_factor_authentication_path
    assert_response :success
    assert_select '[data-controller~="session-activity"]', count: 0
  end

  test 'admin session activity does not mount during a required password change' do
    admin = create(:admin, force_password_change: true)
    credential = admin.totp_credentials.create!(secret: ROTP::Base32.random_base32, nickname: 'Authenticator', last_used_at: 1.minute.ago)
    post sign_in_path, params: { email: admin.email, password: 'password1234' }
    assert_redirected_to verify_method_two_factor_authentication_path(type: 'totp')
    post process_verification_two_factor_authentication_path(type: 'totp'), params: { code: ROTP::TOTP.new(credential.secret).now }
    assert cookies[:session_token].present?

    get edit_password_path
    assert_response :success
    assert_select '[data-controller~="session-activity"]', count: 0
  end

  test 'real sign-in activity slides idle expiry while retaining absolute expiry' do
    freeze_time do
      post sign_in_path, params: { email: @user.email, password: 'password1234' }
      assert_redirected_to constituent_portal_dashboard_path
      session_record = @user.sessions.last
      absolute_expiry = session_record.expires_at

      travel Session::IDLE_TIMEOUT - 1.minute
      get edit_profile_path
      assert_response :success
      assert_equal Time.current, session_record.reload.last_active_at
      assert_equal absolute_expiry, session_record.expires_at

      travel Session::IDLE_TIMEOUT
      get edit_profile_path
      assert_redirected_to sign_in_path
      assert_equal 'Your session expired; please sign in again.', flash[:alert]
      assert cookies[:session_token].blank?
    end
  end

  test 'explicit session activity keeps an active form signed in without moving absolute expiry' do
    freeze_time do
      post sign_in_path, params: { email: @user.email, password: 'password1234' }
      session_record = @user.sessions.last
      absolute_expiry = session_record.expires_at

      travel Session::IDLE_TIMEOUT - 1.minute
      post '/session_activity', as: :json
      assert_response :success
      assert_equal Time.current, session_record.reload.last_active_at
      assert_equal absolute_expiry, session_record.expires_at
      assert_equal (Time.current + Session::IDLE_TIMEOUT).iso8601, response.parsed_body.fetch('idle_expires_at')
      assert_equal absolute_expiry.iso8601, response.parsed_body.fetch('absolute_expires_at')
      assert_includes response.headers['Cache-Control'], 'no-store'

      travel Session::IDLE_TIMEOUT - 1.minute
      post '/session_activity', as: :json
      assert_response :success
    end
  end

  test 'explicit session activity cannot revive an idle or absolutely expired session' do
    %i[idle absolute].each do |deadline|
      reset!
      freeze_time do
        post sign_in_path, params: { email: @user.email, password: 'password1234' }
        session_record = @user.sessions.last
        session_record.update!(expires_at: 5.minutes.from_now) if deadline == :absolute
        original_activity = session_record.last_active_at
        travel(deadline == :idle ? Session::IDLE_TIMEOUT : 5.minutes)

        post '/session_activity', as: :json
        assert_response :unauthorized
        assert_equal 'authentication_required', response.parsed_body.fetch('error')
        assert_equal original_activity, session_record.reload.last_active_at
        assert_includes response.headers['Cache-Control'], 'no-store'
      end
    end
  end

  test 'session deadline checks do not refresh idle activity' do
    freeze_time do
      post sign_in_path, params: { email: @user.email, password: 'password1234' }
      session_record = @user.sessions.last
      initial_activity = session_record.last_active_at
      travel Session::IDLE_TIMEOUT - 1.minute

      get '/session_activity', as: :json
      assert_response :success
      assert_equal initial_activity, session_record.reload.last_active_at
      assert_equal (initial_activity + Session::IDLE_TIMEOUT).iso8601, response.parsed_body.fetch('idle_expires_at')
      travel 1.minute

      get '/session_activity', as: :json
      assert_response :unauthorized
      assert_equal initial_activity, session_record.reload.last_active_at
      assert_includes response.headers['Cache-Control'], 'no-store'
    end
  end

  test 'expired JSON requests return no-store 401' do
    freeze_time do
      post sign_in_path, params: { email: @user.email, password: 'password1234' }
      travel Session::IDLE_TIMEOUT

      get edit_profile_path, as: :json

      assert_response :unauthorized
      assert_equal 'authentication_required', response.parsed_body.fetch('error')
      assert_includes response.headers.fetch('Cache-Control'), 'no-store'
    end
  end

  %i[inactive suspended].each do |status|
    test "an established signed-cookie session is revoked when the account becomes #{status}" do
      post sign_in_path, params: { email: @user.email, password: 'password1234' }
      session_record = @user.sessions.last
      @user.update!(status: status)

      post '/session_activity', as: :json

      assert_response :unauthorized
      assert_equal 'authentication_required', response.parsed_body.fetch('error')
      assert_includes response.headers.fetch('Cache-Control'), 'no-store'
      assert cookies[:session_token].blank?
      assert_not Session.exists?(session_record.id)
      assert_nil controller.send(:current_user)
      assert_nil controller.send(:current_session)

      get edit_profile_path
      assert_redirected_to sign_in_path
      assert_nil controller.send(:current_user)
    end
  end

  test 'a suspended administrator cannot continue an established MFA-authenticated session' do
    admin = create(:admin)
    credential = admin.totp_credentials.create!(secret: ROTP::Base32.random_base32, nickname: 'Authenticator', last_used_at: 1.minute.ago)
    post sign_in_path, params: { email: admin.email, password: 'password1234' }
    post process_verification_two_factor_authentication_path(type: 'totp'), params: { code: ROTP::TOTP.new(credential.secret).now }
    session_record = admin.sessions.last
    assert session_record
    admin.update!(status: :suspended)

    get admin_users_path

    assert_redirected_to sign_in_path
    assert_not Session.exists?(session_record.id)
    assert cookies[:session_token].blank?
  end

  test 'public authentication status checks do not refresh activity' do
    freeze_time do
      post sign_in_path, params: { email: @user.email, password: 'password1234' }
      session_record = @user.sessions.last
      initial_activity = session_record.last_active_at

      travel Session::IDLE_TIMEOUT / 2
      get '/test/auth_status', as: :json
      assert response.parsed_body.fetch('authenticated')
      assert_equal initial_activity, session_record.reload.last_active_at

      travel Session::IDLE_TIMEOUT / 2
      get '/test/auth_status', as: :json
      assert_not response.parsed_body.fetch('authenticated')
      assert_equal initial_activity, session_record.reload.last_active_at
    end
  end

  test 'background scan polling does not extend idle expiry and recovery survives signing in again' do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new('%PDF-1.4 document'), filename: 'document.pdf')
    scan = DocumentScan.create!(blob: blob, user: @user, purpose: :proof, slot: 'income_proof', sha256: 'a' * 64)
    freeze_time do
      post sign_in_path, params: { email: @user.email, password: 'password1234' }
      session_record = @user.sessions.last
      initial_activity = session_record.last_active_at
      travel Session::IDLE_TIMEOUT - 1.minute
      get document_scan_path(scan), as: :json
      assert_response :success
      assert_equal initial_activity, session_record.reload.last_active_at
      travel 1.minute
      get document_scan_path(scan), as: :json
      assert_response :unauthorized
      post sign_in_path, params: { email: @user.email, password: 'password1234' }
      get document_scan_path(scan), as: :json
      assert_response :success
      assert_equal scan.id, response.parsed_body.fetch('id')
    end
  end

  test 'public pages do not extend a signed-in session' do
    freeze_time do
      post sign_in_path, params: { email: @user.email, password: 'password1234' }
      session_record = @user.sessions.last
      initial_activity = session_record.last_active_at
      travel 15.minutes

      get help_path

      assert_response :success
      assert_equal initial_activity, session_record.reload.last_active_at
    end
  end

  {
    en: 'Your session expired; please sign in again.',
    es: 'Su sesión ha expirado; vuelva a iniciar sesión.'
  }.each do |locale, message|
    %i[idle absolute].each do |deadline|
      test "#{deadline} expiry preserves #{locale} through the sign-in page" do
        @user.update!(locale: locale)
        freeze_time do
          post sign_in_path, params: { email: @user.email, password: 'password1234' }
          @user.sessions.last.update!(expires_at: 5.minutes.from_now) if deadline == :absolute
          travel(deadline == :idle ? Session::IDLE_TIMEOUT : 5.minutes)

          get constituent_portal_dashboard_path

          assert_redirected_to sign_in_path(locale: (:es if locale == :es))
          assert_equal message, flash[:alert]
          assert cookies[:session_token].blank?
          follow_redirect!
          assert_response :success
          assert_select '[data-testid="flash-alert"]', text: message
          assert_select '#signin-heading', text: I18n.t('sessions.title', locale: locale)
        end
      end
    end
  end

  test 'supported request locale overrides the expired session user locale' do
    @user.update!(locale: :es)
    freeze_time do
      post sign_in_path, params: { email: @user.email, password: 'password1234' }
      travel Session::IDLE_TIMEOUT

      get constituent_portal_dashboard_path(locale: :en)

      assert_redirected_to sign_in_path
      assert_equal 'Your session expired; please sign in again.', flash[:alert]
    end
  end

  test 'anonymous Spanish request receives generic localized sign-in guidance' do
    get constituent_portal_dashboard_path(locale: :es)

    assert_redirected_to sign_in_path(locale: :es)
    assert_equal 'Inicie sesión para continuar.', flash[:alert]
    follow_redirect!
    assert_select '[data-testid="flash-alert"]', text: 'Inicie sesión para continuar.'
    assert_select '#signin-heading', text: 'Iniciar sesión'
  end

  test 'unsupported anonymous request locale falls back to default sign-in guidance' do
    get constituent_portal_dashboard_path(locale: 'unsupported')

    assert_redirected_to sign_in_path
    assert_equal 'Please sign in to continue', flash[:alert]
  end

  test 'unsupported request locale preserves an expired Spanish session locale' do
    @user.update!(locale: :es)
    freeze_time do
      post sign_in_path, params: { email: @user.email, password: 'password1234' }
      travel Session::IDLE_TIMEOUT

      get constituent_portal_dashboard_path(locale: 'unsupported')

      assert_redirected_to sign_in_path(locale: :es)
      assert_equal 'Su sesión ha expirado; vuelva a iniciar sesión.', flash[:alert]
    end
  end
end
