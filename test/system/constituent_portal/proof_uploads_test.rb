# frozen_string_literal: true

require 'application_system_test_case'

class ProofUploadsTest < ApplicationSystemTestCase
  include ActiveJob::TestHelper

  setup do
    @user = create(:constituent, email_verified: true, verified: true)
    @valid_pdf = file_fixture('income_proof.pdf')

    @application = create(
      :application,
      :in_progress_with_rejected_proofs,
      user: @user,
      status: :awaiting_proof
    )

    assert @application.income_proof.attached?, 'Income proof must be attached'
    assert @application.income_proof_status_rejected?, 'Income proof status must be rejected'
    assert_equal @application.user_id, @user.id, 'Application should belong to test user'

    # Set up rate limit policies required by proof submission
    Policy.find_or_create_by!(key: 'proof_submission_rate_limit_web') { |p| p.value = 10 }
    Policy.find_or_create_by!(key: 'proof_submission_rate_period') { |p| p.value = 24 }

    system_test_sign_in(@user)
    assert_authenticated_as(@user)
  end

  test 'prevents resubmitting when proof is not rejected' do
    @application.update!(income_proof_status: :not_reviewed)
    visit "/constituent_portal/applications/#{@application.id}"
    assert_text 'Application Details'
    assert_no_link href: constituent_portal_application_new_proof_path(@application, proof_type: 'income')
  end

  test 'requires authentication for proof submission' do
    click_on 'Sign Out', match: :first
    visit "/constituent_portal/applications/#{@application.id}"
    assert_current_path '/sign_in'
  end

  test 'cancelling an upload before the file is stored keeps the form usable and a new submit succeeds' do
    visit constituent_portal_application_new_proof_path(@application, proof_type: 'income')
    wait_for_turbo
    previous_blob = @application.income_proof.blob
    assert_field 'income_proof', type: 'file'
    assert_button 'Submit Document', disabled: true
    assert_no_button I18n.t('documents.upload.remove')
    take_screenshot('rejected-income-proof-ready-for-resubmission', html: true, full: true)

    cancel_document_upload 'income_proof', @valid_pdf, user: @user
    assert_current_path constituent_portal_application_new_proof_path(@application, proof_type: 'income')
    assert_predicate @application.reload, :income_proof_status_rejected?
    assert_equal previous_blob, @application.income_proof.blob

    removed = attach_cleared_document 'income_proof', @valid_pdf
    assert_button 'Submit Document', disabled: false
    click_button I18n.t('documents.upload.remove')
    assert_selector '#income_proof:focus:required:invalid'
    assert_button 'Submit Document', disabled: true
    wait_until { removed.reload.dismissed_at.present? }

    replacement = attach_cleared_document 'income_proof', @valid_pdf
    assert_no_selector '#income_proof'
    assert_button I18n.t('documents.upload.remove')
    take_screenshot('replacement-income-proof-ready', html: true, full: true)
    click_button 'Submit Document'
    wait_for_turbo

    assert_success_message('Proof submitted successfully')
    assert_equal replacement.blob, @application.reload.income_proof.blob
    assert_predicate @application, :income_proof_status_not_reviewed?
  end

  test 'shows error for invalid file type' do
    visit constituent_portal_application_new_proof_path(@application, proof_type: 'income')
    wait_for_turbo

    attach_file 'income_proof', file_fixture('invalid.exe')

    assert_text I18n.t('documents.refused.invalid_type')
  end

  test 'shows error for oversized file' do
    large_file = Tempfile.new(['large_proof', '.pdf'])
    large_file.write('x' * 6.megabytes) # Over the 5MB limit
    large_file.close

    visit constituent_portal_application_new_proof_path(@application, proof_type: 'income')
    wait_for_turbo

    attach_file 'income_proof', large_file.path

    assert_text I18n.t('documents.refused.too_large', max_size: 5)

    large_file.unlink
  end
end
