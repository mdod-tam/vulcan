# frozen_string_literal: true

module SmsCredentialsHelper
  # Only compare the signed-in user's verified phones. Public sign-in always shows the last four.
  def sms_credential_label(credential, credentials)
    area, exchange, suffix = credential.phone_number.split('-')
    matches = credentials.select { |entry| entry.phone_number.end_with?(suffix) }
    return "•••• #{suffix}" if matches.one?

    local = matches.filter_map { |entry| entry.phone_number[4, 3] if entry.phone_number.start_with?(area) }
    "#{area}-#{masked_exchange(exchange, local)}-#{suffix}"
  end

  private

  def masked_exchange(exchange, candidates)
    mask = +'•••'
    exchange.each_char.with_index do |digit, index|
      break if candidates.one?
      next if candidates.all? { |other| other[index] == digit }

      mask[index] = digit
      candidates = candidates.select { |other| other[index] == digit }
    end
    mask
  end
end
