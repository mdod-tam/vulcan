# frozen_string_literal: true

module Applications
  class TrainingLimitQueue
    NEAR_LIMIT_THRESHOLD = 2

    Entry = Data.define(:application, :funding_source, :completed, :reserved, :remaining, :next_appointment) do
      def availability
        return :sessions_left if remaining.positive?
        return :last_reserved if remaining.zero? && reserved.positive?

        :at_limit
      end
    end

    def entries
      years = Policy.waiting_period_years
      applications = Application.status_approved.includes(:user, :assigned_trainer, :income_proof_attachment, :disability_certification_attachment)
                                .select { |application| application.service_window_active?(waiting_period_years: years) }
      return [] if applications.empty?

      balances = TrainingSessions::Capacity.new(applications).limited_balances_for(applications)
      appointments = TrainingSession.assigned_or_scheduled.where(application: applications, scheduled_for: Time.current..)
                                    .group(:application_id, :funding_source).minimum(:scheduled_for)
      entries = applications.flat_map do |application|
        balances.fetch(application.id).filter_map do |source, balance|
          next if balance.remaining > NEAR_LIMIT_THRESHOLD

          Entry.new(application, source, balance.completed, balance.reserved, balance.remaining, appointments[[application.id, source]])
        end
      end
      entries.sort_by { |entry| [entry.remaining, entry.next_appointment&.to_f || Float::INFINITY, entry.application.user.full_name, entry.application.id] }
    end
  end
end
