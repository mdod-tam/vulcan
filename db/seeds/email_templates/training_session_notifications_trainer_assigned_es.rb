# frozen_string_literal: true

EmailTemplate.find_or_create_by!(name: 'training_session_notifications_trainer_assigned', format: :text, locale: 'es') do |template|
  template.subject = 'Nueva asignación de capacitación'
  template.description = 'Enviado a un capacitador cuando se le ha asignado una sesión de capacitación.'
  template.body = <<~TEXT
    {{ header_text }}

    Abrir la asignación de capacitación:
    {{ training_assignment_url }}

    Hola {{ trainer_full_name }},

    Se le ha asignado como capacitador de {{ constituent_full_name }}. Comuníquese con la persona para programar la primera sesión. Hay más información a continuación.

    Detalles de la persona:
    - Nombre: {{ constituent_full_name }}
    - Correo electrónico: {{ constituent_email }}
    - Teléfono: {{ constituent_phone_formatted }}
    - Dirección: {{ constituent_address_formatted }}
    - Discapacidades: {{ constituent_disabilities_text_list }}

    Preferencias de comunicación:
    - Idioma preferido: {{ constituent_language }}
    - Método de contacto preferido: {{ constituent_contact_method }}
    - Modalidad de comunicación: {{ constituent_communication_modality }}

    ID de solicitud: {{ application_id }}

    {{ footer_text }}
  TEXT
  template.variables = {
    'required' => %w[header_text trainer_full_name constituent_full_name constituent_email constituent_phone_formatted
                     constituent_address_formatted constituent_disabilities_text_list constituent_language constituent_contact_method
                     constituent_communication_modality application_id footer_text training_assignment_url],
    'optional' => []
  }
  template.version = 1
end
