# frozen_string_literal: true

require 'test_helper'

class ProofAttachmentConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false
  include ConcurrencyTestHelper
  include ActionDispatch::TestProcess::FixtureFile

  setup do
    ensure_system_audit_actor!
    @admin = create(:admin)
    @user = create(:constituent)
    @application = create(:application, :paper_rejected_proofs, user: @user)
    @first = upload
    @second = upload
  end

  teardown do
    cleanup_duplicate_review_test_data!(@user, @admin)
  end

  test 'a waiting resubmission cannot replace the first accepted upload' do
    race_upload do |application|
      winner = submit(application, @first)
      assert winner[:success], winner[:error]&.message
    end

    assert_equal @first.id, @application.reload.income_proof.blob.id
    assert_equal 'not_reviewed', @application.income_proof_status
    assert_equal 1, Event.where(auditable: @application, action: 'income_proof_attached').count
  end

  test 'a waiting resubmission cannot undo an administrator approval' do
    @application.income_proof.attach(@first)
    race_upload do |application|
      Applications::ProofReviewer.new(application, @admin).review(
        proof_type: :income, status: :approved, decision_key: SecureRandom.uuid, reviewed_blob_id: @first.id
      )
    end

    assert_equal @first.id, @application.reload.income_proof.blob.id
    assert_equal 'approved', @application.income_proof_status
    assert_empty Event.where(auditable: @application, action: 'income_proof_attached')
  end

  private

  def upload
    scanned_upload(fixture_file_upload('income_proof.pdf', 'application/pdf'), user: @user)
  end

  def submit(application, blob)
    ProofAttachmentService.attach_proof(application: application, admin: @user, proof_type: 'income',
                                        submission_method: :web, portal_resubmission: true, blob_or_file: blob.signed_id)
  end

  def race_upload
    queue = Queue.new
    contender = nil
    ApplicationRecord.transaction do
      yield Application.find(@application.id)
      contender = on_own_connection do
        queue << backend_pid
        @result = submit(@application, @second)
      end
      wait_until_blocked_on_lock(wait_for_signal(queue, thread: contender), blocked_by: backend_pid, thread: contender)
    end
    reap_thread(contender, timeout: 10, suppress_errors: false)
    assert_not @result[:success]
    assert_instance_of ProofAttachmentService::ProofNoLongerNeeded, @result[:error]
  ensure
    reap_thread(contender, timeout: 10, suppress_errors: true) if contender&.alive?
  end
end
