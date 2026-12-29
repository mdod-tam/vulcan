# frozen_string_literal: true

class ReportProviders
  attr_reader :options

  def initialize(capability, excluding:)
    @options = User.assignable_for(capability).where.not(id: excluding.id).order(:last_name, :first_name, :id)
  end

  def find_other(id)
    options.find_by(id:) if id.to_s.match?(/\A[1-9]\d*\z/)
  end
end
