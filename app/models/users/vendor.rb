# frozen_string_literal: true

module Users
  class Vendor < User
    has_many :vouchers
    has_many :processed_vouchers, -> { where.not(status: :pending) }, class_name: 'Voucher', foreign_key: :vendor_id
    has_many :voucher_transactions
    has_many :invoices
    has_many :w9_reviews
    has_many :vendor_secure_request_forms, foreign_key: :vendor_id, dependent: :destroy

    has_one_attached :w9_form
    has_many_attached :w9_archive

    # Columns on users that only a vendor uses. Converting a vendor to another role resets each to
    # its column default (Admin::UsersController#update_role).
    VENDOR_ONLY_ATTRIBUTES = %w[business_name business_tax_id website_url terms_accepted_at vendor_authorization_status
                                w9_status w9_rejections_count last_w9_reminder_sent_at].freeze

    # A change to these certified fields leaves the W9 on file with old details.
    W9_CERTIFIED_FIELDS = %w[business_name business_tax_id physical_address_1 physical_address_2 city state zip_code].freeze

    before_update :invalidate_outdated_w9
    after_update :log_w9_details_changed, if: :w9_details_changed_on_file?

    validates :vendor_authorization_status, presence: true
    validates :business_name, presence: true
    validates :business_tax_id, presence: true
    validates :w9_form, presence: true, if: -> { vendor_approved? && !new_record? }
    validates :w9_form, document: { purpose: :w9 }
    validates :w9_archive, document: { purpose: :w9 }
    validates :terms_accepted_at, presence: true, if: :vendor_approved?
    validate :published_terms_before_acceptance
    validate :w9_approved_before_granting_approval, on: :update, if: :granting_approval?
    validates :website_url,
              format: { with: URI::DEFAULT_PARSER.make_regexp(%w[http https]),
                        message: 'must be a valid URL starting with http:// or https://' },
              allow_blank: true

    attribute :vendor_authorization_status, :integer, default: 0
    enum :vendor_authorization_status, { pending: 0, approved: 1, suspended: 2 }, prefix: :vendor

    attribute :w9_status, :integer, default: 0
    enum :w9_status, { not_submitted: 0, pending_review: 1, approved: 2, rejected: 3 }, prefix: :w9_status

    scope :active, -> { where(vendor_authorization_status: :approved) }
    scope :with_pending_invoices, lambda {
      joins(:voucher_transactions)
        .where(voucher_transactions: { invoice_id: nil, status: :completed })
        .distinct
    }
    scope :with_pending_w9_reviews, -> { where(w9_status: :pending_review) }

    # Profile forms submit a replacement only; blank input keeps the tax ID already on file.
    def business_tax_id=(value)
      return if persisted? && value.blank?

      super
    end

    def masked_business_tax_id
      return if business_tax_id.blank?

      digits = business_tax_id.to_s.gsub(/\D/, '')
      "•••••#{digits.last(4) if digits.length > 4}"
    end

    # Completed purchases that will go on the next invoice. Purchases staff are holding are left out.
    def pending_transaction_total
      voucher_transactions.billable.sum(:amount)
    end

    # On an invoice that is not yet paid (awaiting approval or approved).
    def awaiting_payment_total
      invoices.where(status: %i[invoice_pending invoice_approved]).sum(:total_amount)
    end

    def total_transactions_by_period(start_date, end_date)
      zone = Time.find_zone!(Rails.application.config.time_zone)
      month = Arel.sql("DATE_TRUNC('month', voucher_transactions.processed_at AT TIME ZONE 'UTC' " \
                       "AT TIME ZONE #{self.class.connection.quote(zone.tzinfo.name)})::date")
      voucher_transactions
        .completed
        .where(processed_at: start_date..end_date)
        .group(month)
        .order(month)
        .sum(:amount)
        .transform_keys(&:to_date)
    end

    def can_process_vouchers?
      vendor_approved? && w9_form.attached? && w9_status_approved?
    end

    def can_be_approved?
      business_name.present? &&
        business_tax_id.present? &&
        w9_form.attached? &&
        terms_accepted_at.present?
    end

    def latest_transactions(limit = 10)
      voucher_transactions
        .includes(:voucher)
        .order(processed_at: :desc)
        .limit(limit)
    end

    def uninvoiced_transactions
      voucher_transactions
        .includes(:voucher)
        .completed
        .where(invoice_id: nil)
        .order(processed_at: :desc)
    end

    # W9 link issuance and the admin send button use this rule.
    def w9_requestable_via_secure_form?
      w9_status_not_submitted? || w9_status_rejected?
    end

    def terms_accepted
      !!terms_accepted_at
    end

    # Profile submissions preserve prior acceptance, including an unchecked box.
    def terms_accepted=(value)
      @terms_acceptance_requested = ActiveModel::Type::Boolean.new.cast(value)
      self.terms_accepted_at ||= Time.current if @terms_acceptance_requested && VendorTerms.available?
    end

    private

    def published_terms_before_acceptance
      return unless @terms_acceptance_requested && terms_accepted_at_in_database.blank?
      return if VendorTerms.available?

      errors.add(:terms_accepted, I18n.t('vendor_onboarding.terms.unavailable', locale: I18n.locale))
    end

    def granting_approval?
      will_save_change_to_vendor_authorization_status? && vendor_approved?
    end

    # Checked only when approval is granted: a vendor already approved keeps it while a new W9 is reviewed.
    def w9_approved_before_granting_approval
      return if w9_form.attached? && w9_status_approved?

      errors.add(:vendor_authorization_status, 'cannot be set to Approved until the W9 is approved')
    end

    # A review is tied to one blob. A changed certification requires a new
    # document, even if the old one was still waiting for a decision.
    def invalidate_outdated_w9
      return unless w9_form.attached? && (w9_status_approved? || w9_status_pending_review?)
      return unless W9_CERTIFIED_FIELDS.any? { |field| will_save_change_to_attribute?(field) }
      return if w9_form.attachment.new_record?

      self.w9_status = :not_submitted
    end

    def w9_details_changed_on_file?
      w9_form.attached? && (w9_status_before_last_save.in?(%w[approved pending_review]) || w9_status_pending_review?) &&
        W9_CERTIFIED_FIELDS.any? { |field| saved_change_to_attribute?(field) }
    end

    def log_w9_details_changed
      AuditEventService.log(
        action: 'w9_details_changed',
        actor: Current.user || PublicAuditActor.system_audit_actor!,
        auditable: self,
        metadata: {
          changed_fields: W9_CERTIFIED_FIELDS.select { |field| saved_change_to_attribute?(field) },
          w9_status: w9_status
        }
      )
    end
  end
end
