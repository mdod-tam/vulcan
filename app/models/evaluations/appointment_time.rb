# frozen_string_literal: true

module Evaluations
  module AppointmentTime
    def self.parse(day, time, period)
      return unless day.to_s.match?(/\A\d{4}-\d{2}-\d{2}\z/) && %w[AM PM].include?(period)

      parts = /\A(0?[1-9]|1[0-2]):([0-5]\d)\z/.match(time.to_s.strip)
      return unless parts

      date = Date.iso8601(day)
      hour = (parts[1].to_i % 12) + (period == 'PM' ? 12 : 0)
      appointment = Time.zone.local(date.year, date.month, date.day, hour, parts[2].to_i)
      appointment if appointment.hour == hour
    rescue Date::Error
      nil
    end
  end
end
