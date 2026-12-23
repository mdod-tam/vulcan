# frozen_string_literal: true

EmailTemplate.create_or_find_by!(name: 'voucher_notifications_voucher_expired', format: :text, locale: 'es') do |template|
  template.subject = 'Su Vale ha Expirado'
  template.description = 'Enviado al constituyente cuando su vale asignado ha caducado.'
  template.body = <<~TEXT
    {{ header_text }}

    Estimado/a {{ user_first_name }},

    Lamentamos informarle que su vale ha expirado.

    ## Detalles del vale expirado

    - Código de Vale: {{ voucher_code }}
    - Valor Inicial: {{ initial_value_formatted }}
    - Valor no Utilizado: {{ unused_value_formatted }}
    - Fecha de Vencimiento: {{ expiration_date_formatted }}

    {{ transaction_history_text }}

    ## Qué significa esto

    - El vale ya no se puede utilizar para compras
    - Cualquier saldo restante ha sido perdido
    - Puede ser elegible para un nuevo vale en el futuro

    Si cree que este vale expiró por error o tiene alguna pregunta, contáctenos de inmediato.

    Atentamente,
    El Equipo del Programa MAT

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text user_first_name voucher_code initial_value_formatted unused_value_formatted
                     expiration_date_formatted footer_text],
    'optional' => %w[transaction_history_text]
  }
  template.version = 1
end
Rails.logger.debug 'Seeded voucher_notifications_voucher_expired_es (text)' if ENV['VERBOSE_TESTS'] || Rails.env.development?
