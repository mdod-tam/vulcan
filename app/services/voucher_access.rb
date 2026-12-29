# frozen_string_literal: true

# Both lookup and DOB approval belong to the login that presented the code.
# The browser holds only the grant. The server session and locked vendor decide whether it still applies.
class VoucherAccess
  def initialize(session, session_record:, token:)
    @session = session
    @session_record = session_record
    @token = token
  end

  def start(voucher, vendor)
    @session[:voucher_access] = { 'binding' => binding_for(voucher.id, vendor), 'expires' => 10.minutes.from_now.to_i }
  end

  def authorized?(id, vendor)
    grant = @session[:voucher_access]
    grant && grant['binding'] == binding_for(id, vendor) && grant['expires'] > Time.current.to_i
  end

  def verify(voucher, vendor)
    start(voucher, vendor)
    @session[:voucher_access]['submission'] = SecureRandom.uuid
  end

  def submission(voucher, vendor)
    @session[:voucher_access]['submission'] if authorized?(voucher.id, vendor)
  end

  # Called under the vendor lock. A session revoked or rotated after request authentication cannot authorize a purchase.
  def live_submission(voucher, vendor)
    @session_record.require_live!(token: @token, user: vendor)
    submission(voucher, vendor)
  rescue Session::AuthenticationRequired
    nil
  end

  private

  def binding_for(id, vendor)
    { 'voucher' => id.to_s, 'vendor' => vendor.id, 'security_version' => vendor.security_version,
      'session_id' => @session_record.id, 'token_digest' => @session_record.session_token_digest }
  end
end
