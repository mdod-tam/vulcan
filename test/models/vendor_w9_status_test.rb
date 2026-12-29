# frozen_string_literal: true

require 'test_helper'

class VendorW9StatusTest < ActiveSupport::TestCase
  setup do
    ensure_system_audit_actor!
    @vendor = create(:vendor, :with_w9)
  end

  test 'a profile edit keeps an approved W9 approved and records nothing' do
    force_w9_status(:approved)

    assert_no_difference -> { Event.where(action: 'w9_details_changed').count } do
      @vendor.update!(phone: '410-555-0199', website_url: 'https://vendor.example.test')
    end
    assert_predicate @vendor.reload, :w9_status_approved?
  end

  test 'an account lockout keeps a rejected W9 rejected' do
    force_w9_status(:rejected)

    UserAuthentication::MAX_LOGIN_ATTEMPTS.times { @vendor.record_failed_login! }

    assert_predicate @vendor.reload, :account_locked?
    assert_predicate @vendor, :w9_status_rejected?
  end

  test 'a newly attached W9 moves an approved W9 to review' do
    force_w9_status(:approved)

    file = Rack::Test::UploadedFile.new(Rails.root.join('test/fixtures/files/sample_w9.pdf'), 'application/pdf')
    upload = scanned_upload(file, user: @vendor, purpose: :w9, slot: 'w9_form')
    Vendors::ReplaceW9.call(vendor: @vendor, file: upload, attributes: { business_name: 'New vendor name' })

    assert_predicate @vendor.reload, :w9_status_pending_review?
    assert_equal 'New vendor name', @vendor.business_name
  end

  test 'a changed tax ID suspends voucher use until a replacement W9 is approved' do
    force_w9_status(:approved)

    @vendor.update!(business_tax_id: '98-7654321', city: 'Annapolis')

    assert_predicate @vendor.reload, :w9_status_not_submitted?
    assert_not @vendor.can_process_vouchers?
    event = Event.find_by!(action: 'w9_details_changed', auditable: @vendor)
    assert_equal %w[business_tax_id city], event.metadata['changed_fields'].sort
    assert_not_includes event.metadata.to_json, '98-7654321'
  end

  test 'a W9 that already needs replacing is not flagged again' do
    force_w9_status(:rejected)

    assert_no_difference -> { Event.where(action: 'w9_details_changed').count } do
      @vendor.update!(business_tax_id: '98-7654321')
    end
  end

  test 'the retained W9 archive rejects a newly attached unsupported document' do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new('plain notes'), filename: 'notes.txt',
                                                  content_type: 'text/plain', identify: false)

    @vendor.w9_archive.attach(blob)

    assert_not @vendor.valid?
    assert_includes @vendor.errors[:w9_archive], "must be a PDF or an image file (#{ProofUploadFormats::HUMAN_LABEL})"
    assert_empty @vendor.reload.w9_archive.blobs
  end

  test 'the retained W9 archive uses the same strict size limit as the current W9' do
    pdf = file_fixture('sample_w9.pdf').binread.ljust(ProofUploadFormats.max_bytes(:w9), ' ')
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(pdf), filename: 'oversize-w9.pdf',
                                                  content_type: 'application/pdf', identify: false)
    assert_equal ProofUploadFormats.max_bytes(:w9), blob.byte_size

    @vendor.w9_archive.attach(blob)

    assert_not @vendor.valid?
    assert_includes @vendor.errors[:w9_archive], "must be smaller than #{ProofUploadFormats.max_megabytes(:w9)}MB."
    assert_empty @vendor.reload.w9_archive.blobs
  end

  private

  def force_w9_status(status)
    @vendor.update_column(:w9_status, Users::Vendor.w9_statuses[status])
    @vendor.reload
  end
end
