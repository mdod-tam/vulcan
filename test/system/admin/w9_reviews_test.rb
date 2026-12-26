# frozen_string_literal: true

require 'application_system_test_case'

module Admin
  class W9ReviewsTest < ApplicationSystemTestCase
    setup do
      @admin = create(:admin)
      @vendor = create(:vendor, :with_w9)
      system_test_sign_in(@admin, bypass_mfa_enrollment: true)
    end

    test 'staff preview and approve the submitted document without authorizing the vendor' do
      visit admin_vendor_path(@vendor)
      assert_text 'Pending Review'
      click_link 'Review W9'
      reviewed_blob = @vendor.w9_form.blob
      assert_pdf_preview('submitted', reviewed_blob)
      assert_no_button 'Preview W9'
      click_button 'Approve'
      assert_text 'W9 review completed successfully'
      assert @vendor.reload.w9_status_approved?
      assert @vendor.vendor_pending?
      review = @vendor.w9_reviews.sole
      assert_equal reviewed_blob.id, review.reviewed_blob_id
      visit admin_vendor_w9_review_path(@vendor, review)
      assert_text 'Review Details'
      assert_pdf_preview('reviewed', reviewed_blob)
      assert_no_text 'Reviewed document unknown.'
      take_screenshot('admin-w9-approved-document-history', html: true, full: true)
    end

    test 'staff provide a reason and confirm rejection at phone width' do
      visit admin_vendor_path(@vendor)
      page.current_window.resize_to(390, 844)
      click_link 'Review W9'
      assert_pdf_preview('submitted', @vendor.w9_form.blob)
      click_button 'Reject'
      assert_selector '.rejection-reason', visible: true
      assert_selector '#w9_review_rejection_reason_code_address_mismatch:focus'
      find_field('Address Mismatch').send_keys(:space)
      fill_in 'Reason for rejection', with: 'The address on the W9 does not match our records.'
      take_screenshot('admin-w9-rejection-reason-narrow', html: true, full: true)
      click_button 'Confirm Reject'
      assert_text 'W9 review completed successfully'
      assert @vendor.reload.w9_status_rejected?
      assert_equal 1, @vendor.w9_rejections_count
      review = @vendor.w9_reviews.sole
      visit admin_vendor_w9_review_path(@vendor, review)
      assert_text 'Rejected'
      assert_text review.rejection_reason
      assert_pdf_preview('reviewed', review.reviewed_blob)
      take_screenshot('admin-w9-rejected-history-narrow', html: true, full: true)
      page.current_window.resize_to(1200, 800)
    end

    test 'a historical review without a document remains explicitly unknown' do
      W9Review.insert_all!([{ vendor_id: @vendor.id, admin_id: @admin.id, status: W9Review.statuses[:approved],
                              reviewed_at: 1.year.ago, created_at: 1.year.ago, updated_at: 1.year.ago }])
      review = @vendor.w9_reviews.sole
      visit admin_vendor_path(@vendor)
      assert_text 'Reviewed document unknown.'
      visit admin_vendor_w9_review_path(@vendor, review)
      assert_text 'Reviewed document unknown.'
      assert_no_selector 'iframe'
      assert_no_link 'Open the reviewed W-9 in a new tab'
      assert_no_link 'Download the reviewed W-9 (PDF)'
      take_screenshot('admin-w9-historical-document-unknown', html: true, full: true)
    end

    private

    def assert_pdf_preview(stage, blob)
      path = vendor_w9_document_path(@vendor, blob)
      assert_selector "iframe[title='#{stage.capitalize} W-9 document'][src='#{path}'][data-turbo='false']", count: 1
      assert_link "Open the #{stage} W-9 in a new tab", href: vendor_w9_document_path(@vendor, blob, disposition: :inline), target: '_blank'
      assert_link "Download the #{stage} W-9 (PDF)", href: vendor_w9_document_path(@vendor, blob, disposition: :attachment)
    end
  end
end
