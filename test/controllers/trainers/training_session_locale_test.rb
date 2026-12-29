# frozen_string_literal: true

require 'test_helper'

module Trainers
  class TrainingSessionLocaleTest < ActionDispatch::IntegrationTest
    test 'the authenticated trainer locale applies to the full appointment and report entry screen' do
      trainer = create(:trainer, locale: 'es')
      application = create(:application, :approved, :with_all_proofs, assigned_trainer: trainer)
      session = create(:training_session, :scheduled, trainer: trainer, application: application)
      sign_in_for_integration_test(trainer, bypass_mfa_enrollment: true)

      get trainers_training_session_path(session)

      assert_response :success
      assert_select 'h1', text: "Detalles de la sesión de capacitación n.º #{session.appointment_number}"
      assert_select 'h2', text: 'Preparación y contacto para la coordinación'
      assert_select '#session-heading ~ dl dt', text: 'Cita programada'
      assert_select '#session-heading ~ dl time', text: /hora del este/
      assert_select 'label[for=complete_completed_at]', text: /Fecha de finalización/
      assert_select '#report-heading', text: /Informe de capacitación/
      assert_select 'legend', text: /¿Quién impartió la capacitación\?/
      assert_select '#complete_time_help', text: 'Escriba la hora y luego seleccione AM o PM. Use la hora del este.'
      assert_select '#complete_appointment_time[aria-describedby~="complete_time_help"]'
      assert_select '[aria-describedby~="complete_time_help"]', count: 1
      assert_select 'dt', text: 'Correo electrónico de contacto'
      assert_select 'p', text: 'Idioma preferido: inglés'
      assert_not_includes response.body, 'Translation missing'
      assert_not_includes response.body, '{:asl'
      assert_includes response.body, 'No proporcionado'
      assert_select 'label[for=complete_constituent_summary]', text: /Resumen de la capacitación/
      assert_select 'label', text: 'Lugar o instrucciones para la reunión'
      assert_select 'summary', text: 'Reprogramar a petición de la persona'
      assert_select 'input[type=submit][value="Enviar informe de capacitación"]'
      assert_select 'option', text: 'español'
      assert_select 'span', text: 'Programada'
      assert_select 'button[data-training-duration-confirmation-target=noButton]', text: I18n.t('trainer_workflow.confirmation.no', locale: :es)
      assert_select 'button[data-training-duration-confirmation-target=yesButton]', text: I18n.t('trainer_workflow.confirmation.yes', locale: :es)
      assert_select '.translation_missing', count: 0
      assert_select 'form[data-training-duration-confirmation-message-value]', count: 1 do |forms|
        assert_includes forms.sole['data-training-duration-confirmation-message-value'], '¿Confirma __HOURS__ horas?'
      end
    end

    test 'a rejected Spanish report localizes the field name and preserves the editable report' do
      trainer = create(:trainer, locale: 'es')
      application = create(:application, :approved, :with_all_proofs, assigned_trainer: trainer)
      session = create(:training_session, :scheduled, trainer: trainer, application: application)
      product = create(:product)
      sign_in_for_integration_test(trainer, bypass_mfa_enrollment: true)

      post complete_trainers_training_session_path(session), params: {
        completed_at: Date.tomorrow.iso8601, appointment_time: '3:00', appointment_period: 'PM', provider_choice: 'self', product_trained_on_id: product.id,
        duration_hours: '1', constituent_summary: 'Practicamos los subtítulos.', summary_locale: 'es'
      }

      assert_response :unprocessable_content
      assert_includes response.body, 'Fecha y hora reales de finalización no puede estar en el futuro'
      assert_not_includes response.body, 'Completed at'
      assert_select 'textarea#complete_constituent_summary', text: 'Practicamos los subtítulos.'
    end

    test 'an unsupported stored trainer locale falls back to the default without a rendering error' do
      trainer = create(:trainer, locale: 'unsupported')
      application = create(:application, :approved, :with_all_proofs, assigned_trainer: trainer)
      session = create(:training_session, :scheduled, trainer: trainer, application: application)
      sign_in_for_integration_test(trainer, bypass_mfa_enrollment: true)

      get trainers_training_session_path(session, locale: 'unsupported')

      assert_response :success
      assert_select 'h1', text: "Training Session ##{session.appointment_number} Details"
      assert_select 'label[for=complete_constituent_summary]', text: /Training summary/
    end

    test 'the completed session list uses the actual Spanish viewer locale for headings statuses and durations' do
      trainer = create(:trainer, locale: 'es')
      application = create(:application, :approved, :with_all_proofs, assigned_trainer: trainer)
      session = create(:training_session, :completed, trainer: trainer, application: application, duration_hours: '2.5')
      sign_in_for_integration_test(trainer, bypass_mfa_enrollment: true)

      get completed_trainers_training_sessions_path

      assert_response :success
      assert_select 'h1', text: /Sesiones de capacitación completadas/
      assert_match(/2[.,]5 horas/, response.body)
      assert_includes response.body, I18n.t('trainer_workflow.statuses.completed', locale: :es)
      assert_select "a[href='#{trainers_training_session_path(session, scope: 'mine', status: 'completed', anchor: 'session-heading')}'][aria-label]" do |links|
        assert_includes links.sole['aria-label'], session.application.user.full_name
        assert_includes links.sole['aria-label'], session.appointment_number.to_s
      end
      assert_select '.translation_missing', count: 0
    end

    test 'a completed trainer report labels stored summary language and duration in the viewer locale' do
      trainer = create(:trainer, locale: 'es')
      application = create(:application, :approved, :with_all_proofs, assigned_trainer: trainer)
      session = create(:training_session, :completed, trainer: trainer, application: application, duration_hours: 1, summary_locale: 'en')
      sign_in_for_integration_test(trainer, bypass_mfa_enrollment: true)

      get trainers_training_session_path(session)

      assert_response :success
      assert_select 'dt', text: 'Resumen compartido con la persona — inglés'
      assert_select 'dd', text: '1 hora'
      assert_select 'h2', text: 'Recursos del producto usado en la capacitación'
      assert_includes response.body, session.constituent_summary
    end
  end
end
