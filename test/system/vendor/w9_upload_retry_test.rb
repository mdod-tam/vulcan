# frozen_string_literal: true

require 'application_system_test_case'

class W9UploadRetryTest < ApplicationSystemTestCase
  setup do
    @vendor = create(:vendor, :with_w9, terms_accepted_at: 1.day.ago)
    system_test_sign_in(@vendor, bypass_mfa_enrollment: true)
  end

  test 'fixing the profile saves the retained W-9 without another upload' do
    retained = restore_w9_after_profile_error
    assert_no_difference 'DocumentScan.count' do
      fill_in 'users_vendor_website_url', with: ''
      click_button 'Save Changes'
      assert_current_path vendor_portal_dashboard_path
    end

    assert_equal retained.blob, @vendor.reload.w9_form.blob
  end

  test 'removing a retained W-9 reveals the picker and a refused upload leaves the saved W-9 alone' do
    current = @vendor.w9_form.blob
    retained = restore_w9_after_profile_error
    click_button I18n.t('documents.upload.remove')
    assert_selector '#users_vendor_w9_form:focus'
    assert_no_selector '[data-document-upload-target="retained"]', visible: :all
    wait_until { retained.reload.dismissed_at.present? }
    take_screenshot('vendor-w9-removed', html: true, full: true)

    attach_refused_document 'Upload New W9'
    assert_no_selector '[data-document-upload-target="retained"]', visible: :all
    assert_equal '', find_field('Upload New W9').value
    assert_equal current, @vendor.reload.w9_form.blob
  end

  private

  def restore_w9_after_profile_error
    visit edit_vendor_portal_profile_path
    {
      business_name: 'Retry Business', business_tax_id: '123456789', website_url: 'ftp://example.com',
      physical_address_1: '42 New Street', city: 'Baltimore', state: 'MD', zip_code: '21201'
    }.each { |field, value| fill_in "users_vendor_#{field}", with: value }
    scan = attach_cleared_document 'Upload New W9', file_fixture('sample_w9.pdf')
    assert_no_selector '#users_vendor_w9_form'
    click_button 'Save Changes'

    assert_text 'Website url must be a valid URL'
    assert_text I18n.t('documents.upload.uploaded', filename: 'sample_w9.pdf')
    assert_selector '[data-document-upload-slot-value="w9_form"][data-scan-state="clean"]'
    assert_no_selector '#users_vendor_w9_form'
    assert_no_text 'Upload New W9'
    assert_button I18n.t('documents.upload.remove')
    assert_equal 'w9.pdf', @vendor.reload.w9_form.filename.to_s
    take_screenshot('vendor-w9-retained', html: true, full: true)
    scan
  end
end
