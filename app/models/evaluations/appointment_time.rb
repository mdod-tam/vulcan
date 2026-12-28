# frozen_string_literal: true

module Evaluations
  AppointmentTime = Data.define(:value, :error_field, :error) do
    def self.parse(day, time, period)
      return new(nil, :date, :missing_date) if day.blank?
      return new(nil, :date, :invalid_date) unless day.to_s.match?(/\A\d{4}-\d{2}-\d{2}\z/)

      date = Date.iso8601(day)
      return new(nil, :appointment_time, :missing_time) if time.blank?

      parts = /\A(0?[1-9]|1[0-2]):([0-5]\d)\z/.match(time.to_s.strip)
      return new(nil, :appointment_time, :invalid_time) unless parts
      return new(nil, :appointment_period, :missing_period) unless %w[AM PM].include?(period)

      hour = (parts[1].to_i % 12) + (period == 'PM' ? 12 : 0)
      appointment = Time.zone.local(date.year, date.month, date.day, hour, parts[2].to_i)
      return new(nil, :appointment_time, :clock_change) unless appointment.hour == hour

      new(appointment, nil, nil)
    rescue Date::Error
      new(nil, :date, :invalid_date)
    end
  end
end
