# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'vendor_notifications_w9_expiring_soon', format: :text, locale: 'es') do |template|
  template.subject = 'Acción Requerida: Su Formulario W9 Caduca Pronto'
  template.description = 'Enviado a un proveedor como advertencia de que su formulario W9 archivado se acerca a su fecha de vencimiento.'
  template.body = <<~TEXT
    {{ header_text }}

    Estimado/a {{ vendor_business_name }},

    {{ status_box_warning_text }}

    Su formulario W9 caducará en {{ days_until_expiry }} días el {{ expiration_date_formatted }}.

    Para garantizar un servicio ininterrumpido y el procesamiento de pagos, envíe un formulario W9 actualizado antes de la fecha de vencimiento.

    ## Cómo enviar su W-9 actualizado

    1. PDF W-9 del IRS:
       https://www.irs.gov/pub/irs-pdf/fw9.pdf
    2. Complete y firme el formulario
    3. Enlace al portal de proveedor:
       {{ vendor_portal_url }}
    4. Vaya a "Perfil" y cargue su nuevo formulario W9

    Si ya ha enviado un formulario W9 actualizado, ignore este mensaje.

    {{ status_box_info_text }}

    Si tiene alguna pregunta o necesita ayuda, comuníquese con nuestro equipo al {{ support_email }} o llame al (410) 767-6960.

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text vendor_business_name status_box_warning_text days_until_expiry expiration_date_formatted vendor_portal_url status_box_info_text
                     footer_text support_email],
    'optional' => []
  }
  template.version = 1
end
Rails.logger.debug 'Seeded vendor_notifications_w9_expiring_soon_es (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
