# User Management

Applicants, guardians, and staff all live in the `users` table, separated by STI subclass.

Each subclass lives under `Users::` (`Users::Constituent`, `Users::Vendor`, and so on), and `users.type` always stores that full name. There are no top-level aliases such as `Constituent`, so reference a role by its `Users::` class.

Role decides what someone can do.

Stored contact decides how they can be reached.

Neither one decides whether they can sign in.

Duplicate review is the machinery for deciding whether two similar records are the same person.

[`User`](../../app/models/user.rb) itself is thin; the behavior is in concerns:

| Concern | Owns |
| --- | --- |
| [`UserProfile`](../../app/models/concerns/user_profile.rb) | Contact normalization and validation, encrypted fields, profile-change history |
| [`UserAuthentication`](../../app/models/concerns/user_authentication.rb) | Passwords, sessions, MFA credentials |
| [`UserRolesAndCapabilities`](../../app/models/concerns/user_roles_and_capabilities.rb) | Roles, plus separately assigned capabilities such as training and evaluation |
| [`UserGuardianship`](../../app/models/concerns/user_guardianship.rb) | Relationship queries and effective-contact resolution |

## Contact is not sign-in, and neither is delivery

A paper applicant with a phone and no email is a real constituent who can be contacted and served, and who has no portal account. The [contact predicates](../../app/models/concerns/user_contact_predicates.rb) keep the three questions apart:

| Method | Answers |
| --- | --- |
| `real_email?` / `real_phone?` | Is a usable value stored? Blank, invalid, and synthetic values are excluded. |
| `sms_capable_phone?` | Real phone with `phone_type: text`. |
| `portal_access_eligible?` | Whether either real contact exists. The name overpromises: it grants nothing. |
| `email_backed_public_portal_account?` | Whether a real primary email exists, which public access requires. |

Sign-in additionally requires `public_login_active?` — merged, suspended, and inactive records are out. [`User.find_by_login_identifier`](../../app/models/user.rb) will match on a real phone, but only for an account that also has a real email. Account-access delivery picks email or an SMS-capable phone independently of that.

Synthetic values are internal, never destinations: dependent emails ending `@system.matvulcan.local`, phones beginning `000`. Paper intake can also leave contact fields genuinely blank for phone-only or address-only constituents, and address-only records need a complete mailing address because letters are the only way to reach them.

A dependent's effective contact may resolve to a guardian's. That routes messages; it does not make the guardian's email the dependent's login.

### Editing contact later

[`UserProfile`](../../app/models/concerns/user_profile.rb) treats a profile edit differently from intake. A constituent editing their own portal profile keeps a real primary email. An ordinary admin edit cannot strip a constituent's last usable email or phone and turn them into an address-only record, though records already in that state stay editable with letter delivery and a full address. Email delivery needs a real email, and a dependent's valid delivery email satisfies that even when their primary is synthetic — again without granting portal access.

Staff can record missing contact details when creating a paper applicant. For an existing adult or dependent, paper intake preserves the primary email, phone and phone type. Use **Edit User** for verified account contact corrections before submitting the application. The account email and phone fields are disabled for administrators and dependents with synthetic login details. Administrators change their own contacts through verified account settings. For eligible dependents, use **Correct dependent correspondence** to verify a new delivery address or phone without granting account access. Reissue affected secure links after saving. Staff can still edit the mailing address and preferences. The [paper intake tests](../../test/services/applications/paper_application_service_test.rb) cover these distinctions.

## How people get into the table

**Public registration.** [`RegistrationsController`](../../app/controllers/registrations_controller.rb) accepts an email address and returns the same confirmation for existing and unknown accounts, behind durable IP and recipient budgets. A sixty-minute ownership link opens the profile/password form; no account or session is created before proof. [`Users::RegistrationCompletion`](../../app/services/users/registration_completion.rb) treats the proof's email as authoritative, sends existing owners to sign-in without changing or authenticating their accounts, and runs [`DuplicateDetectionService`](../../app/services/duplicate_detection_service.rb) for a new account. A soft name/date-of-birth match and its required review case commit together. Phone is added later through verified contact changes. Similarity is evidence for staff, not permission to take over an account.

**Paper and admin intake.** [`Applications::UserCreationService`](../../app/services/applications/user_creation_service.rb) creates constituents who may never use the portal. Email-backed accounts get an internal password plus a forced password change; no raw password is handed back for staff to read out. [`PaperIdentityReview`](../../app/services/applications/paper_identity_review.rb) separates contact collisions that block creation from candidates staff can judge, and the writers — [`PaperApplicationService`](../../app/services/applications/paper_application_service.rb), [guardian quick-create](../../app/services/applications/paper_guardian_quick_create_service.rb), [guardian/dependent management](../../app/services/applications/guardian_dependent_management_service.rb) — recheck the reviewed facts before saving and record decisions as `paper_intake` cases. Selecting an existing person reuses that record, which is not a merge. Retired duplicates cannot be selected, and guardian selection also requires an active account.

Admin user index and search render ordinary User associations. Paper applicant pickers, dependent summaries, and user details consume [`AdmissionEligibility`](../../app/services/applications/admission_eligibility.rb): active/pending applications block admission; rejected or archived history alone does not start the approved-only waiting duration. Search preloads relationships, grants, and application/product history for its selected results. Eligibility previews remain advisory; paper and portal writers recheck under their existing locks.

Search rows receive explicit presentation locals from `Admin::UsersHelper#user_search_result_locals`, keeping admission and native application/product reads out of ERB preparation fragments. The constituent dashboard's personal application status card appears only for an approved application, showing its blocking-admission message and separate remaining service duration. Rejected or archived applications do not gain that card.


**Portal dependent creation.** The [dependent controller](../../app/controllers/constituent_portal/dependents_controller.rb) saves the dependent, relationship and any `portal_dependent` case together. Guardian-supplied contacts are for correspondence. The form does not let a guardian opt the dependent into the newsletter. See the [guardian relationship guide](guardian_relationship_system.md).

<a id="32-name-and-dob-review-flag"></a>

The user detail loader prepares ordered personal/dependent application lists, active applications, approval dates, and latest voucher dates before rendering. Its application summary is one shared partial inside a named Turbo frame; a successful application edit refreshes that representation through the same loader. These projections do not change admission policy or expand which user's applications a route may select.

## Duplicate review

A match is a question, not a verdict. The case holds the evidence and the eventual decision. `users.needs_duplicate_review` is only a cached badge derived from open cases of any source and unresolved current name/date-of-birth pairs — clearing the boolean resolves nothing.

### What blocks application submission

One thing, narrowly: an **open `registration_soft_match` case whose subject is the applicant**. Sign-in, drafting, editing, and autosave stay available throughout.

A guardian's own case does not block their dependent's application. Being named as a candidate on someone else's case blocks nothing. Cases from other sources do not gate at all. And resolving one qualifying case is not enough while another is still open.

[`Application.identity_review_pending_for?`](../../app/models/concerns/application_submission_eligibility.rb) is the rule; [`ApplicationCreator`](../../app/services/applications/application_creator.rb) evaluates it under lock at submission, and the portal calls the same predicate to explain the restriction beforehand.

### Resolutions

The [admin duplicate review controller](../../app/controllers/admin/duplicate_reviews_controller.rb) presents evidence and actions; [`ResolutionService`](../../app/services/duplicate_review_cases/resolution_service.rb) records the decision with its actor and rationale.

| Outcome | Meaning |
| --- | --- |
| `keep_separate` | Different people. Nothing is combined. |
| `existing_person_selected` | Paper intake chose an existing candidate for the proposed identity. |
| `same_person_confirmed` | A merge completed through the merge service. |
| `superseded_by_merge` | A related post-import case became moot because of a merge — not an identity finding of its own. |

Existing-person selection is recorded only by inline paper intake through `ResolutionService#select_existing`, not by the admin queue resolve action.

For a registration case, only keeping the records separate or completing a merge releases the submission gate. Needing more information, a security investigation, and an unverified relationship all leave the case open. Resolved cases keep their decision and evidence.

### Post-import pairs

[`DuplicateReconciliation::Population`](../../app/services/duplicate_reconciliation/population.rb) derives candidate pairs from names and dates of birth, and [`ReviewPairService`](../../app/services/duplicate_reconciliation/review_pair_service.rb) rechecks a pair before opening or reusing a case. The queue may group connected pairs for browsing, but each decision covers exactly two people: keeping A and B separate says nothing about A and C.

[`DuplicateReviewCase.reconciliation_pairs`](../../app/models/duplicate_review_case.rb) recognizes strict post-import cases and terminal inline paper keep-separate cases with one distinct pair and a `name_dob` reason. Existing-person selection, address-only decisions, and historical audit-only records do not settle pairs. Open pair work takes precedence over completed evidence. Discovery and flag projection use the same case-owned rules; a different unresolved pair can still require a flag after one pair is settled.

## Merging

[`Users::DuplicateMergeService`](../../app/services/users/duplicate_merge_service.rb) handles confirmed same-person merges from registration soft matches and valid post-import pairs. Staff pick the survivor, explain the decision, and settle conflicting contact and delivery details. Four boundaries hold:

- **Login stays with the survivor** — its password, MFA, and login email. When only one record is email-backed, that record has to be the survivor.
- **Applications and relationships move with their history**, lifecycle intact.
- **The duplicate is retired, not deleted.** It goes inactive, points at the survivor, loses its primary email, phone, and sessions, and remains as evidence.
- **Live work can block the merge** — conflicting applications, a pending recovery request, incompatible guardian relationships, or secure requests whose delivery ownership would become invalid.

Hand-editing foreign keys or destroying the duplicate skips the eligibility rechecks the service performs under shared locks, and leaves no record of the decision. Writers that participate in merges follow the [merge integrity contract](service_architecture.md#merge-integrity-lock-boundary).

## Guardians

[`UserGuardianship`](../../app/models/concerns/user_guardianship.rb) owns relationship queries and effective-contact helpers. A guardian/dependent pair is unique, and nobody can be their own guardian.

A relationship and an application's `managing_guardian` answer different questions: the relationship says these two people are connected, the application says who manages that application. Recipient selection belongs to each workflow — `application.user.email` is not a general answer. See [Guardian Relationship System](guardian_relationship_system.md), particularly [stored contact ownership](guardian_relationship_system.md#canonical-stored-contact-ownership).

## Admin tools

[`Admin::UsersController`](../../app/controllers/admin/users_controller.rb) covers lists, profile edits, roles, capabilities, and account actions, with search and filtering in [`Users::FilterService`](../../app/services/users/filter_service.rb). Because email is encrypted, email search goes through [HMAC search tokens](../../app/models/concerns/user_email_search.rb); a dependent with no email of their own can also be found by a linked guardian's.

### Staff access and recovery

Changing a role or granting a capability requires a current MFA session authenticated within five minutes. If prompted, confirm your identity, review the person and proposed change, then choose **Confirm change**. Cancelling leaves access unchanged. Removing an explicit capability can proceed without another identity check.

Roles provide capabilities (an administrator can both train and evaluate); `can_train` and `can_evaluate` can also be granted to a role that does not provide them, and a grant is never stored for a role that provides it. [`Users::CapabilityWriter`](../../app/services/users/capability_writer.rb) is the one writer for role and capability changes. A change that would leave a person with open assigned work (training or evaluation rows that are neither completed nor cancelled) first answers with a confirmation dialog naming the open work; the confirmation is a signed, 15-minute token bound to the admin, the person, the change and the work shown, so work that changed in the meantime asks again. The change, its audits and a receipt event (`staff_capability_operation_applied`) commit together, and replaying the same operation returns the first outcome instead of repeating it. Receipt messages never name the person, because the receipt stores the message and a replay shows it again. Removing access never cancels or reassigns work: each affected application records `trainer_access_removed` or `evaluator_access_removed`, the target user's page lists the change history, and the work waits for reassignment.

Open work whose assignee can no longer take it appears in **Evaluations Needing Reassignment** and **Training Needing Reassignment** on the admin dashboard and in the matching application filters. Training also lists an application whose covering trainer can no longer take training, even when no appointment is open; **Reassign Trainer** then moves the coverage alone. A no-show counts as open work only until a later session exists for the application. Those lists are computed from the data (`Application.needing_evaluator_reassignment`, `needing_trainer_reassignment`), so regranting access or reassigning removes an application from them; nothing is stored. A trainer or evaluator request rechecks access on the locked user row, so a request that loaded the person before their access was removed cannot finish work afterwards; keeping the assignment for recovery does not keep the permission to act on it. The writers take locks in one order: users (ascending id), then the application, then evaluations and training sessions, so a capability change and an assignment never wait on each other. See [reassignment and delivery](../features/application_workflow_guide.md#training-and-follow-up) and the [writer tests](../../test/services/users/capability_writer_test.rb).

**Delete MFA tokens** requires recent authentication and is blocked for administrator accounts, including the system user. For other eligible users it removes WebAuthn, TOTP and SMS credentials, revokes sessions and cancels pending contact changes. **Access History** shows both completed and blocked deletions.

Approving a [security-key recovery request](../../app/controllers/admin/recovery_requests_controller.rb) removes WebAuthn credentials, revokes every target-user session and cancels pending contact changes; TOTP and SMS factors remain enrolled. A different administrator must complete fresh authentication and record the approved non-SMS identity-check method, successful result and nonsecret case or procedure reference. Staff must establish that operational verification procedure and an alternate-administrator recovery path before enabling approvals; the application does not establish a person's identity from a public request or a checkbox alone.

Recovery approval, its removed-credential/session inventory, verification record and durable notification intent commit together. A later email failure does not restore credentials or sessions. The request details show the notice state and allow retry without repeating approval or creating another approval audit. Queued and transport retries reuse the original delivery correlation. An explicit retry of a terminal preparation/configuration refusal with no delivery attempt captures current delivery authorization; an already submitted or ambiguous attempt requires review. Reports of a stolen phone, lost telephone number or broader compromise require the broader account-security process because a key-only reset retains those other factors.

**Delete user** destroys the record and cascades per its associations, including constituent applications — it is blocked for the system user and for self-deletion, and is not the merge workflow.

### Duplicate maintenance tasks

Defined in [`lib/tasks/duplicates.rake`](../../lib/tasks/duplicates.rake):

| Task | Effect |
| --- | --- |
| `duplicates:discovery` | Bounded read-only diagnostic summary; personal details redacted by default. |
| `duplicates:report` | Reads pair state and prints names and IDs — no raw contact values or dates of birth. `CSV_PATH` writes a file. |
| `duplicates:sync_review_flags` | **Writes** the cached review flags from open cases and unresolved pairs. Creates no cases, events, or notifications. |

`DETAILED_PII=true` on discovery exposes personal information and refuses to run without an attached terminal, specifically so it cannot be piped into a log or run detached. The ordinary report still contains names, so its output is sensitive too.

## Tests

- [Contact predicates](../../test/models/user_contact_predicates_test.rb) and [login identifiers](../../test/models/user_login_identifier_test.rb) — contact versus public access.
- [Registration](../../test/controllers/registrations_controller_test.rb) — duplicate outcomes and account creation.
- [Review resolution](../../test/services/duplicate_review_cases/resolution_service_test.rb) and [merge service](../../test/services/users/duplicate_merge_service_test.rb) — decisions and what survives.
- [Admin users](../../test/controllers/admin/users_controller_test.rb) — profile and account actions.
