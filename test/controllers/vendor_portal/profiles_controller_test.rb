# frozen_string_literal: true

require 'test_helper'

module VendorPortal
  class ProfilesControllerTest < ActionDispatch::IntegrationTest
    include AuthenticationTestHelper

    setup do
      VendorTerms.stubs(:published?).returns(true)
      VendorTerms.stubs(:agreement).returns('Test-only vendor agreement for profile acceptance.')
      @vendor_user = create(:vendor, vendor_authorization_status: :pending)
      sign_in_for_integration_test(@vendor_user, bypass_mfa_enrollment: true)
    end

    test 'should get edit' do
      get edit_vendor_portal_profile_url
      assert_response :success
      assert_select 'h1', 'Vendor Profile'
      assert_select 'input[name="users_vendor[business_name]"][value=?]', @vendor_user.business_name
      assert_select 'input[name="users_vendor[business_tax_id]"][value=""]'
      assert_not_includes response.body, @vendor_user.business_tax_id
    end

    test 'a Spanish vendor receives English profile guidance terms and validation errors' do
      @vendor_user.update!(locale: 'es')

      I18n.with_locale(:es) do
        get edit_vendor_portal_profile_url(locale: :es)
        assert_equal :es, I18n.locale
      end

      assert_response :success
      assert_select 'html[lang="en"]'
      assert_select 'h1', 'Vendor Profile'
      assert_select 'section[lang="en"] h2', I18n.t('vendor_onboarding.states.missing_w9.title', locale: :en)
      assert_select 'label[for="users_vendor_terms_accepted"]', I18n.t('vendor_onboarding.terms.acceptance_label', locale: :en)
      assert_select 'a[href=?]', terms_path(locale: :en), text: I18n.t('vendor_onboarding.terms.review', locale: :en)
      assert_not_includes response.body, I18n.t('vendor_onboarding.terms.acceptance_label', locale: :es)

      VendorTerms.stubs(:published?).returns(false)
      I18n.with_locale(:es) do
        patch vendor_portal_profile_url, params: { users_vendor: { terms_accepted: '1' } }
        assert_equal :es, I18n.locale
      end

      assert_response :unprocessable_content
      assert_select 'html[lang="en"]'
      assert_select 'li', text: /#{Regexp.escape(I18n.t('vendor_onboarding.terms.unavailable', locale: :en))}/
      assert_not_includes response.body, I18n.t('vendor_onboarding.terms.unavailable', locale: :es)
      assert_nil @vendor_user.reload.terms_accepted_at
    end

    test 'unpublished terms show the blocker and reject forged acceptance' do
      VendorTerms.stubs(:published?).returns(false)
      original_name = @vendor_user.business_name

      get edit_vendor_portal_profile_url

      assert_select 'p', text: I18n.t('vendor_onboarding.terms.unavailable')
      assert_select 'input[name="users_vendor[terms_accepted]"]', count: 0

      patch vendor_portal_profile_url, params: { users_vendor: { business_name: 'Forged acceptance', terms_accepted: '1' } }

      assert_response :unprocessable_content
      assert_includes response.body, I18n.t('vendor_onboarding.terms.unavailable')
      assert_nil @vendor_user.reload.terms_accepted_at
      assert_equal original_name, @vendor_user.business_name
    end

    test 'published empty terms also reject forged acceptance' do
      VendorTerms.stubs(:agreement).returns(" \n ")

      patch vendor_portal_profile_url, params: { users_vendor: { terms_accepted: '1' } }

      assert_response :unprocessable_content
      assert_nil @vendor_user.reload.terms_accepted_at
    end

    test 'an unpublished agreement permits profile edits and keeps prior acceptance' do
      accepted_at = 3.days.ago.change(usec: 0)
      @vendor_user.update!(terms_accepted_at: accepted_at)
      VendorTerms.stubs(:published?).returns(false)

      patch vendor_portal_profile_url, params: { users_vendor: { business_name: 'Updated Business', terms_accepted: '0' } }

      assert_redirected_to vendor_portal_dashboard_url
      assert_equal accepted_at, @vendor_user.reload.terms_accepted_at
      assert_equal 'Updated Business', @vendor_user.business_name
    end

    test 'should update profile with terms accepted' do
      patch vendor_portal_profile_url, params: {
        users_vendor: {
          business_name: 'New Name',
          business_tax_id: @vendor_user.business_tax_id,
          terms_accepted: '1'
        }
      }
      assert_redirected_to vendor_portal_dashboard_url
      # follow_redirect! does not inherit default_headers, so pass them explicitly.
      follow_redirect!
      assert_equal 'Profile updated successfully', flash[:notice]
      @vendor_user.reload
      assert_equal 'New Name', @vendor_user.business_name
      assert_not_nil @vendor_user.terms_accepted_at
    end

    test 'should not update profile without terms accepted' do
      @vendor_user.business_name
      patch vendor_portal_profile_url, params: {
        users_vendor: {
          business_name: 'Attempted New Name',
          terms_accepted: '0'
        }
      }
      # The terms_accepted_at validation applies only when vendor_approved?; this vendor is pending.
      assert_redirected_to vendor_portal_dashboard_url
      @vendor_user.reload
      assert_equal 'Attempted New Name', @vendor_user.business_name
      assert_nil @vendor_user.terms_accepted_at
    end

    test 'invalid Turbo submission renders errors and preserves changes for retry' do
      attributes = {
        business_name: 'Updated vendor', business_tax_id: '123456789',
        website_url: 'ftp://example.com', physical_address_1: '42 New Street',
        physical_address_2: 'Suite 3', city: 'Baltimore', state: 'MD', zip_code: '21201',
        terms_accepted: '1'
      }
      original_name = @vendor_user.business_name
      headers = { 'Accept' => 'text/vnd.turbo-stream.html, text/html' }

      patch vendor_portal_profile_url, params: { users_vendor: attributes }, headers: headers

      assert_response :unprocessable_content
      assert_equal 'text/html', response.media_type
      assert_select 'li', text: /Website url must be a valid URL/
      assert_select 'input[type="checkbox"][name="users_vendor[terms_accepted]"][checked]'
      attributes.except(:terms_accepted, :business_tax_id).each do |field, value|
        assert_select "input[name='users_vendor[#{field}]'][value=?]", value
      end
      assert_select 'input[name="users_vendor[business_tax_id]"][value=""]'
      assert_not_includes response.body, '123456789'
      assert_equal original_name, @vendor_user.reload.business_name

      patch vendor_portal_profile_url, params: { users_vendor: attributes.merge(website_url: 'https://example.com') }, headers: headers

      assert_redirected_to vendor_portal_dashboard_url
      assert_equal 'Updated vendor', @vendor_user.reload.business_name
      assert_equal 'https://example.com', @vendor_user.website_url
    end

    test 'a blank profile tax ID keeps the stored value and an explicit replacement changes it' do
      original_tax_id = @vendor_user.business_tax_id

      patch vendor_portal_profile_url, params: { users_vendor: { business_tax_id: '', business_name: 'Blank Tax Edit' } }

      assert_redirected_to vendor_portal_dashboard_url
      assert_equal original_tax_id, @vendor_user.reload.business_tax_id
      assert_equal 'Blank Tax Edit', @vendor_user.business_name

      patch vendor_portal_profile_url, params: { users_vendor: { business_tax_id: '987654321' } }

      assert_redirected_to vendor_portal_dashboard_url
      assert_equal '987654321', @vendor_user.reload.business_tax_id
    end

    test 'refuses a W-9 that is not under the size limit and keeps the profile and W-9 unchanged' do
      @vendor_user.w9_form.attach(io: file_fixture('sample_w9.pdf').open, filename: 'w9.pdf', content_type: 'application/pdf')
      previous_w9 = @vendor_user.w9_form.blob
      mark_document_clean!(previous_w9, user: @vendor_user, purpose: :w9, slot: 'w9_form')
      previous_name = @vendor_user.business_name
      oversized = Tempfile.new(['w9', '.pdf'])
      oversized.binmode
      oversized.write("%PDF-1.4\n#{'x' * (ProofUploadFormats.max_bytes(:w9) - 9)}")
      oversized.close

      patch vendor_portal_profile_url, params: {
        users_vendor: { business_name: 'Unsaved Name', w9_form: fixture_file_upload(oversized.path, 'application/pdf') }
      }

      assert_response :unprocessable_content
      assert_includes response.body, I18n.t('documents.refused.too_large_strict', max_size: ProofUploadFormats.max_megabytes(:w9))
      @vendor_user.reload
      assert_equal previous_w9, @vendor_user.w9_form.blob
      assert_equal previous_name, @vendor_user.business_name
    ensure
      oversized&.unlink
    end

    test 'a rolled-back profile update leaves only the tracked retained W-9 in storage' do
      stored_keys = []
      record_upload = ->(*, payload) { stored_keys << payload[:key] }
      staged = scanned_w9

      ActiveSupport::Notifications.subscribed(record_upload, 'service_upload.active_storage') do
        patch vendor_portal_profile_url, params: {
          users_vendor: { website_url: 'not a url', w9_form: staged.signed_id }
        }
      end

      assert_response :unprocessable_content
      assert_empty stored_keys, 'a profile retry reuses the cleared snapshot without storing another copy'
      assert ActiveStorage::Blob.exists?(staged.id), 'the retained upload stays visible to cleanup'
      assert staged.service.exist?(staged.key)
      retained = css_select("input[name='users_vendor[w9_form_signed_id]']").first
      assert retained, 'the cleared snapshot remains available for a corrected submission'
      assert_equal staged.id, Vendors::W9Document.restorable(retained['value'], vendor: @vendor_user).id
      assert_equal document_scan_path(DocumentScan.find_by!(blob: staged)), retained['data-scan-url']
    end

    test 'invalid profile replacement keeps the accepted current W9 archive and status unchanged' do
      @vendor_user.w9_form.attach(io: file_fixture('sample_w9.pdf').open, filename: 'accepted.pdf', content_type: 'application/pdf')
      @vendor_user.update!(w9_status: :approved)
      previous_w9 = @vendor_user.w9_form.blob
      mark_document_clean!(previous_w9, user: @vendor_user, purpose: :w9, slot: 'w9_form')
      replacement = scanned_w9
      snapshot = lambda do
        @vendor_user.reload
        [@vendor_user.business_name, @vendor_user.website_url, @vendor_user.w9_form.blob.id,
         @vendor_user.w9_archive.blobs.ids.sort, @vendor_user.w9_status, Event.count]
      end

      assert_no_changes snapshot do
        patch vendor_portal_profile_url, params: {
          users_vendor: { business_name: 'Unsaved replacement', website_url: 'not a url',
                          w9_form: replacement.signed_id }
        }
        assert_response :unprocessable_content
      end
      assert_predicate @vendor_user, :w9_status_approved?
      assert_equal previous_w9.id, @vendor_user.w9_form.blob.id
      assert_select "input[name='users_vendor[w9_form_signed_id]']"
    end

    test 'retrying the approved current W9 reference updates the profile without reopening its review' do
      @vendor_user.w9_form.attach(io: file_fixture('sample_w9.pdf').open, filename: 'approved.pdf', content_type: 'application/pdf')
      @vendor_user.update!(w9_status: :approved)
      current = @vendor_user.w9_form.blob
      mark_document_clean!(current, user: @vendor_user, purpose: :w9, slot: 'w9_form')
      current.with_lock { Vendors::W9Document.protect!(current, vendor: @vendor_user) }
      reference = Vendors::W9Document.reference(current, vendor: @vendor_user)
      snapshot = lambda do
        @vendor_user.reload
        [@vendor_user.w9_form.blob.id, @vendor_user.w9_archive.blobs.ids.sort,
         @vendor_user.w9_status, @vendor_user.w9_rejections_count,
         @vendor_user.w9_reviews.count, Event.where(auditable: @vendor_user).count]
      end

      assert_no_changes snapshot do
        patch vendor_portal_profile_url, params: {
          users_vendor: { website_url: 'https://corrected.example.test', w9_form_signed_id: reference }
        }
      end

      assert_redirected_to vendor_portal_dashboard_url
      assert_equal 'https://corrected.example.test', @vendor_user.reload.website_url
      assert_predicate @vendor_user, :w9_status_approved?
      assert_equal current.id, Vendors::W9Document.restorable(reference, vendor: @vendor_user).id
    end

    test 'the original reference still permits a profile retry after its current W9 is reviewed and archived' do
      current = Vendors::ReplaceW9.call(vendor: @vendor_user, file: scanned_w9)
      reference = Vendors::W9Document.reference(current, vendor: @vendor_user)
      review = Vendors::ReviewW9.new(
        vendor: @vendor_user, admin: create(:admin), attributes: { status: 'approved', reviewed_blob_id: current.id }
      ).call
      assert_predicate review, :success?
      assert @vendor_user.reload.w9_archive.blobs.exists?(current.id)
      snapshot = lambda do
        @vendor_user.reload
        [@vendor_user.w9_form.blob.id, @vendor_user.w9_archive.blobs.ids.sort,
         @vendor_user.w9_status, @vendor_user.w9_rejections_count,
         @vendor_user.w9_reviews.count, Event.where(auditable: @vendor_user).count]
      end

      assert_no_changes snapshot do
        patch vendor_portal_profile_url, params: {
          users_vendor: { website_url: 'https://reviewed.example.test', w9_form_signed_id: reference }
        }
      end

      assert_redirected_to vendor_portal_dashboard_url
      assert_equal 'https://reviewed.example.test', @vendor_user.reload.website_url
      assert_predicate @vendor_user, :w9_status_approved?
      assert_equal current.id, review.data[:review].reload.reviewed_blob_id
    end

    test 'a usable new W-9 is kept for the next attempt when another field fails' do
      @vendor_user.w9_form.attach(io: file_fixture('sample_w9.pdf').open, filename: 'w9.pdf', content_type: 'application/pdf')
      previous_w9 = @vendor_user.w9_form.blob
      mark_document_clean!(previous_w9, user: @vendor_user, purpose: :w9, slot: 'w9_form')
      replacement = scanned_w9

      patch vendor_portal_profile_url, params: {
        users_vendor: { website_url: 'not a url', w9_form: replacement.signed_id }
      }

      assert_response :unprocessable_content
      assert_select 'p', text: 'Current W9 form: w9.pdf'
      assert_select "[data-document-upload-retained-name-value='users_vendor[w9_form_signed_id]']" do
        assert_select 'fieldset[hidden][disabled] input[type=file]'
        assert_select 'button[data-document-upload-target="remove"]:not([hidden])'
      end
      retained = css_select("input[name='users_vendor[w9_form_signed_id]']").first
      assert retained, 'the new W-9 should be kept for the next attempt'
      assert_equal previous_w9, @vendor_user.reload.w9_form.blob

      patch vendor_portal_profile_url, params: {
        users_vendor: { website_url: 'https://example.com', w9_form_signed_id: retained['value'] }
      }

      assert_redirected_to vendor_portal_dashboard_url
      assert_equal 'sample_w9.pdf', @vendor_user.reload.w9_form.filename.to_s
    end

    private

    def scanned_w9
      file = fixture_file_upload('sample_w9.pdf', 'application/pdf')
      scanned_upload(file, user: @vendor_user, purpose: :w9, slot: 'w9_form')
    ensure
      file&.tempfile&.close
    end
  end
end
