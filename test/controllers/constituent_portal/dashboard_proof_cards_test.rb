# frozen_string_literal: true

require 'test_helper'

module ConstituentPortal
  class DashboardProofCardsTest < ActionDispatch::IntegrationTest
    include AuthenticationTestHelper

    setup do
      @user = create(:constituent, :with_disabilities)
      sign_in_for_integration_test(@user)
    end

    test 'a rejected proof shows its reason, date and replacement link; other proofs show their own state' do
      application = create(:application, :in_progress, :with_id_proof, user: @user)
      application.update_columns(income_proof_required: true, income_proof_status: Application.income_proof_statuses[:rejected],
                                 residency_proof_status: Application.residency_proof_statuses[:approved],
                                 id_proof_status: Application.id_proof_statuses[:not_reviewed])
      review = create(:proof_review, :rejected, application: application, proof_type: 'income', notes: 'Scan was blurry',
                                                created_at: 5.days.ago, reviewed_at: 1.day.ago)
      create(:proof_review, :rejected, application: application, proof_type: 'income', notes: 'Earlier decision',
                                       created_at: 2.days.ago, reviewed_at: 3.days.ago)

      application.income_proof.detach
      each_proof_page(application) do |heading|
        assert_select heading, text: 'Income Proof'
        assert_select '.badge-danger', text: 'Rejected'
        assert_select 'span', text: 'Reason: Scan was blurry'
        assert_select 'time', text: "Rejected on: #{I18n.l(review.reviewed_at.to_date, format: :long)}"
        assert_select 'span', text: /Earlier decision/, count: 0
        assert_no_match(/No income proof document uploaded/, response.body)
        assert_upload_action application, 'income', 'Upload New Income Proof'
        assert_select heading, text: 'Residency Proof'
        assert_select '.badge-success', text: 'Approved'
        assert_select heading, text: 'ID Proof'
        assert_select '.badge-info', text: 'Pending Review'
      end
    end

    test 'missing uploads are distinct from both declined and pending proofs' do
      application = create(:application, :in_progress, user: @user, skip_proofs: true)
      each_proof_page(application) do
        assert_select 'p', text: 'No document provided', count: 3
        assert_select '.badge-info', text: 'Pending Review', count: 0
        assert_select 'a[href*="/proofs/new/"]', count: 0
      end
    end

    test 'income proof is omitted when the application does not require it' do
      application = create(:application, :in_progress, user: @user)
      application.update_columns(income_proof_required: false)

      each_proof_page(application) do |heading|
        assert_select heading, text: 'Income Proof', count: 0
        assert_select heading, text: 'Residency Proof'
        assert_select heading, text: 'ID Proof'
      end
    end

    test 'dashboard and direct upload allow the final correction regardless of submission event metadata' do
      application = create(:application, :in_progress, user: @user, total_rejections: ProofReview::MAX_REJECTIONS,
                                                       residency_proof_status: :rejected)
      3.times do |attempt|
        Event.create!(action: 'proof_submitted', user: @user, auditable: application,
                      metadata: { proof_type: 'residency', submission_method: 'web', attempt: attempt })
      end

      get constituent_portal_dashboard_path

      assert_response :success
      assert_select 'a[href=?]', constituent_portal_application_new_proof_path(application, proof_type: 'residency')

      get constituent_portal_application_new_proof_path(application, proof_type: 'residency')

      assert_response :success
      assert_select 'form[action=?]', constituent_portal_application_proofs_resubmit_path(application)
    end

    test 'closed applications offer no replacement link and direct uploads are refused' do
      archived = create(:application, :in_progress, user: @user, residency_proof_status: :rejected)
      archived.transition_status!(:archived, actor: create(:admin))
      approved = create(:application, :completed, :with_all_proofs, user: @user)

      [archived, approved].each do |application|
        each_proof_page(application) do
          assert_select 'a[href=?]', constituent_portal_application_new_proof_path(application, proof_type: 'residency'), count: 0
        end

        get constituent_portal_application_new_proof_path(application, proof_type: 'residency')

        assert_redirected_to constituent_portal_application_path(application)
      end
    end

    test 'a managed application gets the same cards' do
      dependent = create(:constituent, :with_disabilities)
      create(:guardian_relationship, guardian_user: @user, dependent_user: dependent)
      managed = create(:application, :in_progress, user: dependent, managing_guardian: @user)
      managed.update_columns(income_proof_required: false, residency_proof_status: Application.residency_proof_statuses[:rejected])
      create(:proof_review, :rejected, application: managed, proof_type: 'residency', notes: 'Wrong state')

      each_proof_page(managed) do |heading|
        assert_select 'h3', text: /Document Status - #{Regexp.escape(dependent.full_name)}/ if heading == 'h4'
        assert_select 'span', text: 'Reason: Wrong state'
        assert_upload_action managed, 'residency', 'Upload New Residency Proof'
      end
    end

    test 'a missing ID reason and replacement action use the viewer language on both pages' do
      @user.update!(locale: :es)
      application = create(:application, :in_progress, user: @user, id_proof_status: :rejected)
      create(:proof_review, :rejected, application: application, proof_type: 'id', rejection_reason: 'none_provided')
      application.id_proof.detach

      each_proof_page(application) do |heading|
        assert_select 'h3', text: 'Estado de los documentos - Mi solicitud' if heading == 'h4'
        assert_select 'span', text: 'Motivo: No se presentó ningún documento'
        assert_no_match(/none_provided/, response.body)
        assert_upload_action application, 'id', 'Subir nuevo comprobante de identidad'
      end
    end

    private

    def each_proof_page(application)
      { constituent_portal_dashboard_path => 'h4', constituent_portal_application_path(application) => 'h3' }.each do |path, heading|
        get path
        assert_response :success
        yield heading
      end
    end

    def assert_upload_action(application, type, label)
      path = constituent_portal_application_new_proof_path(application, proof_type: type)
      assert_select 'a.btn.btn-primary[href=?]', path, text: label, count: 1 do
        assert_select 'svg[aria-hidden=true]'
      end
    end
  end
end
