# frozen_string_literal: true

AppointmentTime = Data.define(:value, :error_field, :error) do
  def self.parse(values, date_field, time_field = :appointment_time, period_field = :appointment_period)
    day, time, period = values.values_at(date_field, time_field, period_field)
    return new(nil, date_field, :missing_date) if day.blank?
    return new(nil, date_field, :invalid_date) unless day.to_s.match?(/\A\d{4}-\d{2}-\d{2}\z/)

    date = Date.iso8601(day)
    return new(nil, time_field, :missing_time) if time.blank?

    parts = /\A(0?[1-9]|1[0-2]):([0-5]\d)\z/.match(time.to_s.strip)
    return new(nil, time_field, :invalid_time) unless parts
    return new(nil, period_field, :missing_period) unless %w[AM PM].include?(period)

    hour = (parts[1].to_i % 12) + (period == 'PM' ? 12 : 0)
    appointment = Time.zone.local(date.year, date.month, date.day, hour, parts[2].to_i)
    return new(nil, time_field, :clock_change) unless appointment.hour == hour

    new(appointment, nil, nil)
  rescue Date::Error
    new(nil, date_field, :invalid_date)
  end
end
