# frozen_string_literal: true

class StageProofEmailSwitches < ActiveRecord::Migration[8.1]
  PENDING_EMAIL = 'status = 3'

  def up
    remove_check_constraint :secure_request_forms, name: 'secure_request_forms_status_check'
    add_check_constraint :secure_request_forms,
                         "status IN (0, 1, 2) OR (#{PENDING_EMAIL} AND kind IN (1, 2, 3) AND recipient_channel = 0)",
                         name: 'secure_request_forms_status_check'
    add_index :secure_request_forms, :request_batch_id, unique: true, where: PENDING_EMAIL,
                                                        name: 'idx_secure_request_forms_one_pending_email_switch'
  end

  def down
    remove_index :secure_request_forms, name: 'idx_secure_request_forms_one_pending_email_switch'
    remove_check_constraint :secure_request_forms, name: 'secure_request_forms_status_check'
    add_check_constraint :secure_request_forms, 'status IN (0, 1, 2)', name: 'secure_request_forms_status_check'
  end
end
