# frozen_string_literal: true

module TrainingSessions
  class Capacity
    Balance = Data.define(:limit, :completed, :reserved, :eligibility_error) do
      def remaining
        [limit - completed - reserved, 0].max if limit
      end

      def available?
        eligibility_error.nil? && remaining != 0
      end
    end

    def initialize(applications, excluding: nil)
      @sessions = TrainingSession.where(application: applications)
      @sessions = @sessions.where.not(id: excluding.id) if excluding&.persisted?
    end

    def balances_for(application)
      Icanconnect::FUNDING_SOURCES.index_with { |source| balance_for(application, source) }
    end

    def balance_for(application, source)
      limit = limits.fetch(source)
      completed = counts.fetch([application.id, source, 'completed'], 0)
      reserved = TrainingSession::OPEN_STATUSES.sum do |status|
        counts.fetch([application.id, source, status.to_s], 0)
      end
      Balance.new(limit, completed, reserved, funding_error(application, source))
    end

    def available_for?(application)
      Icanconnect::FUNDING_SOURCES.any? { |source| balance_for(application, source).available? }
    end

    private

    def limits
      @limits ||= { 'mat' => Policy.max_training_sessions, 'icanconnect' => Policy.max_icc_training_sessions }
    end

    def counts
      @counts ||= @sessions.where(status: TrainingSession::OPEN_STATUSES + [:completed])
                           .group(:application_id, :funding_source, :status).count
    end

    def funding_error(application, source)
      Icanconnect::Funding.validate!(application, source:)
      nil
    rescue Icanconnect::Funding::Ineligible => e
      e.message
    end
  end
end
