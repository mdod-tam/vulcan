# frozen_string_literal: true

require 'test_helper'

class PolicyTest < ActiveSupport::TestCase
  test 'both training limits accept zero and reject negative values' do
    Policy::TRAINING_LIMIT_KEYS.each do |key|
      policy = Policy.find_or_initialize_by(key: key)
      policy.value = -1
      assert_not policy.valid?, key
      assert policy.errors.added?(:value, :greater_than_or_equal_to, count: 0, value: -1)

      policy.value = 0
      assert policy.valid?, key
    end
  end

  # 0 would lock a vendor out of a voucher on the first wrong date of birth.
  test 'voucher verification attempts must be between 1 and 100' do
    policy = Policy.find_or_initialize_by(key: 'voucher_verification_max_attempts')

    [0, -1, 101].each do |value|
      policy.value = value
      assert_not policy.valid?, value.to_s
    end
    policy.value = 3
    assert policy.valid?
  end
end
