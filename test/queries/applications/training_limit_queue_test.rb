# frozen_string_literal: true

require 'test_helper'
require 'active_record/testing/query_assertions'

module Applications
  class TrainingLimitQueueTest < ActiveSupport::TestCase
    include ActiveRecord::Assertions::QueryAssertions
    include IcanconnectTestSupport

    test 'the queue loads funding policy and income reviews in batches and excludes overdue ICC rows' do
      @admin = create(:admin)
      start_icanconnect!
      Policy.find_or_initialize_by(key: 'max_icc_training_sessions').update!(value: 2, updated_by: @admin)
      older_application = nil
      travel_to(1.year.ago - 1.day) do
        older_application = approved_deafblind_application(application_date: Date.current)
        icc_order_with_unit(application: older_application)
      end
      current_applications = Array.new(2) do
        approved_deafblind_application(application_date: Date.current).tap do |application|
          icc_order_with_unit(application:)
        end
      end

      entries = Application.uncached do
        assert_queries_match(/FROM "(?:policies|icanconnect_settings|equipment_items|proof_reviews)"/, count: 6) do
          TrainingLimitQueue.new.entries
        end
      end
      icc_entries = entries.select { |entry| entry.funding_source == 'icanconnect' }
      assert_equal current_applications.map(&:id).sort, icc_entries.map { |entry| entry.application.id }.sort
      assert_not_includes icc_entries.map(&:application), older_application
      assert_equal [2, 2], icc_entries.map(&:remaining)
    end
  end
end
