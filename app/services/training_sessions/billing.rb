# frozen_string_literal: true

module TrainingSessions
  class Billing
    def initialize(session, service_date)
      @session = session
      @date = service_date
    end

    def options
      return { mileage: false, travel_time: false, trips: [] } unless terms

      trips = available_trips.pluck(:id, :origin, :destination).map do |id, origin, destination|
        { id: id, label: I18n.t('trainer_workflow.billing.existing_trip', id: id, origin: origin, destination: destination) }
      end
      { mileage: terms.pays_mileage?, travel_time: terms.pays_travel_time?, trips: trips }
    end

    def record!(params)
      return unless @session.funding_source == 'icanconnect'

      @session.actual_started_at = params[:actual_started_at]
      validate_visit_times!
      @session.duration_hours = ((@session.completed_at - @session.actual_started_at).to_d / 3600).round(2)
      price_session!
      record_trip!(params) if params[:trip_choice].present?
    end

    private

    def validate_visit_times!
      if @session.completed_at.blank?
        @session.errors.add(:completed_at, :blank)
      elsif @session.actual_started_at.blank?
        @session.errors.add(:actual_started_at, :blank)
      elsif @session.actual_started_at >= @session.completed_at
        @session.errors.add(:actual_started_at, :before_visit_end)
      end
      raise ActiveRecord::RecordInvalid, @session if @session.errors.any?
    end

    def terms
      return unless @session.funding_source == 'icanconnect' && @date

      return @terms if defined?(@terms)

      @terms = TrainerBillingTerm.effective_for(@session.trainer_id, @date)
    end

    def available_trips
      trips = TrainingTrip.where(trainer_id: @session.trainer_id, service_date: @date, icc_claimed_at: nil)
      trips = trips.where(mileage: nil) unless terms.pays_mileage?
      trips = trips.where(travel_hours: nil) unless terms.pays_travel_time?
      trips.order(:id)
    end

    def price_session!
      return unless terms
      return if [@session.hourly_rate, @session.billable_hours, @session.fixed_visit_fee, @session.mileage].any?(&:present?)

      if terms.fixed_visit?
        @session.fixed_visit_fee = terms.labor_rate
      else
        @session.hourly_rate = terms.labor_rate
        @session.billable_hours = @session.duration_hours
      end
    end

    def record_trip!(params)
      raise OperationError, I18n.t('trainer_workflow.billing.travel_unavailable') if !terms || !(terms.pays_mileage? || terms.pays_travel_time?)

      choice = params[:trip_choice]
      @session.training_trip = if choice == 'new'
                                 new_trip!(params)
                               else
                                 trip = available_trips.lock.find_by(id: choice)
                                 raise OperationError, I18n.t('trainer_workflow.billing.trip_unavailable') unless trip

                                 trip
                               end
    end

    def new_trip!(params)
      trip = TrainingTrip.new(trainer_id: @session.trainer_id, service_date: @date,
                              origin: params[:trip_origin], destination: params[:trip_destination])
      if terms.pays_mileage? && params[:trip_mileage].present?
        trip.mileage = params[:trip_mileage]
        trip.mileage_rate = MileageRate.for_service_date(@date)
      end
      if terms.pays_travel_time? && params[:trip_hours].present?
        trip.travel_hours = params[:trip_hours]
        trip.travel_hourly_rate = terms.travel_hourly_rate
      end
      trip.save!
      trip
    rescue ActiveRecord::RecordInvalid => e
      raise OperationError, I18n.t('trainer_workflow.billing.trip_invalid', errors: e.record.errors.full_messages.to_sentence)
    end
  end
end
