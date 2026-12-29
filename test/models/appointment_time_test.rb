# frozen_string_literal: true

require 'test_helper'

class AppointmentTimeTest < ActiveSupport::TestCase
  test 'uses local time for midnight and noon' do
    assert_equal Time.zone.local(2027, 1, 5, 0, 15), parse('2027-01-05', '12:15', 'AM').value
    assert_equal Time.zone.local(2027, 1, 5, 12, 15), parse('2027-01-05', '12:15', 'PM').value
    assert_equal Time.zone.local(2027, 1, 5, 14, 30), parse('2027-01-05', '2:30', 'PM').value
  end

  test 'rejects invalid dates, nonexistent local times and a missing period' do
    Time.use_zone('Eastern Time (US & Canada)') do
      assert_equal :missing_date, parse('', '2:30', 'AM').error
      assert_equal :missing_time, parse('2027-01-05', '', 'AM').error
      assert_equal :invalid_date, parse('2027-02-30', '2:30', 'PM').error
      assert_equal :clock_change, parse('2027-03-14', '2:30', 'AM').error
      assert_equal :invalid_time, parse('2027-01-05', '1:65', 'AM').error
      assert_equal :invalid_time, parse('2027-01-05', '13:00', 'PM').error
      assert_equal :missing_period, parse('2027-01-05', '1:30', nil).error
    end
  end

  test 'targets the matching date and time inputs for the start of an ICC visit' do
    fields = { actual_started_at: '2027-01-05', start_time: '12:15', start_period: 'PM' }
    fields.each_key do |field|
      result = AppointmentTime.parse(fields.except(field), :actual_started_at, :start_time, :start_period)
      assert_equal field, result.error_field
    end
  end

  private

  def parse(day, time, period)
    AppointmentTime.parse({ scheduled_for: day, appointment_time: time, appointment_period: period }, :scheduled_for)
  end
end
