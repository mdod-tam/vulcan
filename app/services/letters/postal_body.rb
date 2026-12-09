# frozen_string_literal: true

module Letters
  module PostalBody
    CERTIFICATION_REMINDER = 'application_notifications_disability_certification_not_provided'
    TRAINING_COMPLETION = 'training_session_notifications_training_completed'
    COPY_KEYS = {
      CERTIFICATION_REMINDER => 'application_notifications.disability_certification_not_provided.letter_body',
      TRAINING_COMPLETION => 'training_session_notifications.training_completed.letter_body'
    }.freeze

    def self.available_for?(template)
      template.text? && COPY_KEYS.key?(template.name)
    end

    def self.for(template_name, variables:, locale:, &before_render)
      copy_key = COPY_KEYS.fetch(template_name)
      lambda do
        before_render&.call
        I18n.t(
          copy_key,
          locale: locale,
          support_phone: ProgramContact.support_phone,
          support_videophone: ProgramContact.support_videophone,
          **interpolations(template_name, variables)
        )
      end
    end

    def self.interpolations(template_name, variables)
      if template_name == CERTIFICATION_REMINDER
        { application_id: variables.fetch(:application_id), office_address: ProgramContact.office_address }
      else
        {
          constituent: variables.fetch(:constituent_full_name),
          trainer: variables.fetch(:trainer_full_name),
          date: variables.fetch(:completed_date_formatted),
          time: variables.fetch(:completed_time_formatted),
          summary: variables.fetch(:constituent_summary)
        }
      end
    end
    private_class_method :interpolations
  end
end
