# frozen_string_literal: true

module Admin
  # Operational on/off switches for outgoing email, printed letters, and text messages.
  class MailSettingsController < BaseController
    # GET /admin/mail_settings
    def show
      @control_panel = EmailDelivery::ControlPanel.new
    end
  end
end
