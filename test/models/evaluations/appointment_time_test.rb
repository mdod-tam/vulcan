# frozen_string_literal: true

require 'test_helper'

module Evaluations
  class AppointmentTimeTest < ActiveSupport::TestCase
    test 'uses local time for midnight and noon' do
      assert_equal Time.zone.local(2027, 1, 5, 0, 15), AppointmentTime.parse('2027-01-05', '12:15', 'AM').value
      assert_equal Time.zone.local(2027, 1, 5, 12, 15), AppointmentTime.parse('2027-01-05', '12:15', 'PM').value
      assert_equal Time.zone.local(2027, 1, 5, 14, 30), AppointmentTime.parse('2027-01-05', '2:30', 'PM').value
    end

    test 'rejects invalid dates, nonexistent local times and a missing period' do
      Time.use_zone('Eastern Time (US & Canada)') do
        assert_equal :missing_date, AppointmentTime.parse('', '2:30', 'AM').error
        assert_equal :missing_time, AppointmentTime.parse('2027-01-05', '', 'AM').error
        assert_equal :invalid_date, AppointmentTime.parse('2027-02-30', '2:30', 'PM').error
        assert_equal :clock_change, AppointmentTime.parse('2027-03-14', '2:30', 'AM').error
        assert_equal :invalid_time, AppointmentTime.parse('2027-01-05', '1:65', 'AM').error
        assert_equal :invalid_time, AppointmentTime.parse('2027-01-05', '13:00', 'PM').error
        assert_equal :missing_period, AppointmentTime.parse('2027-01-05', '1:30', nil).error
      end
    end
  end
end
