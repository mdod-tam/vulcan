# frozen_string_literal: true

module Icanconnect
  module Funding
    class Ineligible < ArgumentError; end

    def self.require_active!(on: Date.current)
      return if Setting.active?(on:)

      raise Ineligible, 'iCanConnect funding opens on the start date in System Policies. Work must also be dated on or after that date.'
    end

    def self.eligible_application_ids(applications)
      on = Date.current
      return Set.new if applications.empty? || !Setting.active?(on:)

      eligible_ids = applications.select { |application| application.icanconnect_eligible?(on:) }.map(&:id)
      return Set.new if eligible_ids.empty?

      (eligible_ids - IncomeReview.due_application_ids(eligible_ids, on:)).to_set
    end

    def self.validate!(application, source:, on: Date.current)
      raise Ineligible, 'Choose MAT or iCanConnect funding.' unless Icanconnect::FUNDING_SOURCES.include?(source)
      return if source == 'mat'

      require_active!(on:)
      unless application.icanconnect_eligible?(on: on)
        raise Ineligible, 'iCanConnect costs need an approved DeafBlind application with approved disability and income proof.'
      end
      return unless application.icanconnect_income_review_due?(on: on)

      raise Ineligible, 'Request updated income proof from the application before adding new iCanConnect equipment or services. MAT funding is still available.'
    end
  end
end
