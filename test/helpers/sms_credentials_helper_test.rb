# frozen_string_literal: true

require 'test_helper'

class SmsCredentialsHelperTest < ActionView::TestCase
  test 'shows only the last four digits unless another saved phone shares them' do
    phones = %w[410-555-0194 410-545-0194 443-555-0194 410-555-0136].map { |number| SmsCredential.new(phone_number: number) }

    labels = phones.map { |phone| sms_credential_label(phone, phones) }
    assert_equal ['410-•5•-0194', '410-•4•-0194', '443-•••-0194', '•••• 0136'], labels
  end

  test 'keeps shared digits masked even when only the last exchange digit differs' do
    phones = %w[410-555-0194 410-556-0194].map { |number| SmsCredential.new(phone_number: number) }

    labels = phones.map { |phone| sms_credential_label(phone, phones) }
    assert_equal ['410-••5-0194', '410-••6-0194'], labels
  end
end
