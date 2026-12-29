# frozen_string_literal: true

require 'test_helper'

module Vouchers
  # Eligibility, including the W9 requirement, is the same rule in every environment.
  class RedemptionServiceTest < ActiveSupport::TestCase
    setup do
      ensure_system_audit_actor!
      FeatureFlag.enable!(:vouchers_enabled)
      @voucher = create(:voucher, :active)
    end

    test 'an approved vendor whose W9 is not approved cannot redeem' do
      vendor = create(:vendor, :approved).tap { |approved| approved.update_column(:w9_status, :pending_review) }
      result = redeem(vendor)

      assert result.failure?
      assert_equal 'Your account is not approved for processing vouchers yet.', result.message
    end

    test 'a vendor awaiting approval cannot redeem' do
      assert redeem(create(:vendor, :pending)).failure?
    end

    private

    def redeem(vendor)
      login = create_test_session(vendor)
      access = VoucherAccess.new({}, session_record: login, token: login.session_token)
      RedemptionService.call(voucher: @voucher, vendor: vendor, amount: 10, product_ids: [], access: access,
                             submission_id: SecureRandom.uuid)
    end
  end
end
