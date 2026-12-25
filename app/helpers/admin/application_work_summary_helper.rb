# frozen_string_literal: true

module Admin
  module ApplicationWorkSummaryHelper
    def application_review_queue_tasks
      [
        ['Proofs awaiting review', 'proofs_needing_review', :proofs],
        ['Rejected proofs', 'rejected', :rejected],
        ['Certifications awaiting review', 'certifications_needing_review', :certifications],
        ['Awaiting provider signature', 'certifications_awaiting_provider', :providers]
      ]
    end

    def pipeline_stage_card_summaries(summaries, selected_stage:)
      summaries.reject do |summary|
        count = summary.count
        summary.stage == :awaiting_trainer_handoff && count.zero? && selected_stage != summary.stage.to_s
      end
    end
  end
end
