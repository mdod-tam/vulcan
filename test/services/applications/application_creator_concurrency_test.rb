# frozen_string_literal: true

require 'test_helper'

module Applications
  # ApplicationCreator and DuplicateMergeService share applicant locks for portal submission and merges.
  # Portal create and draft update both call ApplicationCreator.
  class ApplicationCreatorConcurrencyTest < ActiveSupport::TestCase
    self.use_transactional_tests = false

    include ConcurrencyTestHelper

    setup { @conversion_admin = create(:admin) }
    teardown { cleanup_duplicate_review_test_data!(@conversion_admin) }

    test 'merge commits first: submission for the newly-merged duplicate fails closed with zero lifecycle side effects' do
      admin, canonical, duplicate, review_case = build_fixtures
      draft = create(:application, :draft, user: duplicate)

      holder_ready = Queue.new
      release_holder = Queue.new
      holder_pid_queue = Queue.new
      merge_result = nil
      holder_thread = on_own_connection do
        holder_pid_queue << backend_pid
        ActiveRecord::Base.transaction do
          merge_result = run_merge(admin:, canonical:, duplicate:, review_case:)
          holder_ready << true
          release_holder.pop
        end
      end
      holder_pid = wait_for_signal(holder_pid_queue, thread: holder_thread)
      wait_for_signal(holder_ready, thread: holder_thread)

      contender_pid_queue = Queue.new
      submission_result = nil
      contender_thread = on_own_connection do
        contender_pid_queue << backend_pid
        submission_result = run_submission(user: duplicate, application: draft)
      end

      confirm_blocked_then_release(
        wait_for_signal(contender_pid_queue, thread: contender_thread),
        holder_pid:, release_queue: release_holder, holder_thread:, contender_thread:
      )

      assert merge_result.success?, "expected the merge (holder) to succeed: #{merge_result&.message}"
      assert_not submission_result.success?, 'expected the submission to fail closed once the applicant was merged'
      assert_includes submission_result.error_messages, 'This record is no longer an eligible active record.'
      draft.reload
      assert_equal 'draft', draft.status, 'zero side effects: the draft must not have transitioned to in_progress'
      assert_equal 0, Event.where(action: 'application_status_changed', auditable: draft).count
    ensure
      cleanup_duplicate_review_test_data!(admin, canonical, duplicate)
    end

    # The case gates its duplicate subject. The canonical applicant shares merge locks but remains eligible.
    # This ordering lets submission commit before the duplicate's application transfers.
    test 'submission commits first: the merge then proceeds normally, transferring the duplicate application' do
      admin, canonical, duplicate, review_case = build_fixtures
      draft = create(:application, :draft, user: canonical)
      # An archived duplicate application avoids a conflict with the canonical applicant's active submission.
      duplicate_application = create(:application, :archived, user: duplicate)

      holder_ready = Queue.new
      release_holder = Queue.new
      holder_pid_queue = Queue.new
      submission_result = nil
      holder_thread = on_own_connection do
        holder_pid_queue << backend_pid
        ActiveRecord::Base.transaction do
          submission_result = run_submission(user: canonical, application: draft)
          holder_ready << true
          release_holder.pop
        end
      end
      holder_pid = wait_for_signal(holder_pid_queue, thread: holder_thread)
      wait_for_signal(holder_ready, thread: holder_thread)

      contender_pid_queue = Queue.new
      merge_result = nil
      contender_thread = on_own_connection do
        contender_pid_queue << backend_pid
        merge_result = run_merge(admin:, canonical:, duplicate:, review_case:)
      end

      confirm_blocked_then_release(
        wait_for_signal(contender_pid_queue, thread: contender_thread),
        holder_pid:, release_queue: release_holder, holder_thread:, contender_thread:
      )

      assert submission_result.success?, "expected the submission (holder) to succeed: #{submission_result.error_messages}"
      assert_equal 'in_progress', draft.reload.status
      assert merge_result.success?, "expected the merge to proceed normally once the submission committed: #{merge_result&.message}"
      assert_equal canonical.id, draft.reload.user_id, 'the canonical keeps the application it just submitted'
      assert_equal canonical.id, duplicate_application.reload.user_id,
                   "the duplicate's application must have transferred to the canonical survivor"
    ensure
      cleanup_duplicate_review_test_data!(admin, canonical, duplicate)
    end

    test 'simultaneous submissions serialize on the exact draft and create lifecycle side effects once' do
      user = create(:constituent)
      draft = create(:application, :draft, user: user)

      holder_ready = Queue.new
      release_holder = Queue.new
      holder_pid_queue = Queue.new
      first_result = nil
      holder_thread = on_own_connection do
        holder_pid_queue << backend_pid
        ActiveRecord::Base.transaction do
          first_result = run_submission(user:, application: draft)
          holder_ready << true
          release_holder.pop
        end
      end
      holder_pid = wait_for_signal(holder_pid_queue, thread: holder_thread)
      wait_for_signal(holder_ready, thread: holder_thread)

      contender_pid_queue = Queue.new
      second_result = nil
      contender_thread = on_own_connection do
        contender_pid_queue << backend_pid
        second_result = run_submission(user:, application: draft)
      end

      confirm_blocked_then_release(
        wait_for_signal(contender_pid_queue, thread: contender_thread),
        holder_pid: holder_pid,
        release_queue: release_holder,
        holder_thread: holder_thread,
        contender_thread: contender_thread
      )

      assert first_result.success?, first_result.error_messages.inspect
      assert second_result.failure?, 'the second submit must requalify the exact locked row and fail'
      assert_includes second_result.error_messages, 'This application is no longer a draft.'
      assert_equal 'in_progress', draft.reload.status
      assert_equal 1, ApplicationStatusChange.where(application: draft).count
      assert_equal 1, Event.where(action: 'application_status_changed', auditable: draft).count
      assert_equal 1, Event.where(action: 'application_updated', auditable: draft).count
      assert_equal 0, Notification.where(notifiable: draft).count
      assert_equal 1, ActiveStorage::Attachment.where(record: draft, name: 'income_proof').count
    ensure
      cleanup_duplicate_review_test_data!(user)
    end

    test 'submission commits first: a stale save-draft fails closed without undoing lifecycle state' do
      user = create(:constituent, hearing_disability: false, vision_disability: true)
      draft = create(:application, :draft, user: user, annual_income: 10_000, household_size: 1)

      holder_ready = Queue.new
      release_holder = Queue.new
      holder_pid_queue = Queue.new
      submission_result = nil
      holder_thread = on_own_connection do
        holder_pid_queue << backend_pid
        ActiveRecord::Base.transaction do
          submission_result = run_submission(user:, application: draft)
          holder_ready << true
          release_holder.pop
        end
      end
      holder_pid = wait_for_signal(holder_pid_queue, thread: holder_thread)
      wait_for_signal(holder_ready, thread: holder_thread)

      contender_pid_queue = Queue.new
      draft_save_result = nil
      contender_thread = on_own_connection do
        contender_pid_queue << backend_pid
        draft_save_result = run_draft_save(user:, application: draft)
      end

      confirm_blocked_then_release(
        wait_for_signal(contender_pid_queue, thread: contender_thread),
        holder_pid: holder_pid,
        release_queue: release_holder,
        holder_thread: holder_thread,
        contender_thread: contender_thread
      )

      assert submission_result.success?, submission_result.error_messages.inspect
      assert draft_save_result.failure?, 'the stale save-draft must requalify the exact locked row and fail'
      assert_includes draft_save_result.error_messages, 'This application is no longer a draft.'
      assert_equal 'in_progress', draft.reload.status
      assert_equal 2, draft.household_size, 'the losing save-draft must not overwrite the submitted application'
      assert_equal 50_000, draft.annual_income
      assert_not user.reload.hearing_disability, 'the losing save-draft must not mutate participant fields'
      assert user.vision_disability
      assert_equal 1, ApplicationStatusChange.where(application: draft).count
      assert_equal 1, Event.where(action: 'application_status_changed', auditable: draft).count
      assert_equal 1, Event.where(action: 'application_updated', auditable: draft).count
    ensure
      cleanup_duplicate_review_test_data!(user)
    end

    test 'save-draft commits first: a waiting submission proceeds through the canonical lifecycle once' do
      user = create(:constituent, hearing_disability: false, vision_disability: true)
      draft = create(:application, :draft, user: user, annual_income: 10_000, household_size: 1)

      holder_ready = Queue.new
      release_holder = Queue.new
      holder_pid_queue = Queue.new
      draft_save_result = nil
      holder_thread = on_own_connection do
        holder_pid_queue << backend_pid
        ActiveRecord::Base.transaction do
          draft_save_result = run_draft_save(user:, application: draft)
          holder_ready << true
          release_holder.pop
        end
      end
      holder_pid = wait_for_signal(holder_pid_queue, thread: holder_thread)
      wait_for_signal(holder_ready, thread: holder_thread)

      contender_pid_queue = Queue.new
      submission_result = nil
      contender_thread = on_own_connection do
        contender_pid_queue << backend_pid
        submission_result = run_submission(user:, application: draft)
      end

      confirm_blocked_then_release(
        wait_for_signal(contender_pid_queue, thread: contender_thread),
        holder_pid: holder_pid,
        release_queue: release_holder,
        holder_thread: holder_thread,
        contender_thread: contender_thread
      )

      assert draft_save_result.success?, draft_save_result.error_messages.inspect
      assert submission_result.success?, submission_result.error_messages.inspect
      assert_equal 'in_progress', draft.reload.status
      assert_equal 2, draft.household_size
      assert_equal 50_000, draft.annual_income
      assert_equal 1, ApplicationStatusChange.where(application: draft).count
      assert_equal 1, Event.where(action: 'application_status_changed', auditable: draft).count
      assert_equal 1, Event.where(action: 'application_updated', auditable: draft).count,
                   'rapid draft and submission updates share the existing audit deduplication window'
    ensure
      cleanup_duplicate_review_test_data!(user)
    end

    test 'role conversion commits first: final submission fails the exact constituent-role recheck' do
      user = create(:constituent)
      user.totp_credentials.create!(secret: ROTP::Base32.random, nickname: 'Authenticator', last_used_at: Time.current)
      draft = create(:application, :draft, user: user)

      holder_ready = Queue.new
      release_holder = Queue.new
      holder_pid_queue = Queue.new
      conversion_response = nil
      holder_thread = on_own_connection do
        holder_pid_queue << backend_pid
        ActiveRecord::Base.transaction do
          conversion_response = run_role_conversion(user)
          holder_ready << true
          release_holder.pop
        end
      end
      holder_pid = wait_for_signal(holder_pid_queue, thread: holder_thread)
      wait_for_signal(holder_ready, thread: holder_thread)

      contender_pid_queue = Queue.new
      submission_result = nil
      contender_thread = on_own_connection do
        contender_pid_queue << backend_pid
        submission_result = run_submission(user:, application: draft)
      end

      confirm_blocked_then_release(
        wait_for_signal(contender_pid_queue, thread: contender_thread),
        holder_pid: holder_pid,
        release_queue: release_holder,
        holder_thread: holder_thread,
        contender_thread: contender_thread
      )

      assert conversion_response[:success], conversion_response.inspect
      assert submission_result.failure?
      assert_includes submission_result.error_messages,
                      'Only constituent records can use the constituent application portal.'
      assert_equal 'draft', draft.reload.status
      assert_equal 0, ApplicationStatusChange.where(application: draft).count
    ensure
      cleanup_duplicate_review_test_data!(user)
    end

    test 'final submission commits first: later role conversion observes the serialized portal write' do
      user = create(:constituent)
      user.totp_credentials.create!(secret: ROTP::Base32.random, nickname: 'Authenticator', last_used_at: Time.current)
      draft = create(:application, :draft, user: user)

      holder_ready = Queue.new
      release_holder = Queue.new
      holder_pid_queue = Queue.new
      submission_result = nil
      holder_thread = on_own_connection do
        holder_pid_queue << backend_pid
        ActiveRecord::Base.transaction do
          submission_result = run_submission(user:, application: draft)
          holder_ready << true
          release_holder.pop
        end
      end
      holder_pid = wait_for_signal(holder_pid_queue, thread: holder_thread)
      wait_for_signal(holder_ready, thread: holder_thread)

      contender_pid_queue = Queue.new
      conversion_response = nil
      contender_thread = on_own_connection do
        contender_pid_queue << backend_pid
        conversion_response = run_role_conversion(user)
      end

      confirm_blocked_then_release(
        wait_for_signal(contender_pid_queue, thread: contender_thread),
        holder_pid: holder_pid,
        release_queue: release_holder,
        holder_thread: holder_thread,
        contender_thread: contender_thread
      )

      assert submission_result.success?, submission_result.error_messages.inspect
      assert conversion_response[:success], conversion_response.inspect
      assert_equal 'in_progress', draft.reload.status
      assert_equal 1, ApplicationStatusChange.where(application: draft).count
      assert_equal 'Users::Administrator', User.find(user.id).type
    ensure
      cleanup_duplicate_review_test_data!(user)
    end

    # ApplicationCreator reads the case under the applicant's User lock.
    # ResolutionService and DuplicateMergeService acquire that row before they resolve the case.
    # The waiting submission must observe the committed resolution.
    test 'resolution commits first: the previously gated submission then blocks, sees it, and succeeds' do
      admin, canonical, duplicate, review_case = build_fixtures
      draft = create(:application, :draft, user: duplicate)

      holder_ready = Queue.new
      release_holder = Queue.new
      holder_pid_queue = Queue.new
      resolution_result = nil
      holder_thread = on_own_connection do
        holder_pid_queue << backend_pid
        ActiveRecord::Base.transaction do
          resolution_result = run_keep_separate(admin: admin, review_case: review_case)
          holder_ready << true
          release_holder.pop
        end
      end
      holder_pid = wait_for_signal(holder_pid_queue, thread: holder_thread)
      wait_for_signal(holder_ready, thread: holder_thread)

      contender_pid_queue = Queue.new
      submission_result = nil
      contender_thread = on_own_connection do
        contender_pid_queue << backend_pid
        submission_result = run_submission(user: duplicate, application: draft)
      end

      confirm_blocked_then_release(
        wait_for_signal(contender_pid_queue, thread: contender_thread),
        holder_pid:, release_queue: release_holder, holder_thread:, contender_thread:
      )

      assert resolution_result.success?, "expected the resolution (holder) to succeed: #{resolution_result&.message}"
      assert submission_result.success?,
             "the submission must observe the committed resolution and proceed: #{submission_result&.error_messages}"
      assert_equal 'in_progress', draft.reload.status
    ensure
      cleanup_duplicate_review_test_data!(admin, canonical, duplicate)
    end

    # A refusal from the identity-review gate rolls back and releases its locks.
    # This sequential case verifies that a later resolution permits a fresh submission.
    test 'submission refused first: the refusal stands and a later resolution unblocks it' do
      admin, canonical, duplicate, review_case = build_fixtures
      draft = create(:application, :draft, user: duplicate)

      refused = run_submission(user: duplicate, application: draft)
      assert refused.failure?, 'an open registration soft match must gate the subject'
      assert_equal 'draft', draft.reload.status, 'a refused submission leaves the draft untouched'

      assert run_keep_separate(admin: admin, review_case: review_case).success?

      allowed = run_submission(user: duplicate, application: draft)
      assert allowed.success?, "resolution must clear the gate: #{allowed&.error_messages}"
      assert_equal 'in_progress', draft.reload.status
    ensure
      cleanup_duplicate_review_test_data!(admin, canonical, duplicate)
    end

    private

    def run_keep_separate(admin:, review_case:)
      DuplicateReviewCases::ResolutionService.new(
        duplicate_review_case: DuplicateReviewCase.find(review_case.id),
        actor: User.find(admin.id),
        rationale: 'confirmed different people',
        reason_codes: %w[exact_phone]
      ).call
    end

    def build_fixtures
      admin = create(:admin)
      canonical = create(:constituent, email: "portal-#{SecureRandom.hex(3)}@example.com", phone: nil)
      duplicate = nil
      begin
        Current.paper_context = true
        duplicate = create(:constituent, email: "portal-duplicate-#{SecureRandom.hex(3)}@example.com", phone: "555-#{rand(100..999)}-#{rand(1000..9999)}",
                                         communication_preference: :letter)
      ensure
        Current.reset
      end

      review_case = DuplicateReviewCase.create!(
        source: :registration_soft_match,
        subject_user: duplicate,
        deduplication_key: SecureRandom.hex(16),
        metadata: { 'reason_codes' => ['exact_phone'] },
        opened_at: Time.current,
        status: :open
      )
      review_case.duplicate_review_case_candidates.create!(candidate_user: canonical, match_reason: 'exact_phone', snapshot: {})

      [admin, canonical, duplicate, review_case]
    end

    def run_merge(admin:, canonical:, duplicate:, review_case:)
      Users::DuplicateMergeService.new(
        actor: User.find(admin.id),
        duplicate_review_case: DuplicateReviewCase.find(review_case.id),
        canonical_user: User.find(canonical.id),
        duplicate_user: User.find(duplicate.id),
        same_person_confirmed: true,
        rationale: 'confirmed same person via support call',
        reason_codes: %w[exact_phone],
        contact_choices: { phone: 'duplicate', phone_type: 'voice', email: 'canonical', address: 'canonical' },
        delivery_choice: 'canonical'
      ).call
    end

    def run_submission(user:, application:)
      form = ApplicationForm.new(
        current_user: User.find(user.id),
        application: Application.find(application.id),
        annual_income: '50000',
        household_size: 2,
        submission_method: 'online',
        hearing_disability: false,
        vision_disability: true,
        speech_disability: false,
        mobility_disability: false,
        cognition_disability: false,
        certifying_professional_name: 'Test Provider',
        certifying_professional_phone: '555-1234',
        certifying_professional_email: 'provider@test.com',
        terms_accepted: true,
        information_verified: true,
        disability_information_release_authorized: true,
        income_proof: submitted_proof('income_proof.pdf', user: user),
        residency_proof: submitted_proof('residency_proof.pdf', user: user, slot: 'residency_proof'),
        is_submission: true
      )
      ApplicationCreator.call(form)
    end

    def run_draft_save(user:, application:)
      form = ApplicationForm.new(
        current_user: User.find(user.id),
        application: Application.find(application.id),
        annual_income: '62000',
        household_size: 4,
        submission_method: 'online',
        hearing_disability: true,
        vision_disability: false,
        speech_disability: false,
        mobility_disability: false,
        cognition_disability: false,
        certifying_professional_name: 'Draft Provider',
        certifying_professional_phone: '555-4321',
        certifying_professional_email: 'draft-provider@test.com',
        terms_accepted: true,
        information_verified: true,
        disability_information_release_authorized: true,
        is_submission: false
      )
      ApplicationCreator.call(form)
    end

    # A submission leaves draft only with its required proofs.
    def submitted_proof(fixture, user:, slot: 'income_proof')
      upload = Rack::Test::UploadedFile.new(Rails.root.join('test/fixtures/files', fixture), 'application/pdf')
      scanned_upload(upload, user: user, slot: slot).signed_id
    end

    def run_role_conversion(user)
      result = Users::CapabilityWriter.call(
        actor: User.find(@conversion_admin.id), user: User.find(user.id), operation_id: SecureRandom.uuid,
        intent: Users::CapabilityWriter::Intent.change_role(Users::Administrator), **freshly_authenticated_session(@conversion_admin)
      )
      { success: result.changed?, message: result.message }
    end
  end
end
