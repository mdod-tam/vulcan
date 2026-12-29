# frozen_string_literal: true

module AppointmentHelper
  def appointment_fields(values, field, suggested, time_field, period_field)
    return values if values.key?(time_field) || values.key?(period_field) || values[field].to_s.match?(/\A\d{4}-\d{2}-\d{2}\z/)

    value = values.fetch(field, suggested)
    time = value.is_a?(String) ? Time.zone.parse(value) : value
    { field => time&.to_date, time_field => time&.strftime('%-I:%M'), period_field => time&.strftime('%p') }
  rescue ArgumentError
    {}
  end
end
