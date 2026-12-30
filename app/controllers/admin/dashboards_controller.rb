# frozen_string_literal: true

module Admin
  # Admin dashboard: metrics, recent notifications, and the current admin's open notes.
  class DashboardsController < BaseController
    def show
      if PublicAuditActor.recent_failure?
        flash.now[:warning] = 'Some audit records could not be saved in the past hour. Ask operations staff to check the application logs.'
      end

      @metrics = Reports::AdminDashboardMetrics.call
      @approved_stage_counts = @metrics.fetch(:approved_stage_counts)

      @recent_notifications = recent_admin_notifications

      # Incomplete notes assigned to the current admin, three per page.
      @pagy_assigned_notes, @assigned_notes = paginate_or_first_page(
        ApplicationNote
          .where(assigned_to: current_user)
          .incomplete
          .includes(:admin, application: :user)
          .recent_first,
        limit: 3
      )
    end
  end
end
