# frozen_string_literal: true

namespace :email_templates do
  desc 'Update known email headings and dividers in place, preserving staff copy'
  task update_accessible_copy: :environment do
    actor = User.system_user || abort('Provision the system audit administrator before updating templates.')
    count = EmailTemplates::AccessibleCopy.apply!(actor:)
    puts "Updated #{count} email templates."
  end
end
