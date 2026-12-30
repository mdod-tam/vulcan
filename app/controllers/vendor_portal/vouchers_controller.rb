# frozen_string_literal: true

module VendorPortal
  # Vendor-side voucher lookup, date-of-birth verification, and redemption.
  class VouchersController < BaseController
    include ActionView::Helpers::NumberHelper # For number_to_currency

    before_action :protect_voucher_pages
    before_action :require_voucher_processing_approval, except: :index
    before_action :set_voucher, only: %i[verify verify_dob redeem process_redemption]
    before_action :check_voucher_active, only: %i[verify redeem]
    before_action :check_identity_verified, only: %i[redeem]

    def index
      @vouchers = current_user.processed_vouchers.order(updated_at: :desc)
    end

    def create
      session.delete(:voucher_access)
      code = params.expect(:code)
      voucher = Voucher.where(status: :active).find_by(code: code)
      return redirect_to vendor_portal_vouchers_path, alert: t('alerts.invalid_voucher_code') unless voucher

      voucher_access.start(voucher, current_user)
      redirect_to verify_vendor_portal_voucher_path(voucher), status: :see_other
    end

    # Viewing the form never resets the failure count; only a successful check or the lockout
    # period does.
    def verify
      retry_at = VoucherVerificationThrottle.locked_until_for(@voucher, current_user)
      return unless retry_at

      redirect_to vendor_portal_vouchers_path, alert: locked_out_message(retry_at)
    end

    def verify_dob
      result = VoucherVerificationService.new(@voucher, params[:date_of_birth], access: voucher_access, vendor: current_user).verify

      record_verification_event(result)

      if result.success?
        flash[:notice] = t("alerts.#{result.message_key}")
        redirect_to redeem_vendor_portal_voucher_path(@voucher)
      elsif result.locked_out?
        redirect_to vendor_portal_vouchers_path, alert: locked_out_message(result.retry_at)
      elsif result.unavailable?
        redirect_to vendor_portal_vouchers_path, alert: t("alerts.#{result.message_key}")
      else
        flash[:alert] = t("alerts.#{result.message_key}", attempts_left: result.attempts_left)
        redirect_to verify_vendor_portal_voucher_path(@voucher)
      end
    end

    def redeem
      render_redemption_form(submission_id: voucher_access.submission(@voucher, current_user))
    end

    def process_redemption
      result = Vouchers::RedemptionService.call(
        voucher: @voucher,
        vendor: current_user,
        amount: params[:amount],
        product_ids: params[:product_ids],
        notes: params[:notes],
        submission_id: params[:submission_id],
        access: voucher_access
      )

      if result.success?
        flash[:notice] = result.message
        redirect_to vendor_portal_dashboard_path
      elsif %i[identity_verification_required submission_conflict].include?(result.data&.dig(:error_type))
        flash[:alert] = result.message
        redirect_to verify_vendor_portal_voucher_path(@voucher)
      else
        flash.now[:alert] = result.message
        render_redemption_form(submission_id: voucher_access.submission(@voucher, current_user), status: :unprocessable_content)
      end
    end

    private

    def voucher_access
      @voucher_access ||= VoucherAccess.new(session, session_record: current_session, token: presented_session_token)
    end

    def protect_voucher_pages
      response.headers['Cache-Control'] = 'no-store'
      response.headers['Referrer-Policy'] = 'no-referrer'
    end

    def render_redemption_form(submission_id:, status: :ok)
      @submission_id = submission_id
      @amount_input = params[:amount]
      @selected_product_ids = Array(params[:product_ids]).map(&:to_s)
      scope = Product.available
      scope = scope.or(Product.where(id: @selected_product_ids)) if status == :unprocessable_content
      @products = scope.order(:name, :id)
      render :redeem, status: status
    end

    def set_voucher
      @voucher = Voucher.find_by(id: params[:id]) if voucher_access.authorized?(params[:id], current_user)
      return if @voucher

      flash[:alert] = t('alerts.invalid_voucher_code')
      redirect_to vendor_portal_vouchers_path
    end

    def check_voucher_active
      return if @voucher.voucher_active?

      flash[:alert] = 'This voucher is not active or has already been processed'
      redirect_to vendor_portal_vouchers_path
    end

    def check_identity_verified
      return if identity_verified?(@voucher)

      flash[:alert] = 'Identity verification is required before redemption'
      redirect_to verify_vendor_portal_voucher_path(@voucher)
    end

    def identity_verified?(voucher)
      voucher_access.submission(voucher, current_user).present?
    end

    def locked_out_message(retry_at)
      t('alerts.dob_verification_too_many_attempts', retry_at: retry_at.in_time_zone.strftime('%-I:%M %p'))
    end

    def record_verification_event(result)
      AuditEventService.log(
        actor: current_user,
        action: 'voucher_verification_attempt',
        auditable: @voucher,
        metadata: {
          voucher_id: @voucher.id,
          constituent_id: @voucher.application.user_id,
          successful: result.success?,
          locked_out: result.locked_out?,
          attempt_number: result.attempt_number,
          # Each request is its own attempt; without this, rapid guesses fall inside the audit
          # dedup window and go unrecorded.
          operation_id: "voucher_verification:#{request.request_id}"
        }
      )
    end
  end
end
