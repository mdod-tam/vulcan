# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_29_120000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "accessories_evaluations", id: false, force: :cascade do |t|
    t.bigint "accessory_id", null: false
    t.bigint "evaluation_id", null: false
  end

  create_table "action_mailbox_inbound_emails", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "message_checksum", null: false
    t.string "message_id", null: false
    t.integer "status", default: 0, null: false
    t.datetime "updated_at", null: false
    t.index ["message_id", "message_checksum"], name: "index_action_mailbox_inbound_emails_uniqueness", unique: true
  end

  create_table "active_storage_attachments", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.bigint "record_id", null: false
    t.string "record_type", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.string "content_type"
    t.datetime "created_at", null: false
    t.string "filename", null: false
    t.string "key", null: false
    t.text "metadata"
    t.string "service_name", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "application_notes", force: :cascade do |t|
    t.bigint "admin_id", null: false
    t.bigint "application_id", null: false
    t.bigint "assigned_to_id"
    t.datetime "completed_at"
    t.text "content", null: false
    t.datetime "created_at", null: false
    t.boolean "internal_only", default: true
    t.datetime "updated_at", null: false
    t.index ["admin_id"], name: "index_application_notes_on_admin_id"
    t.index ["application_id"], name: "index_application_notes_on_application_id"
    t.index ["assigned_to_id"], name: "index_application_notes_on_assigned_to_id"
    t.index ["completed_at"], name: "index_application_notes_on_completed_at"
  end

  create_table "application_service_expenses", force: :cascade do |t|
    t.bigint "application_id", null: false
    t.bigint "equipment_item_id", null: false
    t.string "category", null: false
    t.date "service_date", null: false
    t.decimal "amount", precision: 12, scale: 2
    t.string "vendor_invoice_number"
    t.string "vendor_name"
    t.string "funding_source", default: "icanconnect", null: false
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "icc_claim_period"
    t.string "icc_external_filing_reference"
    t.datetime "icc_claimed_at"
    t.bigint "icc_claimed_by_id"
    t.index ["application_id"], name: "index_application_service_expenses_on_application_id"
    t.index ["equipment_item_id"], name: "index_application_service_expenses_on_equipment_item_id"
    t.index ["icc_claimed_by_id"], name: "index_application_service_expenses_on_icc_claimed_by_id"
    t.check_constraint "(category::text = ANY (ARRAY['installation'::character varying, 'interpretation'::character varying, 'travel'::character varying]::text[])) AND funding_source::text = 'icanconnect'::text", name: "icc_service_expense_category_and_fund"
    t.check_constraint "amount IS NULL OR amount >= 0::numeric", name: "application_service_expenses_amount_nonnegative"
    t.check_constraint "icc_claimed_at IS NULL AND icc_claimed_by_id IS NULL AND icc_claim_period IS NULL AND icc_external_filing_reference IS NULL OR icc_claimed_at IS NOT NULL AND icc_claimed_by_id IS NOT NULL AND icc_claim_period IS NOT NULL AND icc_external_filing_reference IS NOT NULL", name: "application_service_expenses_icc_claim_complete"
  end

  create_table "application_status_changes", force: :cascade do |t|
    t.bigint "application_id", null: false
    t.string "change_type"
    t.datetime "changed_at", null: false
    t.datetime "created_at", null: false
    t.string "from_status", null: false
    t.json "metadata"
    t.text "notes"
    t.string "to_status", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["application_id"], name: "index_application_status_changes_on_application_id"
    t.index ["changed_at"], name: "index_application_status_changes_on_changed_at"
    t.index ["user_id"], name: "index_application_status_changes_on_user_id"
  end

  create_table "applications", force: :cascade do |t|
    t.string "alternate_contact_email"
    t.string "alternate_contact_name"
    t.string "alternate_contact_phone"
    t.string "alternate_contact_relationship_type"
    t.decimal "annual_income"
    t.datetime "application_date"
    t.string "application_transfer_id"
    t.integer "application_type"
    t.datetime "created_at", null: false
    t.string "current_step"
    t.text "document_signing_audit_url"
    t.text "document_signing_document_url"
    t.integer "document_signing_request_count", default: 0, null: false
    t.datetime "document_signing_requested_at"
    t.string "document_signing_service"
    t.datetime "document_signing_signed_at"
    t.integer "document_signing_status", default: 0, null: false
    t.string "document_signing_submission_id"
    t.string "document_signing_submitter_id"
    t.datetime "evaluation_requested_at"
    t.integer "fulfillment_type", null: false
    t.integer "household_size"
    t.integer "id_proof_status", default: 0, null: false
    t.text "income_details"
    t.boolean "income_proof_required", null: false
    t.integer "income_proof_status", default: 0, null: false
    t.datetime "income_verified_at"
    t.bigint "income_verified_by_id"
    t.boolean "information_verified"
    t.datetime "last_activity_at"
    t.datetime "last_proof_submitted_at"
    t.string "last_visited_step"
    t.bigint "managing_guardian_id"
    t.boolean "maryland_resident"
    t.integer "disability_certification_request_count", default: 0
    t.datetime "disability_certification_requested_at"
    t.integer "disability_certification_status", default: 0, null: false
    t.datetime "disability_certification_verified_at"
    t.bigint "disability_certification_verified_by_id"
    t.string "certifying_professional_email"
    t.string "certifying_professional_fax"
    t.string "certifying_professional_name"
    t.string "certifying_professional_phone"
    t.boolean "disability_information_release_authorized"
    t.datetime "needs_review_since"
    t.datetime "received_at"
    t.text "residency_details"
    t.integer "residency_proof_status", default: 0, null: false
    t.integer "review_count"
    t.boolean "self_certify_disability"
    t.integer "status"
    t.integer "submission_method"
    t.boolean "terms_accepted"
    t.integer "total_rejections", default: 0, null: false
    t.datetime "training_requested_at"
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.jsonb "autosave_revisions", default: {}, null: false
    t.datetime "equipment_needs_initialized_at"
    t.bigint "assigned_trainer_id"
    t.text "program_disability_groups", default: [], null: false, array: true
    t.text "shipping_care_of"
    t.text "shipping_address_1"
    t.text "shipping_address_2"
    t.text "shipping_city"
    t.text "shipping_state"
    t.text "shipping_zip_code"
    t.datetime "equipment_needs_decided_at"
    t.bigint "equipment_source_evaluation_id"
    t.datetime "needs_evaluator_since"
    t.datetime "report_wait_started_at"
    t.string "shipping_destination", default: "constituent", null: false
    t.index ["assigned_trainer_id"], name: "index_applications_on_assigned_trainer_id"
    t.index ["certifying_professional_email", "status"], name: "index_applications_on_certifying_professional_email_and_status"
    t.index ["disability_certification_status"], name: "index_applications_on_disability_certification_status"
    t.index ["disability_certification_verified_by_id"], name: "index_applications_on_disability_certification_verified_by_id"
    t.index ["document_signing_service"], name: "index_applications_on_document_signing_service"
    t.index ["document_signing_status"], name: "index_applications_on_document_signing_status"
    t.index ["document_signing_submission_id"], name: "index_applications_on_document_signing_submission_id"
    t.index ["equipment_source_evaluation_id"], name: "index_applications_on_equipment_source_evaluation_id"
    t.index ["evaluation_requested_at"], name: "index_applications_on_evaluation_requested_at"
    t.index ["fulfillment_type"], name: "index_applications_on_fulfillment_type"
    t.index ["id_proof_status"], name: "idx_applications_on_id_proof_status"
    t.index ["income_proof_status"], name: "idx_applications_on_income_proof_status"
    t.index ["income_verified_by_id"], name: "index_applications_on_income_verified_by_id"
    t.index ["last_proof_submitted_at"], name: "index_applications_on_last_proof_submitted_at"
    t.index ["managing_guardian_id"], name: "index_applications_on_managing_guardian_id"
    t.index ["needs_review_since"], name: "index_applications_on_needs_review_since"
    t.index ["residency_proof_status"], name: "idx_applications_on_residency_proof_status"
    t.index ["status", "needs_review_since"], name: "index_applications_on_status_and_needs_review_since"
    t.index ["total_rejections"], name: "index_applications_on_total_rejections"
    t.index ["training_requested_at"], name: "index_applications_on_training_requested_at"
    t.index ["user_id"], name: "index_applications_on_user_id"
    t.check_constraint "id_proof_status = ANY (ARRAY[0, 1, 2])", name: "id_proof_status_check"
    t.check_constraint "income_proof_status = ANY (ARRAY[0, 1, 2])", name: "income_proof_status_check"
    t.check_constraint "residency_proof_status = ANY (ARRAY[0, 1, 2])", name: "residency_proof_status_check"
    t.check_constraint "shipping_destination::text = ANY (ARRAY['constituent'::character varying, 'mat_office'::character varying]::text[])", name: "applications_shipping_destination"
  end

  create_table "auth_rate_limit_counters", force: :cascade do |t|
    t.string "key", null: false
    t.integer "attempts", default: 0, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_auth_rate_limit_counters_on_expires_at"
    t.index ["key"], name: "index_auth_rate_limit_counters_on_key", unique: true
    t.check_constraint "attempts >= 0", name: "auth_rate_limit_counters_attempts_nonnegative"
  end

  create_table "bid_group_lines", force: :cascade do |t|
    t.bigint "bid_group_id", null: false
    t.bigint "equipment_need_id"
    t.bigint "equipment_item_id"
    t.bigint "product_id", null: false
    t.integer "quantity", null: false
    t.string "supplier_setup_group"
    t.datetime "released_at"
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["bid_group_id"], name: "index_bid_group_lines_on_bid_group_id"
    t.index ["equipment_item_id"], name: "index_bid_group_lines_on_equipment_item_id"
    t.index ["equipment_need_id"], name: "index_bid_group_lines_on_equipment_need_id"
    t.index ["product_id"], name: "index_bid_group_lines_on_product_id"
    t.check_constraint "NOT (equipment_need_id IS NOT NULL AND equipment_item_id IS NOT NULL)", name: "bid_line_one_source"
    t.check_constraint "quantity > 0", name: "bid_line_positive_quantity"
  end

  create_table "bid_groups", force: :cascade do |t|
    t.string "number", null: false
    t.string "normalized_number", null: false
    t.string "purpose", default: "direct_to_constituents", null: false
    t.bigint "purchase_order_id"
    t.datetime "cancelled_at"
    t.datetime "membership_changed_at"
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "funding_source", default: "mat", null: false
    t.index ["normalized_number"], name: "index_bid_groups_on_normalized_number", unique: true
    t.index ["purchase_order_id"], name: "index_bid_groups_on_purchase_order_id"
    t.check_constraint "funding_source::text = ANY (ARRAY['mat'::character varying, 'icanconnect'::character varying]::text[])", name: "bid_groups_funding_source"
    t.check_constraint "purpose::text = ANY (ARRAY['direct_to_constituents'::character varying, 'program_stock'::character varying]::text[])", name: "bid_groups_purpose"
  end

  create_table "contact_change_requests", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "session_id"
    t.string "kind", null: false
    t.text "old_value"
    t.text "proposed_value"
    t.text "notification_email"
    t.string "phone_type"
    t.string "locale", default: "en", null: false
    t.bigint "security_version", null: false
    t.boolean "old_confirmation_required", default: false, null: false
    t.datetime "expires_at", null: false
    t.datetime "old_confirmed_at"
    t.datetime "new_confirmed_at"
    t.string "sms_verification_sid"
    t.datetime "sms_expires_at"
    t.datetime "completed_at"
    t.datetime "canceled_at"
    t.jsonb "delivery_states", default: {}, null: false
    t.jsonb "delivery_contexts", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_contact_change_requests_on_expires_at"
    t.index ["session_id"], name: "index_contact_change_requests_on_session_id"
    t.index ["user_id"], name: "index_contact_change_requests_on_user_id"
    t.index ["user_id"], name: "index_contact_changes_on_current_user", unique: true, where: "((completed_at IS NULL) AND (canceled_at IS NULL))"
    t.check_constraint "kind::text = ANY (ARRAY['email'::character varying::text, 'phone'::character varying::text])", name: "contact_change_kind"
  end

  create_table "document_scan_provider_budgets", force: :cascade do |t|
    t.datetime "next_available_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.check_constraint "id = 1", name: "document_scan_provider_budget_singleton"
  end

  create_table "document_scans", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.bigint "user_id"
    t.string "secure_form_type"
    t.bigint "secure_form_id"
    t.string "purpose", null: false
    t.string "slot", null: false
    t.string "form_context", default: "", null: false
    t.string "status", default: "pending", null: false
    t.boolean "synthetic_fixture", default: false, null: false
    t.string "sha256", null: false
    t.string "provider_scan_id"
    t.integer "attempts", default: 0, null: false
    t.integer "poll_count", default: 0, null: false
    t.string "last_error_code"
    t.string "lease_token"
    t.datetime "lease_expires_at"
    t.datetime "next_attempt_at"
    t.datetime "submitted_at"
    t.datetime "completed_at"
    t.datetime "continued_at"
    t.datetime "dismissed_at"
    t.string "continuation"
    t.integer "continuation_attempts", default: 0, null: false
    t.datetime "continuation_next_attempt_at"
    t.string "continuation_error_code"
    t.string "dedup_key"
    t.text "context"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["blob_id"], name: "index_document_scans_on_blob_id", unique: true
    t.index ["continuation", "continued_at", "continuation_next_attempt_at"], name: "index_document_scans_on_continuation_recovery"
    t.index ["created_at"], name: "index_document_scans_on_created_at"
    t.index ["dedup_key"], name: "index_document_scans_on_dedup_key", unique: true
    t.index ["secure_form_type", "secure_form_id"], name: "index_document_scans_on_secure_form"
    t.index ["status", "next_attempt_at"], name: "index_document_scans_on_status_and_next_attempt_at"
    t.index ["user_id", "purpose", "slot", "form_context"], name: "index_document_scans_on_recovery"
    t.index ["user_id"], name: "index_document_scans_on_user_id"
    t.check_constraint "((user_id IS NOT NULL)::integer + (secure_form_id IS NOT NULL)::integer + COALESCE((continuation::text = 'docuseal'::text)::integer, 0)) <= 1", name: "document_scans_owner"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying::text, 'clean'::character varying::text, 'blocked'::character varying::text, 'failed'::character varying::text])", name: "document_scans_status"
  end

  create_table "document_storage_deletions", force: :cascade do |t|
    t.string "key", null: false
    t.string "service_name", null: false
    t.string "content_type"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_document_storage_deletions_on_key", unique: true
  end

  create_table "duplicate_review_case_candidates", force: :cascade do |t|
    t.bigint "candidate_user_id"
    t.datetime "created_at", null: false
    t.bigint "duplicate_review_case_id", null: false
    t.string "match_reason", null: false
    t.jsonb "snapshot", default: {}, null: false
    t.datetime "updated_at", null: false
    t.index ["candidate_user_id"], name: "index_duplicate_review_case_candidates_on_candidate_user_id"
    t.index ["duplicate_review_case_id", "candidate_user_id", "match_reason"], name: "index_duplicate_review_case_candidates_unique_match", unique: true
    t.index ["duplicate_review_case_id"], name: "idx_on_duplicate_review_case_id_782ccd3ef4"
  end

  create_table "duplicate_review_cases", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "deduplication_key", null: false
    t.jsonb "metadata", default: {}, null: false
    t.datetime "opened_at", null: false
    t.string "resolution_determination"
    t.jsonb "resolution_metadata", default: {}, null: false
    t.text "resolution_rationale"
    t.datetime "resolved_at"
    t.bigint "resolved_by_id"
    t.integer "source", null: false
    t.integer "status", default: 0, null: false
    t.string "subject_fingerprint"
    t.bigint "subject_user_id"
    t.datetime "updated_at", null: false
    t.index ["deduplication_key"], name: "index_duplicate_review_cases_open_deduplication_key", unique: true, where: "(status = 0)"
    t.index ["deduplication_key"], name: "index_inline_paper_review_decisions_unique", unique: true, where: "((source = 1) AND ((metadata ->> 'intake_context'::text) = ANY (ARRAY['paper_inline_keep_separate'::text, 'paper_inline_selection'::text])))"
    t.index ["resolved_by_id"], name: "index_duplicate_review_cases_on_resolved_by_id"
    t.index ["source"], name: "index_duplicate_review_cases_on_source"
    t.index ["status"], name: "index_duplicate_review_cases_on_status"
    t.index ["subject_user_id"], name: "index_duplicate_review_cases_on_subject_user_id"
    t.check_constraint "status = ANY (ARRAY[0, 1, 2, 3, 4, 5])", name: "duplicate_review_cases_status_check"
  end

  create_table "email_delivery_attempts", force: :cascade do |t|
    t.string "correlation_id", null: false
    t.string "recipient_key", null: false
    t.text "destination", null: false
    t.string "provider", default: "postmark", null: false
    t.string "server_id", null: false
    t.string "provider_message_id"
    t.string "rfc_message_id"
    t.string "mail_action", null: false
    t.string "state", default: "unknown", null: false
    t.bigint "notification_id"
    t.bigint "application_id"
    t.string "origin_type"
    t.bigint "origin_id"
    t.bigint "recipient_id"
    t.bigint "delivery_owner_id"
    t.bigint "bounce_event_id"
    t.datetime "attempted_at", null: false
    t.datetime "accepted_at"
    t.datetime "delivered_at"
    t.datetime "bounced_at"
    t.datetime "complained_at"
    t.datetime "delayed_at"
    t.datetime "opened_at"
    t.string "bounce_category"
    t.datetime "feedback_at"
    t.datetime "last_checked_at"
    t.datetime "check_failed_at"
    t.integer "check_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["application_id"], name: "index_email_delivery_attempts_on_application_id"
    t.index ["bounce_event_id"], name: "index_email_delivery_attempts_on_bounce_event_id"
    t.index ["correlation_id", "recipient_key"], name: "email_attempt_correlation_recipient", unique: true
    t.index ["delivery_owner_id"], name: "index_email_delivery_attempts_on_delivery_owner_id"
    t.index ["notification_id"], name: "index_email_delivery_attempts_on_notification_id"
    t.index ["origin_type", "origin_id"], name: "index_email_delivery_attempts_on_origin"
    t.index ["recipient_id"], name: "index_email_delivery_attempts_on_recipient_id"
    t.index ["server_id", "last_checked_at", "id"], name: "index_email_delivery_attempts_on_pollable", order: { last_checked_at: "NULLS FIRST" }, where: "((delivered_at IS NULL) AND (bounced_at IS NULL) AND (complained_at IS NULL) AND ((state)::text <> 'failed'::text) AND (provider_message_id IS NOT NULL) AND (check_count < 8))"
    t.index ["server_id", "provider_message_id", "recipient_key"], name: "email_attempt_provider_recipient", unique: true
    t.check_constraint "check_count >= 0", name: "email_attempt_check_count"
    t.check_constraint "state::text = ANY (ARRAY['unknown'::character varying::text, 'accepted'::character varying::text, 'failed'::character varying::text])", name: "email_attempt_state"
  end

  create_table "email_delivery_receipts", force: :cascade do |t|
    t.bigint "email_delivery_attempt_id", null: false
    t.string "event_key", null: false
    t.string "kind", null: false
    t.datetime "occurred_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email_delivery_attempt_id", "event_key"], name: "email_receipt_event", unique: true
    t.index ["email_delivery_attempt_id"], name: "index_email_delivery_receipts_on_email_delivery_attempt_id"
    t.check_constraint "kind::text = ANY (ARRAY['delivered'::character varying::text, 'bounced'::character varying::text, 'complained'::character varying::text, 'opened'::character varying::text, 'delayed'::character varying::text])", name: "email_receipt_kind"
  end

  create_table "email_templates", force: :cascade do |t|
    t.text "body"
    t.datetime "created_at", null: false
    t.text "description"
    t.boolean "enabled", default: true, null: false
    t.integer "format", default: 0
    t.string "locale", default: "en", null: false
    t.boolean "locale_needs_sync", default: false, null: false
    t.string "name", null: false
    t.text "previous_body"
    t.string "previous_subject"
    t.string "subject"
    t.integer "syntax", default: 1, null: false
    t.datetime "updated_at", null: false
    t.bigint "updated_by_id"
    t.jsonb "variables", default: {}
    t.integer "version", default: 1
    t.bigint "delivery_generation", default: 0, null: false
    t.index ["enabled"], name: "index_email_templates_on_enabled"
    t.index ["name", "format", "locale"], name: "index_email_templates_on_name_format_locale", unique: true
    t.index ["updated_by_id"], name: "index_email_templates_on_updated_by_id"
  end

  create_table "equipment_items", force: :cascade do |t|
    t.bigint "application_id"
    t.bigint "product_id", null: false
    t.bigint "purchase_order_id"
    t.bigint "source_evaluation_id"
    t.date "shipped_at"
    t.string "carrier"
    t.text "tracking_number"
    t.text "serial_number"
    t.text "imei"
    t.text "normalized_imei"
    t.text "normalized_serial_number"
    t.string "manufacturer_model_identity", null: false
    t.string "normalized_manufacturer", null: false
    t.datetime "withdrawn_at"
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "shipping_care_of"
    t.text "shipping_address_1"
    t.text "shipping_address_2"
    t.text "shipping_city"
    t.text "shipping_state"
    t.text "shipping_zip_code"
    t.string "disability_setup_group"
    t.string "fulfillment_source", default: "direct_vendor", null: false
    t.date "stock_received_on"
    t.datetime "stock_allocated_at"
    t.text "intake_provenance"
    t.datetime "po_assigned_at"
    t.datetime "setup_confirmed_at"
    t.bigint "acquisition_bid_group_line_id"
    t.bigint "allocation_equipment_need_id"
    t.bigint "replaced_by_equipment_item_id"
    t.datetime "unfulfilled_since"
    t.string "funding_source", default: "mat", null: false
    t.decimal "unit_cost", precision: 12, scale: 2
    t.date "delivered_on"
    t.date "installed_on"
    t.string "icc_claim_period"
    t.string "icc_external_filing_reference"
    t.datetime "icc_claimed_at"
    t.bigint "icc_claimed_by_id"
    t.string "shipping_destination", default: "constituent", null: false
    t.datetime "mat_received_at"
    t.string "trainer_handoff_method"
    t.bigint "handoff_trainer_id"
    t.datetime "trainer_handoff_planned_at"
    t.datetime "trainer_handed_off_at"
    t.index ["acquisition_bid_group_line_id"], name: "index_equipment_items_on_acquisition_bid_group_line_id"
    t.index ["allocation_equipment_need_id"], name: "index_equipment_items_on_allocation_equipment_need_id"
    t.index ["application_id"], name: "index_equipment_items_on_application_id"
    t.index ["handoff_trainer_id"], name: "index_equipment_items_on_handoff_trainer_id"
    t.index ["icc_claimed_by_id"], name: "index_equipment_items_on_icc_claimed_by_id"
    t.index ["manufacturer_model_identity", "normalized_serial_number"], name: "active_equipment_model_serial", unique: true, where: "((withdrawn_at IS NULL) AND (normalized_serial_number IS NOT NULL))"
    t.index ["normalized_imei"], name: "active_equipment_imei", unique: true, where: "((withdrawn_at IS NULL) AND (normalized_imei IS NOT NULL))"
    t.index ["product_id"], name: "index_equipment_items_on_product_id"
    t.index ["purchase_order_id"], name: "index_equipment_items_on_purchase_order_id"
    t.index ["replaced_by_equipment_item_id"], name: "index_equipment_items_on_replaced_by_equipment_item_id", unique: true
    t.index ["source_evaluation_id"], name: "index_equipment_items_on_source_evaluation_id"
    t.check_constraint "(mat_received_at IS NULL OR shipping_destination::text = 'mat_office'::text AND fulfillment_source::text = 'direct_vendor'::text AND shipped_at IS NOT NULL AND application_id IS NOT NULL) AND (handoff_trainer_id IS NULL OR shipping_destination::text = 'mat_office'::text AND application_id IS NOT NULL) AND (trainer_handoff_method IS NULL AND trainer_handoff_planned_at IS NULL OR (trainer_handoff_method::text = ANY (ARRAY['pickup'::character varying, 'staff_delivery'::character varying]::text[])) AND trainer_handoff_method IS NOT NULL AND handoff_trainer_id IS NOT NULL AND trainer_handoff_planned_at IS NOT NULL AND (mat_received_at IS NOT NULL OR fulfillment_source::text <> 'direct_vendor'::text AND stock_received_on IS NOT NULL AND setup_confirmed_at IS NOT NULL)) AND (trainer_handed_off_at IS NULL OR trainer_handoff_planned_at IS NOT NULL) AND (shipping_destination::text <> 'mat_office'::text OR delivered_on IS NULL OR trainer_handed_off_at IS NOT NULL)", name: "equipment_mat_trainer_handoff"
    t.check_constraint "fulfillment_source::text <> 'direct_vendor'::text OR application_id IS NOT NULL", name: "direct_equipment_beneficiary"
    t.check_constraint "fulfillment_source::text <> 'existing_stock'::text OR purchase_order_id IS NULL", name: "existing_stock_no_po"
    t.check_constraint "fulfillment_source::text <> 'existing_stock'::text OR stock_received_on IS NOT NULL AND intake_provenance IS NOT NULL", name: "existing_stock_provenance_required"
    t.check_constraint "fulfillment_source::text <> 'program_stock_po'::text OR purchase_order_id IS NOT NULL AND acquisition_bid_group_line_id IS NOT NULL", name: "stock_acquisition_required"
    t.check_constraint "fulfillment_source::text = 'direct_vendor'::text OR (application_id IS NULL) = (stock_allocated_at IS NULL)", name: "stock_allocation_beneficiary_paired"
    t.check_constraint "fulfillment_source::text = 'direct_vendor'::text OR application_id IS NULL OR stock_received_on IS NOT NULL AND stock_allocated_at IS NOT NULL", name: "stock_allocation_received"
    t.check_constraint "fulfillment_source::text = ANY (ARRAY['direct_vendor'::character varying, 'program_stock_po'::character varying, 'existing_stock'::character varying]::text[])", name: "equipment_source_allowed"
    t.check_constraint "funding_source::text = ANY (ARRAY['mat'::character varying, 'icanconnect'::character varying]::text[])", name: "equipment_items_funding_source"
    t.check_constraint "icc_claimed_at IS NULL AND icc_claimed_by_id IS NULL AND icc_claim_period IS NULL AND icc_external_filing_reference IS NULL OR icc_claimed_at IS NOT NULL AND icc_claimed_by_id IS NOT NULL AND icc_claim_period IS NOT NULL AND icc_external_filing_reference IS NOT NULL", name: "equipment_items_icc_claim_complete"
    t.check_constraint "shipped_at IS NULL OR application_id IS NOT NULL AND (fulfillment_source::text = 'direct_vendor'::text AND purchase_order_id IS NOT NULL OR fulfillment_source::text <> 'direct_vendor'::text AND stock_received_on IS NOT NULL)", name: "shipped_equipment_has_source"
    t.check_constraint "shipping_destination::text = ANY (ARRAY['constituent'::character varying, 'mat_office'::character varying]::text[])", name: "equipment_items_shipping_destination"
    t.check_constraint "unit_cost IS NULL OR unit_cost >= 0::numeric", name: "equipment_items_unit_cost_nonnegative"
    t.check_constraint "withdrawn_at IS NULL OR shipped_at IS NULL AND (fulfillment_source::text = 'direct_vendor'::text AND purchase_order_id IS NULL OR fulfillment_source::text <> 'direct_vendor'::text AND application_id IS NULL)", name: "withdrawn_equipment_source_resolved"
  end

  create_table "equipment_needs", force: :cascade do |t|
    t.bigint "application_id", null: false
    t.bigint "product_id", null: false
    t.bigint "source_evaluation_id"
    t.integer "remaining_quantity", null: false
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "disability_setup_group"
    t.datetime "unfulfilled_since"
    t.index ["application_id", "product_id"], name: "index_equipment_needs_on_application_id_and_product_id", unique: true
    t.index ["application_id"], name: "index_equipment_needs_on_application_id"
    t.index ["product_id"], name: "index_equipment_needs_on_product_id"
    t.index ["source_evaluation_id"], name: "index_equipment_needs_on_source_evaluation_id"
    t.check_constraint "remaining_quantity >= 0", name: "equipment_need_quantity"
  end

  create_table "evaluations", force: :cascade do |t|
    t.bigint "application_id", null: false
    t.jsonb "attendees", default: []
    t.bigint "constituent_id", null: false
    t.datetime "created_at", null: false
    t.datetime "evaluation_date"
    t.integer "evaluation_type"
    t.bigint "evaluator_id", null: false
    t.string "location"
    t.text "needs"
    t.text "notes"
    t.text "post_completion_notes"
    t.jsonb "products_tried", default: []
    t.text "reschedule_reason"
    t.integer "status", default: 0
    t.datetime "updated_at", null: false
    t.datetime "appointment_completed_at"
    t.datetime "report_submitted_at"
    t.string "recommendation_outcome", default: "catalog_products", null: false
    t.text "recommendation_notes"
    t.text "working_notes"
    t.string "assignment_operation_id"
    t.string "funding_source"
    t.date "funding_service_on"
    t.decimal "hourly_rate", precision: 12, scale: 2
    t.decimal "billable_hours", precision: 8, scale: 2
    t.decimal "mileage", precision: 8, scale: 2
    t.decimal "mileage_rate", precision: 6, scale: 3
    t.string "vendor_invoice_number"
    t.integer "lock_version", default: 0, null: false
    t.string "icc_claim_period"
    t.string "icc_external_filing_reference"
    t.datetime "icc_claimed_at"
    t.bigint "icc_claimed_by_id"
    t.string "shipping_destination"
    t.bigint "provider_id"
    t.index ["application_id"], name: "index_evaluations_on_application_id"
    t.index ["application_id"], name: "index_evaluations_one_open_per_application", unique: true, where: "(status <> ALL (ARRAY[3, 4]))"
    t.index ["constituent_id"], name: "index_evaluations_on_constituent_id"
    t.index ["evaluator_id"], name: "index_evaluations_on_evaluator_id"
    t.index ["icc_claimed_by_id"], name: "index_evaluations_on_icc_claimed_by_id"
    t.index ["provider_id"], name: "index_evaluations_on_provider_id"
    t.check_constraint "billable_hours IS NULL OR billable_hours >= 0::numeric", name: "evaluations_billable_hours_nonnegative"
    t.check_constraint "funding_source IS NULL OR (funding_source::text = ANY (ARRAY['mat'::character varying, 'icanconnect'::character varying]::text[]))", name: "evaluations_funding_source"
    t.check_constraint "hourly_rate IS NULL OR hourly_rate >= 0::numeric", name: "evaluations_hourly_rate_nonnegative"
    t.check_constraint "icc_claimed_at IS NULL AND icc_claimed_by_id IS NULL AND icc_claim_period IS NULL AND icc_external_filing_reference IS NULL OR icc_claimed_at IS NOT NULL AND icc_claimed_by_id IS NOT NULL AND icc_claim_period IS NOT NULL AND icc_external_filing_reference IS NOT NULL", name: "evaluations_icc_claim_complete"
    t.check_constraint "mileage IS NULL OR mileage >= 0::numeric", name: "evaluations_mileage_nonnegative"
    t.check_constraint "mileage_rate IS NULL OR mileage_rate >= 0::numeric", name: "evaluations_mileage_rate_nonnegative"
    t.check_constraint "shipping_destination::text = ANY (ARRAY['constituent'::character varying, 'mat_office'::character varying]::text[])", name: "evaluations_shipping_plan"
  end

  create_table "evaluations_products", id: false, force: :cascade do |t|
    t.bigint "evaluation_id", null: false
    t.bigint "product_id", null: false
    t.index ["evaluation_id"], name: "index_evaluations_products_on_evaluation_id"
    t.index ["product_id"], name: "index_evaluations_products_on_product_id"
  end

  create_table "events", force: :cascade do |t|
    t.string "action", null: false
    t.bigint "auditable_id"
    t.string "auditable_type"
    t.datetime "created_at", null: false
    t.string "ip_address"
    t.jsonb "metadata", default: {}, null: false
    t.datetime "updated_at", null: false
    t.string "user_agent"
    t.bigint "user_id", null: false
    t.text "change_values"
    t.index "((metadata ->> 'application_id'::text))", name: "index_events_on_metadata_application_id", where: "((metadata ->> 'application_id'::text) IS NOT NULL)"
    t.index "((metadata ->> 'evaluation_id'::text))", name: "index_events_on_metadata_evaluation_id", where: "((metadata ->> 'evaluation_id'::text) IS NOT NULL)"
    t.index "((metadata ->> 'training_session_id'::text))", name: "index_events_on_metadata_training_session_id", where: "((metadata ->> 'training_session_id'::text) IS NOT NULL)"
    t.index "action, ((metadata ->> 'operation_id'::text))", name: "index_events_on_legacy_mail_removal_operation", unique: true, where: "(((action)::text = ANY (ARRAY[('email_delivery_legacy_job_removal_requested'::character varying)::text, ('email_delivery_legacy_job_removed'::character varying)::text])) AND (NULLIF(btrim((metadata ->> 'operation_id'::text)), ''::text) IS NOT NULL))"
    t.index "action, ((metadata ->> 'request_id'::text))", name: "index_events_on_delivery_outcome_request", unique: true, where: "(((action)::text = ANY (ARRAY[('email_delivery_suppressed'::character varying)::text, ('email_delivery_configuration_error'::character varying)::text, ('email_delivery_enqueue_failed'::character varying)::text, ('essential_communication_submitted'::character varying)::text])) AND (NULLIF(btrim((metadata ->> 'request_id'::text)), ''::text) IS NOT NULL))"
    t.index ["action", "auditable_type", "auditable_id"], name: "index_events_on_action_and_auditable"
    t.index ["auditable_type", "auditable_id"], name: "index_events_on_auditable"
    t.index ["metadata"], name: "index_events_on_metadata", using: :gin
    t.index ["user_id"], name: "index_events_on_user_id"
    t.check_constraint "jsonb_typeof(metadata) = 'object'::text", name: "events_metadata_object"
  end

  create_table "feature_flags", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.boolean "enabled", default: false, null: false
    t.string "name", null: false
    t.datetime "updated_at", null: false
    t.bigint "delivery_generation", default: 0, null: false
    t.index ["name"], name: "index_feature_flags_on_name", unique: true
  end

  create_table "guardian_relationships", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "dependent_id", null: false
    t.bigint "guardian_id", null: false
    t.string "portal_creation_fingerprint"
    t.string "portal_creation_key"
    t.string "relationship_type"
    t.datetime "updated_at", null: false
    t.index ["dependent_id"], name: "index_guardian_relationships_on_dependent_id"
    t.index ["guardian_id", "dependent_id"], name: "index_guardian_relationships_on_guardian_id_and_dependent_id", unique: true
    t.index ["guardian_id", "portal_creation_key"], name: "index_guardian_relationships_on_guardian_and_creation_key", unique: true, where: "(portal_creation_key IS NOT NULL)"
    t.index ["guardian_id"], name: "index_guardian_relationships_on_guardian_id"
    t.check_constraint "(portal_creation_key IS NULL) = (portal_creation_fingerprint IS NULL)", name: "guardian_relationships_portal_creation_pair_check"
  end

  create_table "icanconnect_settings", force: :cascade do |t|
    t.date "starts_on"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.check_constraint "id = 1", name: "icanconnect_settings_singleton"
  end

  create_table "invoice_generation_failures", force: :cascade do |t|
    t.bigint "vendor_id", null: false
    t.datetime "attempted_at", null: false
    t.datetime "cutoff", null: false
    t.string "error_category", null: false
    t.integer "attempts", default: 1, null: false
    t.datetime "resolved_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["vendor_id"], name: "index_invoice_generation_failures_on_vendor_id"
    t.index ["vendor_id"], name: "index_unresolved_invoice_generation_failures", unique: true, where: "(resolved_at IS NULL)"
  end

  create_table "invoices", force: :cascade do |t|
    t.datetime "approved_at"
    t.datetime "check_cashed_at"
    t.string "check_cashed_by"
    t.datetime "check_issued_at"
    t.string "check_number"
    t.datetime "created_at", null: false
    t.datetime "end_date", null: false
    t.string "gad_invoice_reference"
    t.string "invoice_number", null: false
    t.text "notes"
    t.datetime "payment_date"
    t.text "payment_notes"
    t.datetime "payment_recorded_at"
    t.string "payment_reference"
    t.datetime "start_date", null: false
    t.integer "status", default: 1, null: false
    t.decimal "total_amount", precision: 10, scale: 2, default: "0.0", null: false
    t.datetime "updated_at", null: false
    t.bigint "vendor_id", null: false
    t.bigint "paid_by_id"
    t.integer "payment_method"
    t.index ["approved_at"], name: "index_invoices_on_approved_at"
    t.index ["check_cashed_at"], name: "index_invoices_on_check_cashed_at"
    t.index ["check_issued_at"], name: "index_invoices_on_check_issued_at"
    t.index ["check_number"], name: "index_invoices_on_check_number"
    t.index ["gad_invoice_reference"], name: "index_invoices_on_gad_invoice_reference"
    t.index ["invoice_number"], name: "index_invoices_on_invoice_number", unique: true
    t.index ["paid_by_id"], name: "index_invoices_on_paid_by_id"
    t.index ["payment_date"], name: "index_invoices_on_payment_date"
    t.index ["payment_recorded_at"], name: "index_invoices_on_payment_recorded_at"
    t.index ["start_date", "end_date"], name: "index_invoices_on_start_date_and_end_date"
    t.index ["status"], name: "index_invoices_on_status"
    t.index ["vendor_id", "status"], name: "index_invoices_on_vendor_id_and_status"
    t.index ["vendor_id"], name: "index_invoices_on_vendor_id"
  end

  create_table "mileage_rates", force: :cascade do |t|
    t.date "effective_on", null: false
    t.decimal "dollars_per_mile", precision: 6, scale: 3, null: false
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["effective_on"], name: "index_mileage_rates_on_effective_on", unique: true
    t.check_constraint "dollars_per_mile >= 0::numeric", name: "mileage_rates_nonnegative"
  end

  create_table "notifications", force: :cascade do |t|
    t.string "action"
    t.bigint "actor_id"
    t.boolean "audited", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "delivered_at"
    t.string "delivery_status"
    t.string "message_id"
    t.jsonb "metadata"
    t.bigint "notifiable_id"
    t.string "notifiable_type", null: false
    t.datetime "opened_at"
    t.datetime "read_at"
    t.bigint "recipient_id", null: false
    t.datetime "updated_at", null: false
    t.index ["actor_id"], name: "index_notifications_on_actor_id"
    t.index ["audited"], name: "index_notifications_on_audited"
    t.index ["message_id"], name: "index_notifications_on_message_id"
    t.index ["notifiable_type", "notifiable_id"], name: "index_notifications_on_notifiable"
    t.index ["recipient_id"], name: "index_notifications_on_recipient_id"
  end

  create_table "policies", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "key"
    t.datetime "updated_at", null: false
    t.integer "value"
    t.index ["key"], name: "index_policies_on_key", unique: true
  end

  create_table "policy_changes", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "new_value"
    t.bigint "policy_id", null: false
    t.integer "previous_value"
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["policy_id"], name: "index_policy_changes_on_policy_id"
    t.index ["user_id"], name: "index_policy_changes_on_user_id"
  end

  create_table "print_queue_items", force: :cascade do |t|
    t.bigint "admin_id"
    t.bigint "application_id"
    t.bigint "constituent_id", null: false
    t.datetime "created_at", null: false
    t.integer "letter_type", null: false
    t.datetime "printed_at"
    t.integer "status", default: 0, null: false
    t.datetime "updated_at", null: false
    t.string "delivery_key"
    t.jsonb "delivery_context"
    t.jsonb "delivery_identity"
    t.datetime "released_at"
    t.datetime "canceled_at"
    t.string "cancellation_reason"
    t.bigint "secure_request_form_id"
    t.datetime "mail_handoff_at"
    t.bigint "mail_handoff_by_id"
    t.datetime "mail_discarded_at"
    t.datetime "follow_up_closed_at"
    t.boolean "large_print", default: false, null: false
    t.index ["admin_id"], name: "index_print_queue_items_on_admin_id"
    t.index ["application_id"], name: "index_print_queue_items_on_application_id"
    t.index ["constituent_id"], name: "index_print_queue_items_on_constituent_id"
    t.index ["delivery_key"], name: "index_print_queue_items_on_delivery_key", unique: true, where: "(delivery_key IS NOT NULL)"
    t.index ["mail_handoff_by_id"], name: "index_print_queue_items_on_mail_handoff_by_id"
    t.index ["secure_request_form_id"], name: "index_print_queue_items_on_secure_request_form_id"
    t.check_constraint "letter_type >= 0 AND letter_type <= 13", name: "check_print_queue_items_on_letter_type"
  end

  create_table "product_resources", force: :cascade do |t|
    t.bigint "product_id", null: false
    t.string "title", null: false
    t.string "locale", null: false
    t.text "url"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["product_id", "locale"], name: "index_product_resources_on_product_id_and_locale"
    t.index ["product_id"], name: "index_product_resources_on_product_id"
  end

  create_table "products", force: :cascade do |t|
    t.datetime "archived_at"
    t.text "compatibility_notes"
    t.datetime "created_at", null: false
    t.text "description"
    t.text "device_types", default: [], array: true
    t.string "documentation_url"
    t.text "features"
    t.string "manufacturer"
    t.string "model_number"
    t.string "name"
    t.decimal "price"
    t.datetime "updated_at", null: false
    t.string "category", default: "devices", null: false
    t.text "eligible_disability_groups", default: [], null: false, array: true
    t.string "catalog_key"
    t.boolean "model_confirmed", default: false, null: false
    t.string "manufacturer_model_identity"
    t.decimal "msrp", precision: 12, scale: 2
    t.index ["catalog_key"], name: "index_products_on_catalog_key", unique: true
    t.index ["device_types"], name: "index_products_on_device_types", using: :gin
    t.index ["manufacturer_model_identity"], name: "index_products_on_confirmed_model_identity", unique: true, where: "(model_confirmed = true)"
    t.check_constraint "NOT model_confirmed OR manufacturer_model_identity IS NOT NULL", name: "products_confirmed_identity_present"
    t.check_constraint "msrp IS NULL OR msrp >= 0::numeric", name: "products_msrp_nonnegative"
  end

  create_table "proof_reviews", force: :cascade do |t|
    t.bigint "admin_id", null: false
    t.bigint "application_id", null: false
    t.datetime "created_at", null: false
    t.text "notes"
    t.integer "proof_type"
    t.text "rejection_reason"
    t.string "rejection_reason_code"
    t.datetime "reviewed_at", null: false
    t.integer "status"
    t.integer "submission_method"
    t.datetime "updated_at", null: false
    t.string "decision_key", null: false
    t.string "decision_fingerprint", null: false
    t.bigint "reviewed_blob_id"
    t.index ["admin_id", "created_at"], name: "index_proof_reviews_on_admin_id_and_created_at"
    t.index ["admin_id"], name: "index_proof_reviews_on_admin_id"
    t.index ["application_id", "decision_key"], name: "index_proof_reviews_on_application_id_and_decision_key", unique: true
    t.index ["application_id", "proof_type", "created_at"], name: "idx_on_application_id_proof_type_created_at_4b8ffa7c5f"
    t.index ["application_id", "proof_type", "reviewed_at", "id"], name: "index_proof_reviews_on_decision_history"
    t.index ["application_id", "proof_type", "status"], name: "idx_on_application_id_proof_type_status_78cb268d0d"
    t.index ["application_id"], name: "index_proof_reviews_on_application_id"
    t.index ["rejection_reason_code"], name: "index_proof_reviews_on_rejection_reason_code"
    t.index ["reviewed_at"], name: "index_proof_reviews_on_reviewed_at"
    t.index ["status"], name: "index_proof_reviews_on_status"
    t.check_constraint "submission_method IS NULL OR (submission_method = ANY (ARRAY[0, 1, 2, 3, 4]))", name: "proof_reviews_submission_method_check"
  end

  create_table "purchase_order_shipping_requests", force: :cascade do |t|
    t.bigint "purchase_order_id", null: false
    t.bigint "requested_by_id", null: false
    t.string "recipient_email", null: false
    t.text "shipping_instructions"
    t.string "public_token_digest", null: false
    t.uuid "request_batch_id", null: false
    t.integer "status", default: 0, null: false
    t.string "delivery_status", default: "pending", null: false
    t.datetime "sent_at", null: false
    t.datetime "expires_at", null: false
    t.datetime "submitted_at"
    t.datetime "revoked_at"
    t.datetime "expiration_recorded_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "vendor_id", null: false
    t.index ["public_token_digest"], name: "index_purchase_order_shipping_requests_on_public_token_digest", unique: true
    t.index ["purchase_order_id"], name: "index_purchase_order_shipping_requests_on_purchase_order_id"
    t.index ["requested_by_id"], name: "index_purchase_order_shipping_requests_on_requested_by_id"
    t.index ["vendor_id"], name: "index_purchase_order_shipping_requests_on_vendor_id"
  end

  create_table "purchase_orders", force: :cascade do |t|
    t.string "number", null: false
    t.string "normalized_number", null: false
    t.date "sent_at"
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "purpose", default: "direct_to_constituents", null: false
    t.text "shipping_care_of"
    t.text "shipping_address_1"
    t.text "shipping_address_2"
    t.text "shipping_city"
    t.text "shipping_state"
    t.text "shipping_zip_code"
    t.string "funding_source", default: "mat", null: false
    t.decimal "shipping_cost", precision: 12, scale: 2
    t.decimal "other_cost", precision: 12, scale: 2
    t.decimal "invoice_total", precision: 12, scale: 2
    t.string "other_cost_category"
    t.string "vendor_invoice_number"
    t.string "vendor_name"
    t.date "invoice_on"
    t.string "icc_claim_period"
    t.string "icc_external_filing_reference"
    t.datetime "icc_claimed_at"
    t.bigint "icc_claimed_by_id"
    t.decimal "tax_cost", precision: 12, scale: 2
    t.index ["icc_claimed_by_id"], name: "index_purchase_orders_on_icc_claimed_by_id"
    t.index ["normalized_number"], name: "index_purchase_orders_on_unique_number", unique: true
    t.check_constraint "funding_source::text = ANY (ARRAY['mat'::character varying, 'icanconnect'::character varying]::text[])", name: "purchase_orders_funding_source"
    t.check_constraint "icc_claimed_at IS NULL AND icc_claimed_by_id IS NULL AND icc_claim_period IS NULL AND icc_external_filing_reference IS NULL OR icc_claimed_at IS NOT NULL AND icc_claimed_by_id IS NOT NULL AND icc_claim_period IS NOT NULL AND icc_external_filing_reference IS NOT NULL", name: "purchase_orders_icc_claim_complete"
    t.check_constraint "invoice_total IS NULL OR invoice_total >= 0::numeric", name: "purchase_orders_invoice_total_nonnegative"
    t.check_constraint "other_cost IS NULL OR other_cost >= 0::numeric", name: "purchase_orders_other_cost_nonnegative"
    t.check_constraint "purpose::text = ANY (ARRAY['direct_to_constituents'::character varying, 'program_stock'::character varying]::text[])", name: "purchase_orders_purpose"
    t.check_constraint "shipping_cost IS NULL OR shipping_cost >= 0::numeric", name: "purchase_orders_shipping_cost_nonnegative"
    t.check_constraint "tax_cost IS NULL OR tax_cost >= 0::numeric", name: "purchase_orders_tax_cost_nonnegative"
  end

  create_table "recovery_requests", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "details"
    t.string "ip_address"
    t.datetime "resolved_at"
    t.integer "resolved_by_id"
    t.string "status"
    t.datetime "updated_at", null: false
    t.text "user_agent"
    t.bigint "user_id", null: false
    t.string "verification_method"
    t.string "verification_result"
    t.string "verification_reference", limit: 200
    t.index ["user_id"], name: "index_recovery_requests_on_user_id"
    t.index ["user_id"], name: "index_recovery_requests_one_pending_per_user", unique: true, where: "((status)::text = 'pending'::text)"
  end

  create_table "registration_verifications", force: :cascade do |t|
    t.text "email", null: false
    t.string "locale", default: "en", null: false
    t.datetime "expires_at", null: false
    t.datetime "consumed_at"
    t.bigint "created_user_id"
    t.string "delivery_status", default: "pending", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_user_id"], name: "index_registration_verifications_on_created_user_id"
    t.index ["expires_at"], name: "index_registration_verifications_on_expires_at"
  end

  create_table "rejection_reasons", force: :cascade do |t|
    t.text "body", null: false
    t.string "code", null: false
    t.datetime "created_at", null: false
    t.string "locale", default: "en", null: false
    t.boolean "needs_sync", default: false, null: false
    t.text "previous_body"
    t.string "proof_type", null: false
    t.datetime "updated_at", null: false
    t.bigint "updated_by_id"
    t.integer "version", default: 1, null: false
    t.index ["code", "proof_type", "locale"], name: "index_rejection_reasons_on_code_proof_type_locale", unique: true
    t.index ["updated_by_id"], name: "index_rejection_reasons_on_updated_by_id"
  end

  create_table "role_capabilities", force: :cascade do |t|
    t.string "capability", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["user_id", "capability"], name: "index_role_capabilities_on_user_id_and_capability", unique: true
    t.index ["user_id"], name: "index_role_capabilities_on_user_id"
  end

  create_table "secure_request_forms", force: :cascade do |t|
    t.bigint "application_id", null: false
    t.datetime "created_at", null: false
    t.datetime "expires_at", null: false
    t.integer "kind", default: 0, null: false
    t.string "public_token_digest", null: false
    t.integer "recipient_channel", null: false
    t.string "recipient_email"
    t.bigint "recipient_id"
    t.string "recipient_phone"
    t.string "recipient_relationship_type"
    t.integer "recipient_role", null: false
    t.string "request_batch_id", null: false
    t.bigint "requested_by_id"
    t.datetime "revoked_at"
    t.datetime "sent_at", null: false
    t.integer "status", default: 0, null: false
    t.datetime "submitted_at"
    t.datetime "updated_at", null: false
    t.bigint "delivery_owner_id"
    t.string "delivery_source"
    t.datetime "expiration_recorded_at"
    t.string "recipient_name"
    t.index ["application_id", "kind", "recipient_id", "sent_at"], name: "idx_secure_request_forms_on_app_kind_recipient_sent_at"
    t.index ["application_id", "kind", "recipient_id"], name: "idx_secure_request_forms_one_active_id_proof_recipient", unique: true, where: "((status = 0) AND (kind = 1))"
    t.index ["application_id", "kind", "recipient_id"], name: "idx_secure_request_forms_one_active_income_proof_recipient", unique: true, where: "((status = 0) AND (kind = 3))"
    t.index ["application_id", "kind", "recipient_id"], name: "idx_secure_request_forms_one_active_provider_recipient", unique: true, where: "((status = 0) AND (kind = 0))"
    t.index ["application_id", "kind", "recipient_id"], name: "idx_secure_request_forms_one_active_residency_proof_recipient", unique: true, where: "((status = 0) AND (kind = 2))"
    t.index ["application_id", "kind", "request_batch_id"], name: "idx_secure_request_forms_on_app_kind_batch"
    t.index ["application_id"], name: "idx_secure_request_forms_one_active_certification_upload", unique: true, where: "((status = 0) AND (kind = 4))"
    t.index ["application_id"], name: "index_secure_request_forms_on_application_id"
    t.index ["delivery_owner_id"], name: "index_secure_request_forms_on_delivery_owner_id"
    t.index ["expires_at"], name: "index_secure_request_forms_on_open_expiration", where: "((status = 0) AND (submitted_at IS NULL) AND (revoked_at IS NULL) AND (expiration_recorded_at IS NULL))"
    t.index ["public_token_digest"], name: "idx_secure_request_forms_on_public_token_digest", unique: true
    t.index ["recipient_id"], name: "index_secure_request_forms_on_recipient_id"
    t.index ["request_batch_id"], name: "idx_secure_request_forms_one_pending_email_switch", unique: true, where: "(status = 3)"
    t.index ["requested_by_id"], name: "index_secure_request_forms_on_requested_by_id"
    t.check_constraint "(status = ANY (ARRAY[0, 1, 2])) OR status = 3 AND (kind = ANY (ARRAY[1, 2, 3])) AND recipient_channel = 0", name: "secure_request_forms_status_check"
    t.check_constraint "kind <> 4 OR recipient_id IS NULL AND delivery_owner_id IS NULL AND delivery_source IS NULL AND recipient_role = 2 AND recipient_channel = 0 AND recipient_email IS NOT NULL", name: "secure_request_forms_certification_provider_check"
    t.check_constraint "kind = 4 OR recipient_id IS NOT NULL AND (recipient_role = ANY (ARRAY[0, 1]))", name: "secure_request_forms_user_recipient_check"
    t.check_constraint "kind = ANY (ARRAY[0, 1, 2, 3, 4])", name: "secure_request_forms_kind_check"
    t.check_constraint "recipient_channel = ANY (ARRAY[0, 1, 2])", name: "secure_request_forms_recipient_channel_check"
    t.check_constraint "recipient_role = ANY (ARRAY[0, 1, 2])", name: "secure_request_forms_recipient_role_check"
  end

  create_table "sessions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "expires_at"
    t.integer "failed_attempts", default: 0
    t.string "ip_address"
    t.datetime "updated_at", null: false
    t.string "user_agent"
    t.bigint "user_id", null: false
    t.datetime "last_active_at", null: false
    t.string "session_token_digest", null: false
    t.datetime "reauthenticated_at"
    t.bigint "reauthenticated_security_version"
    t.bigint "mfa_verified_security_version"
    t.index ["expires_at"], name: "index_sessions_on_expires_at"
    t.index ["session_token_digest"], name: "index_sessions_on_session_token_digest", unique: true
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "sms_credentials", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "last_sent_at", null: false
    t.string "phone_number", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.datetime "verified_at"
    t.index ["user_id", "phone_number"], name: "index_sms_credentials_on_user_id_and_phone_number", unique: true
    t.index ["user_id"], name: "index_sms_credentials_on_user_id"
    t.index ["verified_at"], name: "index_sms_credentials_on_verified_at"
  end

  create_table "sms_verification_attempts", force: :cascade do |t|
    t.string "service_sid", null: false
    t.string "destination_digest", null: false
    t.text "phone_number", null: false
    t.string "purpose", null: false
    t.string "owner_digest", null: false
    t.string "verification_sid"
    t.datetime "issued_at", null: false
    t.datetime "expires_at", null: false
    t.datetime "ownership_expires_at", null: false
    t.datetime "last_sent_at"
    t.string "send_version"
    t.datetime "sending_until"
    t.string "check_version"
    t.datetime "checking_until"
    t.integer "checks_count", default: 0, null: false
    t.datetime "approved_at"
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ownership_expires_at"], name: "index_sms_verification_attempts_on_ownership_expires_at"
    t.index ["service_sid", "destination_digest"], name: "index_sms_verification_on_active_destination", unique: true, where: "(finished_at IS NULL)"
  end

  create_table "solid_cache_entries", force: :cascade do |t|
    t.integer "byte_size", null: false
    t.datetime "created_at", null: false
    t.binary "key", null: false
    t.bigint "key_hash", null: false
    t.binary "value", null: false
    t.index ["byte_size"], name: "index_solid_cache_entries_on_byte_size"
    t.index ["key_hash", "byte_size"], name: "index_solid_cache_entries_on_key_hash_and_byte_size"
    t.index ["key_hash"], name: "index_solid_cache_entries_on_key_hash", unique: true
  end

  create_table "totp_credentials", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "last_used_at", null: false
    t.string "nickname", null: false
    t.text "secret", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["user_id"], name: "index_totp_credentials_on_user_id"
  end

  create_table "trainer_billing_terms", force: :cascade do |t|
    t.bigint "trainer_id", null: false
    t.date "effective_on", null: false
    t.string "billing_method", null: false
    t.decimal "labor_rate", precision: 12, scale: 2, null: false
    t.decimal "travel_hourly_rate", precision: 12, scale: 2
    t.boolean "staff_mileage", default: false, null: false
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["trainer_id", "effective_on"], name: "index_trainer_billing_terms_on_trainer_id_and_effective_on", unique: true
    t.check_constraint "labor_rate > 0::numeric AND (travel_hourly_rate IS NULL OR travel_hourly_rate > 0::numeric)", name: "trainer_billing_rates_positive"
  end

  create_table "training_session_equipment_items", force: :cascade do |t|
    t.bigint "training_session_id", null: false
    t.bigint "equipment_item_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "purpose", default: "used_for_training", null: false
    t.index ["equipment_item_id"], name: "index_training_session_equipment_items_on_equipment_item_id"
    t.index ["training_session_id", "equipment_item_id", "purpose"], name: "unique_training_equipment_purpose", unique: true
    t.index ["training_session_id"], name: "index_training_session_equipment_items_on_training_session_id"
    t.check_constraint "purpose::text = ANY (ARRAY['used_for_training'::character varying, 'delivered_during_visit'::character varying]::text[])", name: "training_equipment_purpose_valid"
  end

  create_table "training_sessions", force: :cascade do |t|
    t.bigint "application_id", null: false
    t.integer "cancellation_initiator"
    t.text "cancellation_reason"
    t.datetime "cancelled_at"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.decimal "duration_hours", precision: 5, scale: 2, default: "2.0", null: false
    t.string "location"
    t.text "no_show_notes"
    t.text "internal_notes"
    t.bigint "product_trained_on_id"
    t.text "reschedule_reason"
    t.datetime "scheduled_for"
    t.integer "status", default: 0
    t.bigint "trainer_id", null: false
    t.datetime "updated_at", null: false
    t.text "constituent_summary"
    t.string "summary_locale"
    t.datetime "report_submitted_at"
    t.string "assignment_operation_id"
    t.string "funding_source", null: false
    t.date "funding_service_on"
    t.decimal "hourly_rate", precision: 12, scale: 2
    t.decimal "billable_hours", precision: 8, scale: 2
    t.decimal "mileage", precision: 8, scale: 2
    t.decimal "mileage_rate", precision: 6, scale: 3
    t.string "vendor_invoice_number"
    t.integer "lock_version", default: 0, null: false
    t.string "icc_claim_period"
    t.string "icc_external_filing_reference"
    t.datetime "icc_claimed_at"
    t.bigint "icc_claimed_by_id"
    t.bigint "training_trip_id"
    t.integer "planned_minutes"
    t.datetime "actual_started_at"
    t.decimal "fixed_visit_fee", precision: 12, scale: 2
    t.bigint "provider_id"
    t.index ["application_id"], name: "index_training_sessions_on_application_id"
    t.index ["application_id"], name: "index_training_sessions_one_open_per_application", unique: true, where: "(status = ANY (ARRAY[0, 1, 2]))"
    t.index ["icc_claimed_by_id"], name: "index_training_sessions_on_icc_claimed_by_id"
    t.index ["product_trained_on_id"], name: "index_training_sessions_on_product_trained_on_id"
    t.index ["provider_id"], name: "index_training_sessions_on_provider_id"
    t.index ["trainer_id"], name: "index_training_sessions_on_trainer_id"
    t.index ["training_trip_id"], name: "index_training_sessions_on_training_trip_id"
    t.check_constraint "billable_hours IS NULL OR billable_hours >= 0::numeric", name: "training_sessions_billable_hours_nonnegative"
    t.check_constraint "funding_source IS NULL OR (funding_source::text = ANY (ARRAY['mat'::character varying, 'icanconnect'::character varying]::text[]))", name: "training_sessions_funding_source"
    t.check_constraint "hourly_rate IS NULL OR hourly_rate >= 0::numeric", name: "training_sessions_hourly_rate_nonnegative"
    t.check_constraint "icc_claimed_at IS NULL AND icc_claimed_by_id IS NULL AND icc_claim_period IS NULL AND icc_external_filing_reference IS NULL OR icc_claimed_at IS NOT NULL AND icc_claimed_by_id IS NOT NULL AND icc_claim_period IS NOT NULL AND icc_external_filing_reference IS NOT NULL", name: "training_sessions_icc_claim_complete"
    t.check_constraint "mileage IS NULL OR mileage >= 0::numeric", name: "training_sessions_mileage_nonnegative"
    t.check_constraint "mileage_rate IS NULL OR mileage_rate >= 0::numeric", name: "training_sessions_mileage_rate_nonnegative"
  end

  create_table "training_trips", force: :cascade do |t|
    t.bigint "trainer_id", null: false
    t.date "service_date", null: false
    t.string "origin", null: false
    t.string "destination", null: false
    t.decimal "mileage", precision: 8, scale: 2
    t.decimal "mileage_rate", precision: 6, scale: 3
    t.decimal "travel_hours", precision: 8, scale: 2
    t.decimal "travel_hourly_rate", precision: 12, scale: 2
    t.string "vendor_invoice_number"
    t.string "icc_claim_period"
    t.string "icc_external_filing_reference"
    t.datetime "icc_claimed_at"
    t.bigint "icc_claimed_by_id"
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["icc_claimed_by_id"], name: "index_training_trips_on_icc_claimed_by_id"
    t.index ["service_date"], name: "index_training_trips_on_service_date"
    t.index ["trainer_id", "service_date"], name: "index_training_trips_on_trainer_id_and_service_date"
  end

  create_table "user_email_search_tokens", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "token_digest", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["token_digest"], name: "index_user_email_search_tokens_on_token_digest"
    t.index ["user_id", "token_digest"], name: "index_user_email_search_tokens_on_user_id_and_token_digest", unique: true
    t.index ["user_id"], name: "index_user_email_search_tokens_on_user_id"
  end

  create_table "users", force: :cascade do |t|
    t.json "availability_schedule"
    t.string "business_name"
    t.text "business_tax_id"
    t.string "city", limit: 500
    t.boolean "cognition_disability", default: false
    t.integer "communication_preference"
    t.string "county_of_residence"
    t.datetime "created_at", null: false
    t.text "date_of_birth"
    t.string "dependent_email", comment: "Optional email for dependents; if blank, uses guardian email"
    t.string "dependent_phone", comment: "Optional phone for dependents; if blank, uses guardian phone"
    t.string "email"
    t.boolean "email_verified"
    t.bigint "evaluator_id"
    t.integer "failed_attempts"
    t.string "fax"
    t.string "first_name"
    t.boolean "force_password_change", default: false, null: false
    t.boolean "hearing_disability", default: false
    t.boolean "home_internet_service", default: false
    t.bigint "income_verified_by_id"
    t.string "last_name"
    t.datetime "last_sign_in_at"
    t.string "last_sign_in_ip"
    t.datetime "last_w9_reminder_sent_at"
    t.string "locale"
    t.datetime "locked_at"
    t.bigint "certifying_professional_id"
    t.datetime "merged_at"
    t.bigint "merged_by_id"
    t.bigint "merged_into_user_id"
    t.string "middle_initial"
    t.boolean "mobility_disability", default: false
    t.boolean "needs_duplicate_review", default: false, null: false
    t.boolean "newsletter_signup", default: false
    t.string "password_digest", limit: 500, null: false
    t.string "phone", limit: 300
    t.string "phone_type", default: "voice"
    t.string "physical_address_1", limit: 1000
    t.string "physical_address_2", limit: 1000
    t.string "preferred_means_of_communication"
    t.boolean "previous_application_submitted", default: false
    t.bigint "recipient_id"
    t.string "referral_source"
    t.datetime "reset_password_sent_at"
    t.string "reset_password_token"
    t.boolean "speech_disability", default: false
    t.string "ssn_last4", limit: 300
    t.string "state", limit: 300
    t.integer "status"
    t.datetime "terms_accepted_at"
    t.string "timezone"
    t.string "type"
    t.datetime "updated_at", null: false
    t.boolean "valid_dcf", default: false
    t.integer "vendor_authorization_status"
    t.boolean "verified", default: false, null: false
    t.boolean "vision_disability", default: false
    t.integer "w9_rejections_count", default: 0, null: false
    t.integer "w9_status", default: 0, null: false
    t.string "webauthn_id"
    t.string "website_url"
    t.string "zip_code", limit: 300
    t.integer "totp_failed_attempts", default: 0, null: false
    t.datetime "totp_attempt_window_started_at"
    t.bigint "security_version", default: 0, null: false
    t.boolean "large_print_letters", default: false, null: false
    t.index ["business_name"], name: "index_users_on_business_name"
    t.index ["certifying_professional_id"], name: "index_users_on_certifying_professional_id"
    t.index ["dependent_email"], name: "index_users_on_dependent_email"
    t.index ["dependent_phone"], name: "index_users_on_dependent_phone"
    t.index ["email"], name: "index_users_on_email"
    t.index ["email"], name: "index_users_on_email_unique", unique: true
    t.index ["evaluator_id"], name: "index_users_on_evaluator_id"
    t.index ["income_verified_by_id"], name: "index_users_on_income_verified_by_id"
    t.index ["merged_by_id"], name: "index_users_on_merged_by_id"
    t.index ["merged_into_user_id"], name: "index_users_on_merged_into_user_id"
    t.index ["phone"], name: "index_users_on_phone", where: "(phone IS NOT NULL)"
    t.index ["phone"], name: "index_users_on_phone_unique", unique: true, where: "(phone IS NOT NULL)"
    t.index ["phone_type"], name: "index_users_on_phone_type"
    t.index ["recipient_id"], name: "index_users_on_recipient_id"
    t.index ["reset_password_token"], name: "index_users_on_reset_password_token", unique: true
    t.index ["type"], name: "index_users_on_type"
    t.index ["w9_rejections_count"], name: "index_users_on_w9_rejections_count", where: "((type)::text = 'Users::Vendor'::text)"
    t.index ["w9_status"], name: "index_users_on_w9_status", where: "((type)::text = 'Users::Vendor'::text)"
    t.index ["webauthn_id"], name: "index_users_on_webauthn_id", unique: true
    t.check_constraint "security_version >= 0", name: "users_security_version_nonnegative"
    t.check_constraint "totp_failed_attempts >= 0", name: "users_totp_failed_attempts_nonnegative"
  end

  create_table "vendor_secure_request_forms", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "expires_at", null: false
    t.integer "kind", default: 0, null: false
    t.string "public_token_digest", null: false
    t.string "recipient_email", null: false
    t.string "request_batch_id", null: false
    t.bigint "requested_by_id"
    t.datetime "revoked_at"
    t.datetime "sent_at", null: false
    t.integer "status", default: 0, null: false
    t.datetime "submitted_at"
    t.datetime "updated_at", null: false
    t.bigint "vendor_id", null: false
    t.datetime "expiration_recorded_at"
    t.index ["expires_at"], name: "index_vendor_secure_forms_on_open_expiration", where: "((status = 0) AND (submitted_at IS NULL) AND (revoked_at IS NULL) AND (expiration_recorded_at IS NULL))"
    t.index ["public_token_digest"], name: "idx_vendor_secure_forms_on_public_token_digest", unique: true
    t.index ["requested_by_id"], name: "index_vendor_secure_request_forms_on_requested_by_id"
    t.index ["vendor_id", "kind", "sent_at"], name: "idx_vendor_secure_forms_on_vendor_kind_sent_at"
    t.index ["vendor_id", "kind"], name: "idx_vendor_secure_forms_one_active_w9_vendor", unique: true, where: "((status = 0) AND (kind = 0))"
    t.index ["vendor_id"], name: "index_vendor_secure_request_forms_on_vendor_id"
    t.check_constraint "kind = 0", name: "vendor_secure_request_forms_kind_check"
    t.check_constraint "status = ANY (ARRAY[0, 1, 2])", name: "vendor_secure_request_forms_status_check"
  end

  create_table "voucher_transaction_products", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "product_id", null: false
    t.integer "quantity", default: 1, null: false
    t.datetime "updated_at", null: false
    t.bigint "voucher_transaction_id", null: false
    t.index ["product_id"], name: "index_voucher_transaction_products_on_product_id"
    t.index ["voucher_transaction_id", "product_id"], name: "idx_on_voucher_txn_product"
    t.index ["voucher_transaction_id"], name: "index_voucher_transaction_products_on_voucher_transaction_id"
  end

  create_table "voucher_transaction_shipments", force: :cascade do |t|
    t.bigint "voucher_transaction_id", null: false
    t.string "tracking_number", null: false
    t.string "normalized_tracking_number", null: false
    t.date "dispatched_on"
    t.text "contents"
    t.bigint "created_by_id", null: false
    t.bigint "updated_by_id"
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_id"], name: "index_voucher_transaction_shipments_on_created_by_id"
    t.index ["updated_by_id"], name: "index_voucher_transaction_shipments_on_updated_by_id"
    t.index ["voucher_transaction_id", "normalized_tracking_number"], name: "index_shipments_on_transaction_and_tracking", unique: true
  end

  create_table "voucher_transactions", force: :cascade do |t|
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.datetime "created_at", null: false
    t.bigint "invoice_id"
    t.text "notes"
    t.datetime "processed_at"
    t.string "reference_number"
    t.integer "status", default: 0, null: false
    t.integer "transaction_type", default: 0, null: false
    t.datetime "updated_at", null: false
    t.bigint "vendor_id", null: false
    t.bigint "voucher_id", null: false
    t.integer "fulfillment_mode", default: 0, null: false
    t.integer "fulfillment_version", default: 0, null: false
    t.string "submission_id"
    t.datetime "billing_hold_at"
    t.bigint "billing_hold_by_id"
    t.text "billing_hold_reason"
    t.index ["billing_hold_by_id"], name: "index_voucher_transactions_on_billing_hold_by_id"
    t.index ["invoice_id"], name: "index_voucher_transactions_on_invoice_id"
    t.index ["processed_at"], name: "index_voucher_transactions_on_processed_at"
    t.index ["reference_number"], name: "index_voucher_transactions_on_reference_number"
    t.index ["status"], name: "index_voucher_transactions_on_status"
    t.index ["submission_id"], name: "index_voucher_transactions_on_submission_id", unique: true
    t.index ["transaction_type"], name: "index_voucher_transactions_on_transaction_type"
    t.index ["vendor_id", "status"], name: "index_voucher_transactions_on_vendor_id_and_status"
    t.index ["vendor_id"], name: "index_voucher_transactions_on_vendor_id"
    t.index ["voucher_id", "transaction_type"], name: "index_voucher_transactions_on_voucher_id_and_transaction_type"
    t.index ["voucher_id"], name: "index_voucher_transactions_on_voucher_id"
  end

  create_table "voucher_verification_throttles", force: :cascade do |t|
    t.bigint "voucher_id", null: false
    t.bigint "vendor_id", null: false
    t.integer "failed_attempts", default: 0, null: false
    t.datetime "window_started_at"
    t.datetime "locked_until"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["vendor_id"], name: "index_voucher_verification_throttles_on_vendor_id"
    t.index ["voucher_id", "vendor_id"], name: "index_voucher_verification_throttles_on_voucher_and_vendor", unique: true
  end

  create_table "vouchers", force: :cascade do |t|
    t.bigint "application_id", null: false
    t.string "code", null: false
    t.datetime "created_at", null: false
    t.decimal "initial_value", precision: 10, scale: 2, null: false
    t.datetime "issued_at"
    t.datetime "last_used_at"
    t.text "notes"
    t.datetime "redeemed_at"
    t.decimal "remaining_value", precision: 10, scale: 2, null: false
    t.integer "status", default: 0, null: false
    t.datetime "updated_at", null: false
    t.bigint "vendor_id"
    t.index ["application_id"], name: "index_vouchers_on_application_id"
    t.index ["code"], name: "index_vouchers_on_code", unique: true
    t.index ["issued_at"], name: "index_vouchers_on_issued_at"
    t.index ["status"], name: "index_vouchers_on_status"
    t.index ["vendor_id", "status"], name: "index_vouchers_on_vendor_id_and_status"
    t.index ["vendor_id"], name: "index_vouchers_on_vendor_id"
  end

  create_table "w9_reviews", force: :cascade do |t|
    t.bigint "admin_id", null: false
    t.datetime "created_at", null: false
    t.text "rejection_reason"
    t.integer "rejection_reason_code"
    t.datetime "reviewed_at", null: false
    t.integer "status", null: false
    t.datetime "updated_at", null: false
    t.bigint "vendor_id", null: false
    t.bigint "reviewed_blob_id"
    t.index ["admin_id"], name: "index_w9_reviews_on_admin_id"
    t.index ["reviewed_blob_id"], name: "index_w9_reviews_on_reviewed_blob_id"
    t.index ["vendor_id", "reviewed_blob_id"], name: "index_w9_reviews_on_vendor_id_and_reviewed_blob_id", unique: true
    t.index ["vendor_id"], name: "index_w9_reviews_on_vendor_id"
  end

  create_table "webauthn_credentials", force: :cascade do |t|
    t.string "authenticator_type"
    t.datetime "created_at", null: false
    t.string "external_id", null: false
    t.string "nickname", null: false
    t.text "public_key", null: false
    t.bigint "sign_count", default: 0, null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["external_id"], name: "index_webauthn_credentials_on_external_id", unique: true
    t.index ["user_id"], name: "index_webauthn_credentials_on_user_id"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "application_notes", "applications"
  add_foreign_key "application_notes", "users", column: "admin_id"
  add_foreign_key "application_notes", "users", column: "assigned_to_id"
  add_foreign_key "application_service_expenses", "applications"
  add_foreign_key "application_service_expenses", "equipment_items"
  add_foreign_key "application_service_expenses", "users", column: "icc_claimed_by_id"
  add_foreign_key "application_status_changes", "applications"
  add_foreign_key "application_status_changes", "users"
  add_foreign_key "applications", "evaluations", column: "equipment_source_evaluation_id"
  add_foreign_key "applications", "users"
  add_foreign_key "applications", "users", column: "assigned_trainer_id"
  add_foreign_key "applications", "users", column: "disability_certification_verified_by_id"
  add_foreign_key "applications", "users", column: "income_verified_by_id"
  add_foreign_key "applications", "users", column: "managing_guardian_id"
  add_foreign_key "bid_group_lines", "bid_groups"
  add_foreign_key "bid_group_lines", "equipment_items"
  add_foreign_key "bid_group_lines", "equipment_needs"
  add_foreign_key "bid_group_lines", "products"
  add_foreign_key "bid_groups", "purchase_orders"
  add_foreign_key "contact_change_requests", "sessions", on_delete: :nullify
  add_foreign_key "contact_change_requests", "users"
  add_foreign_key "document_scans", "active_storage_blobs", column: "blob_id", on_delete: :cascade
  add_foreign_key "document_scans", "users", on_delete: :nullify
  add_foreign_key "duplicate_review_case_candidates", "duplicate_review_cases"
  add_foreign_key "duplicate_review_case_candidates", "users", column: "candidate_user_id"
  add_foreign_key "duplicate_review_cases", "users", column: "resolved_by_id"
  add_foreign_key "duplicate_review_cases", "users", column: "subject_user_id"
  add_foreign_key "email_delivery_attempts", "applications", on_delete: :nullify
  add_foreign_key "email_delivery_attempts", "events", column: "bounce_event_id", on_delete: :nullify
  add_foreign_key "email_delivery_attempts", "notifications", on_delete: :nullify
  add_foreign_key "email_delivery_attempts", "users", column: "delivery_owner_id", on_delete: :nullify
  add_foreign_key "email_delivery_attempts", "users", column: "recipient_id", on_delete: :nullify
  add_foreign_key "email_delivery_receipts", "email_delivery_attempts", on_delete: :cascade
  add_foreign_key "email_templates", "users", column: "updated_by_id"
  add_foreign_key "equipment_items", "applications"
  add_foreign_key "equipment_items", "bid_group_lines", column: "acquisition_bid_group_line_id"
  add_foreign_key "equipment_items", "equipment_items", column: "replaced_by_equipment_item_id"
  add_foreign_key "equipment_items", "equipment_needs", column: "allocation_equipment_need_id"
  add_foreign_key "equipment_items", "evaluations", column: "source_evaluation_id"
  add_foreign_key "equipment_items", "products"
  add_foreign_key "equipment_items", "purchase_orders"
  add_foreign_key "equipment_items", "users", column: "handoff_trainer_id"
  add_foreign_key "equipment_items", "users", column: "icc_claimed_by_id"
  add_foreign_key "equipment_needs", "applications"
  add_foreign_key "equipment_needs", "evaluations", column: "source_evaluation_id"
  add_foreign_key "equipment_needs", "products"
  add_foreign_key "evaluations", "applications"
  add_foreign_key "evaluations", "users", column: "constituent_id"
  add_foreign_key "evaluations", "users", column: "evaluator_id"
  add_foreign_key "evaluations", "users", column: "icc_claimed_by_id"
  add_foreign_key "evaluations", "users", column: "provider_id"
  add_foreign_key "events", "users"
  add_foreign_key "guardian_relationships", "users", column: "dependent_id"
  add_foreign_key "guardian_relationships", "users", column: "guardian_id"
  add_foreign_key "invoice_generation_failures", "users", column: "vendor_id"
  add_foreign_key "invoices", "users", column: "paid_by_id"
  add_foreign_key "invoices", "users", column: "vendor_id"
  add_foreign_key "notifications", "users", column: "actor_id"
  add_foreign_key "notifications", "users", column: "recipient_id"
  add_foreign_key "policy_changes", "policies"
  add_foreign_key "policy_changes", "users"
  add_foreign_key "print_queue_items", "applications"
  add_foreign_key "print_queue_items", "secure_request_forms"
  add_foreign_key "print_queue_items", "users", column: "admin_id"
  add_foreign_key "print_queue_items", "users", column: "constituent_id"
  add_foreign_key "print_queue_items", "users", column: "mail_handoff_by_id"
  add_foreign_key "product_resources", "products"
  add_foreign_key "proof_reviews", "applications"
  add_foreign_key "proof_reviews", "users", column: "admin_id"
  add_foreign_key "purchase_order_shipping_requests", "purchase_orders"
  add_foreign_key "purchase_order_shipping_requests", "users", column: "requested_by_id"
  add_foreign_key "purchase_order_shipping_requests", "users", column: "vendor_id"
  add_foreign_key "purchase_orders", "users", column: "icc_claimed_by_id"
  add_foreign_key "recovery_requests", "users"
  add_foreign_key "registration_verifications", "users", column: "created_user_id"
  add_foreign_key "role_capabilities", "users"
  add_foreign_key "secure_request_forms", "applications"
  add_foreign_key "secure_request_forms", "users", column: "delivery_owner_id"
  add_foreign_key "secure_request_forms", "users", column: "recipient_id"
  add_foreign_key "secure_request_forms", "users", column: "requested_by_id"
  add_foreign_key "sessions", "users"
  add_foreign_key "sms_credentials", "users"
  add_foreign_key "totp_credentials", "users"
  add_foreign_key "trainer_billing_terms", "users", column: "trainer_id"
  add_foreign_key "training_session_equipment_items", "equipment_items"
  add_foreign_key "training_session_equipment_items", "training_sessions"
  add_foreign_key "training_sessions", "applications"
  add_foreign_key "training_sessions", "products", column: "product_trained_on_id"
  add_foreign_key "training_sessions", "training_trips"
  add_foreign_key "training_sessions", "users", column: "icc_claimed_by_id"
  add_foreign_key "training_sessions", "users", column: "provider_id"
  add_foreign_key "training_sessions", "users", column: "trainer_id"
  add_foreign_key "training_trips", "users", column: "icc_claimed_by_id"
  add_foreign_key "training_trips", "users", column: "trainer_id"
  add_foreign_key "user_email_search_tokens", "users", on_delete: :cascade
  add_foreign_key "users", "users", column: "certifying_professional_id"
  add_foreign_key "users", "users", column: "evaluator_id"
  add_foreign_key "users", "users", column: "income_verified_by_id"
  add_foreign_key "users", "users", column: "merged_by_id"
  add_foreign_key "users", "users", column: "merged_into_user_id"
  add_foreign_key "users", "users", column: "recipient_id"
  add_foreign_key "vendor_secure_request_forms", "users", column: "requested_by_id"
  add_foreign_key "vendor_secure_request_forms", "users", column: "vendor_id", on_delete: :restrict
  add_foreign_key "voucher_transaction_products", "products"
  add_foreign_key "voucher_transaction_products", "voucher_transactions"
  add_foreign_key "voucher_transaction_shipments", "users", column: "created_by_id"
  add_foreign_key "voucher_transaction_shipments", "users", column: "updated_by_id"
  add_foreign_key "voucher_transaction_shipments", "voucher_transactions"
  add_foreign_key "voucher_transactions", "invoices"
  add_foreign_key "voucher_transactions", "users", column: "billing_hold_by_id"
  add_foreign_key "voucher_transactions", "users", column: "vendor_id"
  add_foreign_key "voucher_transactions", "vouchers"
  add_foreign_key "voucher_verification_throttles", "users", column: "vendor_id", on_delete: :cascade
  add_foreign_key "voucher_verification_throttles", "vouchers", on_delete: :cascade
  add_foreign_key "vouchers", "applications"
  add_foreign_key "vouchers", "users", column: "vendor_id"
  add_foreign_key "w9_reviews", "active_storage_blobs", column: "reviewed_blob_id"
  add_foreign_key "w9_reviews", "users", column: "admin_id"
  add_foreign_key "w9_reviews", "users", column: "vendor_id"
  add_foreign_key "webauthn_credentials", "users"
end
