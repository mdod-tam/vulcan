# frozen_string_literal: true

module Admin
  module ProviderInfoRequestLoading
    extend ActiveSupport::Concern

    private

    def load_secure_request_recipient_data(application)
      relationships = provider_info_guardian_relationships(application)
      @secure_request_missing_managing_guardian = provider_info_missing_managing_guardian?(application, relationships)
      @secure_request_recipient_options = provider_info_recipient_options(application, relationships)
      @secure_request_default_recipient_ids = provider_info_default_recipient_ids(application, relationships)
    end

    def load_certification_delivery_data
      @certification_upload_forms = EmailDelivery::Visibility.preload(@application.certification_upload_forms.order(created_at: :desc))
      @certification_upload_forms_by_id = @certification_upload_forms.index_by { |form| form.id.to_s }
      @certification_delivery_attempts = @application.email_delivery_attempts.where(origin: @application)
                                                     .where('mail_action LIKE ?', 'CertifyingProfessionalMailer#%')
                                                     .includes(:delivery_owner).order(attempted_at: :desc, id: :desc).to_a
      notifications = EmailDelivery::Visibility.preload(
        Notification.where(notifiable: @application,
                           action: %w[disability_certification_requested disability_certification_rejected disability_certification_approved])
                    .order(created_at: :desc, id: :desc)
      )
      @certification_delivery_notifications = notifications.select { |notification| notification.action == 'disability_certification_requested' }
      ActiveRecord::Associations::Preloader.new(records: @certification_delivery_notifications, associations: :actor).call
      @certification_local_delivery_notifications = notifications.select do |notification|
        (notification.email_delivery_attempts.empty? || notification.local_delivery_outcome?) &&
          DeliveryStatusPresenter.new(notification).status != 'unknown'
      end
    end

    def load_provider_info_request_data(application)
      @delivery_secure_request_forms = EmailDelivery::Visibility.preload(
        application.secure_request_forms.includes(:recipient, :delivery_owner).order(sent_at: :desc)
      )
      application.association(:secure_request_forms).target = @delivery_secure_request_forms
      application.association(:secure_request_forms).loaded!
      unless application.provider_info_requests_visible?
        @secure_request_forms = []
        @active_secure_request_form_batch_counts = {}
        return
      end

      @secure_request_forms = @delivery_secure_request_forms.select(&:kind_provider_info_request?)
      @provider_info_served_ids = @secure_request_forms.select(&:postal_notice_outstanding?).map(&:recipient_id)
      @provider_info_recipient_options = @secure_request_recipient_options.reject do |option|
        @provider_info_served_ids.include?(option.fetch(:recipient).id)
      end
      @active_secure_request_form_batch_counts = application
                                                 .secure_request_forms
                                                 .provider_info
                                                 .operator_revocable
                                                 .group(:request_batch_id)
                                                 .count
    end

    def provider_info_request_summaries_for(applications)
      application_ids = applications.map(&:id)
      return {} if application_ids.blank?

      pending_ids = Application.pending_provider_info.where(id: application_ids).pluck(:id)
      return {} if pending_ids.blank?

      provider_info_latest_batch_forms(pending_ids).each_with_object({}) do |(application_id, batch_forms), summaries|
        summary = provider_info_batch_summary(batch_forms)
        summaries[application_id] = summary if summary
      end
    end

    def provider_info_guardian_relationships(application)
      GuardianRelationship
        .includes(:guardian_user)
        .where(dependent_id: application.user_id)
        .to_a
    end

    def provider_info_missing_managing_guardian?(application, guardian_relationships)
      application.managing_guardian_id.blank? && guardian_relationships.many?
    end

    def provider_info_recipient_options(application, guardian_relationships)
      resolver = Applications::SecureRequestRecipientResolver.new(
        application: application,
        guardian_relationships: guardian_relationships
      )
      known_recipients = resolver.known_recipients
      default_candidates = Applications::SecureRequestRecipientResolver
                           .new(
                             application: application,
                             recipient_ids: known_recipients.map(&:id),
                             known_recipients: known_recipients,
                             guardian_relationships: guardian_relationships
                           )
                           .resolve
                           .index_by { |candidate| candidate.recipient.id }

      known_recipients.map do |recipient|
        {
          recipient: recipient,
          candidate: default_candidates[recipient.id],
          eligible: recipient.secure_request_delivery_eligible?
        }
      end
    end

    def provider_info_default_recipient_ids(application, guardian_relationships)
      Applications::SecureRequestRecipientResolver
        .new(application: application, guardian_relationships: guardian_relationships)
        .default_recipient_ids
    end

    def provider_info_latest_batch_forms(application_ids)
      SecureRequestForm
        .provider_info
        .where(application_id: application_ids)
        .includes(:application, :print_queue_items)
        .order(sent_at: :desc)
        .to_a
        .group_by(&:application_id)
        .transform_values do |forms|
          latest_batch_id = forms.max_by(&:sent_at)&.request_batch_id
          forms.select { |form| form.request_batch_id == latest_batch_id }
        end
    end

    def provider_info_batch_summary(batch_forms)
      active_expirations = batch_forms.reject(&:recipient_channel_letter?).select(&:active?).filter_map(&:expires_at)
      summary_status = provider_info_summary_status(batch_forms, active_expirations)
      return nil if summary_status.blank?

      {
        pending: true,
        summary_status: summary_status,
        last_sent_at: batch_forms.filter_map(&:sent_at).max,
        nearest_expiration_at: active_expirations.min
      }
    end

    def provider_info_summary_status(batch_forms, active_expirations)
      return :active if active_expirations.any?
      return :paper if batch_forms.any?(&:postal_notice_outstanding?)

      cutoff = provider_info_secure_link_recent_cutoff
      return :expired if batch_forms.any? { |form| provider_info_recently_expired?(form, cutoff) }

      :revoked if batch_forms.any? { |form| provider_info_recently_revoked?(form, cutoff) }
    end

    def provider_info_recently_expired?(form, cutoff)
      !form.recipient_channel_letter? && form.display_status == :expired && form.expires_at.present? && form.expires_at >= cutoff
    end

    def provider_info_recently_revoked?(form, cutoff)
      form.display_status == :revoked && form.revoked_at.present? && form.revoked_at >= cutoff
    end

    def provider_info_secure_link_recent_cutoff
      SecureFormPolicy.link_expiration_hours.hours.ago
    end
  end
end
