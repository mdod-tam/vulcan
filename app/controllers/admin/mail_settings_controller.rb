# frozen_string_literal: true

module Admin
  class MailSettingsController < Admin::BaseController
    def show
      @control_panel = EmailDelivery::ControlPanel.new
    end
  end
end
