# frozen_string_literal: true

module EmailTemplates
  # One-time, opt-in update of known text in stored templates. Staff copy,
  # template IDs, variables, delivery controls and pending translation flags survive.
  class AccessibleCopy
    REMINDER = 'application_notifications_proof_needs_review_reminder'
    DIVIDERS = {
      'email_footer_text' => [2],
      'user_mailer_password_reset' => [3],
      'user_mailer_email_verification' => [3],
      'certifying_professional_request_certification' => [3],
      'certifying_professional_certification_approved' => [10],
      'certifying_professional_certification_rejected' => [10],
      'vendor_notifications_invoice_generated' => [9, 14, 17]
    }.freeze
    HEADINGS = {
      'application_notifications_disability_certification_not_provided' => ['NEXT STEPS:', 'WHAT IS NEEDED:', 'PRÓXIMOS PASOS:', 'QUÉ SE NECESITA:'],
      'application_notifications_income_threshold_exceeded' => ['APPLICATION REJECTED', 'SOLICITUD RECHAZADA'],
      'application_notifications_max_rejections_reached' => ['WHY APPLICATIONS ARE ARCHIVED', 'FUTURE APPLICATIONS',
                                                             'POR QUÉ SE ARCHIVAN LAS SOLICITUDES', 'FUTURAS SOLICITUDES'],
      'certifying_professional_certification_rejected' => ['NEXT STEPS', 'PRÓXIMOS PASOS'],
      'certifying_professional_request_certification' => ['APPLICANT INFORMATION:', 'INFORMACIÓN DEL SOLICITANTE:'],
      'evaluator_mailer_new_evaluation_assigned' => ['CONSTITUENT DETAILS:', 'DISABILITIES:'],
      'training_session_notifications_training_scheduled' => ['Training Details:', 'Detalles del Entrenamiento:'],
      'vendor_notifications_invoice_generated' => ['INVOICE DETAILS', 'TRANSACTION SUMMARY', 'NEXT STEPS',
                                                   'DETALLES DE LA FACTURA', 'RESUMEN DE TRANSACCIONES', 'PRÓXIMOS PASOS'],
      'vendor_notifications_w9_expiring_soon' => ['HOW TO SUBMIT YOUR UPDATED W9:', 'CÓMO ENVIAR SU W9 ACTUALIZADO:'],
      'vendor_notifications_w9_expired' => ['HOW TO SUBMIT YOUR UPDATED W9:', 'CÓMO ENVIAR SU W9 ACTUALIZADO:'],
      'vendor_notifications_w9_rejected' => ['Reason for Rejection:', 'Next Steps:', 'Motivo del Rechazo:', 'Próximos Pasos:'],
      'voucher_notifications_voucher_assigned' => ['YOUR VOUCHER DETAILS:', 'IMPORTANT RULES:', 'WHAT CAN I BUY?', 'HOW TO USE YOUR VOUCHER:',
                                                   'DETALLES DE SU VALE:', 'REGLAS IMPORTANTES:', '¿QUÉ PUEDO COMPRAR?', 'CÓMO USAR SU VALE:'],
      'voucher_notifications_voucher_expired' => ['Expired Voucher Details:', 'What This Means:', 'Detalles del Vale Expirado:', 'Qué Significa Esto:'],
      'voucher_notifications_voucher_redeemed' => ['Transaction Details:', 'Voucher Status:', 'Detalles de la Transacción:', 'Estado del Vale:']
    }.freeze
    TITLES = {
      'certifying_professional_certification_approved' => ['SIGNED DISABILITY CERTIFICATION RECEIVED', 'CERTIFICACIÓN DE DISCAPACIDAD FIRMADA RECIBIDA'],
      'certifying_professional_certification_rejected' => ['DISABILITY CERTIFICATION FORM REJECTED', 'FORMULARIO DE CERTIFICACIÓN DE DISCAPACIDAD RECHAZADO'],
      'certifying_professional_request_certification' => ['DISABILITY CERTIFICATION FORM REQUEST', 'SOLICITUD DE FORMULARIO DE CERTIFICACIÓN DE DISCAPACIDAD'],
      'vendor_notifications_invoice_generated' => ['New Invoice Generated', 'Nueva Factura Generada']
    }.freeze

    def self.apply!(actor:)
      EmailTemplate.transaction(requires_new: true) do
        names = DIVIDERS.keys | HEADINGS.keys | TITLES.keys | [REMINDER]
        templates = EmailTemplate.where(name: names, format: :text, locale: %w[en es]).order(:id).lock.to_a
        flags = templates.to_h { |template| [template.id, template.locale_needs_sync?] }
        count = templates.count { |template| new(template).update!(actor) }
        templates.each do |template|
          flag = flags.fetch(template.id)
          template.update!(locale_needs_sync: flag) if template.reload.locale_needs_sync? != flag
        end
        count
      end
    end

    def initialize(template)
      @template = template
      @name = template.name
    end

    def update!(actor)
      body = @template.body.lines.filter_map { |line| replacement(line) }.join
      subject = @template.subject
      subject = subject.capitalize if (@name == REMINDER && subject == 'Applications Awaiting Review') ||
                                      (@name == 'certifying_professional_request_certification' && TITLES.fetch(@name).include?(subject))
      return false if body == @template.body && subject == @template.subject

      @template.update!(body:, subject:, updated_by: actor)
      event = AuditEventService.log(action: 'email_template_updated', actor: actor, auditable: @template,
                                    metadata: { operation_id: SecureRandom.uuid, locale: @template.locale, reason: 'accessible_email_copy' })
      raise 'The accessible email update was not audited.' unless event

      true
    end

    private

    def replacement(line)
      text = line.chomp
      return if DIVIDERS.fetch(@name, []).any? { |length| text == '-' * length }

      return reminder_line(line, text) if @name == REMINDER
      return if @name == 'training_session_notifications_training_scheduled' && ['TRAINING SESSION SCHEDULED', 'SESIÓN DE ENTRENAMIENTO PROGRAMADA'].include?(text)

      return "# #{text.capitalize}\n" if TITLES.fetch(@name, []).include?(text)
      return heading(text) if HEADINGS.fetch(@name, []).include?(text)
      return certification_line(line, text) if @name.start_with?('certifying_professional_')

      line
    end

    def heading(text)
      title = text.delete_suffix(':').capitalize.sub('w9', 'W-9').sub('¿q', '¿Q').sub('can i buy', 'can I buy')
      "## #{title}\n"
    end

    def reminder_line(line, text)
      return if ['=' * 50, '! ATTENTION REQUIRED'].include?(text)
      return "## Applications requiring attention\n" if text == 'APPLICATIONS REQUIRING ATTENTION'
      return "Review pending applications:\n" if text == 'Admin dashboard link:'

      line
    end

    def certification_line(line, text)
      return "Maryland Accessible Telecommunications\n" if text == 'MARYLAND ACCESSIBLE TELECOMMUNICATIONS'
      return "Telecomunicaciones Accesibles de Maryland\n" if text == 'TELECOMUNICACIONES ACCESIBLES DE MARYLAND'

      line.sub(/\ACONFIDENTIALITY NOTICE:/, 'Confidentiality notice:').sub(/\AAVISO DE CONFIDENCIALIDAD:/, 'Aviso de confidencialidad:')
    end
  end
end
