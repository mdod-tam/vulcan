# frozen_string_literal: true

require 'test_helper'

module Evaluations
  class AppointmentTimeTest < ActiveSupport::TestCase
    test 'uses local time for midnight and noon' do
      assert_equal Time.zone.local(2027, 1, 5, 0, 15), AppointmentTime.parse('2027-01-05', '12:15', 'AM')
      assert_equal Time.zone.local(2027, 1, 5, 12, 15), AppointmentTime.parse('2027-01-05', '12:15', 'PM')
      assert_equal Time.zone.local(2027, 1, 5, 14, 30), AppointmentTime.parse('2027-01-05', '2:30', 'PM')
    end

    test 'rejects invalid dates, nonexistent local times and a missing period' do
      Time.use_zone('Eastern Time (US & Canada)') do
        assert_nil AppointmentTime.parse('2027-02-30', '2:30', 'PM')
        assert_nil AppointmentTime.parse('2027-03-14', '2:30', 'AM')
        assert_nil AppointmentTime.parse('2027-01-05', '1:65', 'AM')
        assert_nil AppointmentTime.parse('2027-01-05', '13:00', 'PM')
        assert_nil AppointmentTime.parse('2027-01-05', '1:30', nil)
      end
    end
  end
end
