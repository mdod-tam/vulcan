# Audit and Event Tracking

Audit history answers which actor did what, to which record, and when.

An audit event should clearly describe the business action even when no message is sent.

Notifications record communication.

History is retained when an account leaves service. Admin user management deactivates or reactivates accounts and records the responsible administrator; deactivation revokes sessions. Authored events keep their original user association. History-bearing users, applications, and vouchers cannot be destroyed through their model associations, and the admin user surface has no delete operation.

Profile and application contact changes use the actual request/command actor. Without an explicit actor, they require the configured system audit account; the affected record's owner is not assumed to have performed the write. Background profile changes are labeled `profile_updated_by_system`. Public provider submissions retain their public-source metadata and system attribution. A missing required actor or failed required audit rolls back these writes.

Voucher redemption and status-change audits are required transaction writes. A redemption's transaction ID identifies its audit; separate rapid purchases retain separate events. Cancellation receives its administrator explicitly and writes its cancellation event in the same locked transaction as the status audit. The voucher timeline reads events by their owner as well as related-record metadata, and retains distinct financial operations in its display. Voucher history is restricted from cascading deletion, while delivery tracking remains separate from proof that an email reached its recipient.

## How history is built

| Responsibility | Owner |
| --- | --- |
| Write a business event | [AuditEventService.log](../../app/services/audit_event_service.rb) |
| Store action, actor, related record, metadata, and request context | [Event](../../app/models/event.rb) |
| Record application status transitions | [Application#transition_status!](../../app/models/application.rb), with `ApplicationStatusChange` history |
| Record proof review outcomes | [ProofReview](../../app/models/proof_review.rb) |
| Assemble application history | [Applications::AuditLogBuilder](../../app/services/applications/audit_log_builder.rb) |
| Combine repeated timeline entries | [Applications::EventDeduplicationService](../../app/services/applications/event_deduplication_service.rb) |

The application timeline combines events, status changes, proof reviews, selected notifications, and related profile changes. It can also synthesize a creation entry for older applications without a stored creation event. So a timeline entry doesn't guarantee that a matching `Event` row exists.

## Two different kinds of deduplication

**At creation:** `AuditEventService` checks the previous five seconds for the same action, auditable record, and action-specific fingerprint. It returns `nil` when suppressing a duplicate and raises if the new event fails validation. It skips this check for `application_created`, events without an auditable record, and profile/contact/vendor/voucher mutations without an operation ID. Equal masked values cannot identify the same mutation; each real save must remain visible, including a repeated transition.

**At display:** the timeline groups matching fingerprints into one-minute buckets and chooses a representative. It favors creation events, then status changes, then proof reviews/events, then notifications. This changes the display without deleting stored records.

Each business event still needs a single owner. Neither layer substitutes for that: creation-time deduplication is a five-second window, not a concurrency guarantee, and display deduplication only hides what two writers already stored.

Fingerprints are what separate a legitimate repeated action from a duplicate — the blob for an attachment, the case ID for duplicate review, the retired user ID for a merge, the step name for a paper follow-up failure. A caller that passes `operation_id` in metadata distinguishes separate operations even when they occur close together; a retry of the same operation within five seconds is suppressed. Email template edits and toggles use this. The creation and display fingerprints are computed separately, so a new action can be distinguished in one layer and collapsed in the other.

## Event ownership

| Workflow | Where its history belongs |
| --- | --- |
| Application lifecycle | Creation services log creation; `transition_status!` records real status changes as `application_status_changed`. Automatic approval uses that action with trigger metadata. |
| Proof intake and review | Attachment services own upload history; [`ProofDecisionFollowUp`](../../app/services/applications/proof_decision_follow_up.rb) owns `proof_approved` and `proof_rejected`, once the writer that recorded the decision commits. Rejection delivery belongs to secure-request services. |
| Disability certification | Certification and document-signing services own provider requests, received documents, review, and signing outcomes. |
| DocuSeal request recovery | `SubmissionService` records `document_signing_request_unconfirmed` for uncertain provider/local outcomes and `document_signing_follow_up_failed` after a confirmed local commit. Known submission IDs and operation IDs support staff recovery without repeating the provider call. The application timeline includes these actions. |
| Initial voucher issuance attention | `IssueInitialVoucherJob` records `initial_voucher_issuance_attention` plus a record-only internal administrator notice for committed warnings or unknown outcomes. Only confirmed rollback failures are automatically retried. If recording attention fails, the job retains a safe manual-recovery exception in failed executions. |
| Duplicate review and merging | [CreateService](../../app/services/duplicate_review_cases/create_service.rb), [ResolutionService](../../app/services/duplicate_review_cases/resolution_service.rb), and [DuplicateMergeService](../../app/services/users/duplicate_merge_service.rb) own their respective case/merge events. |
| Paper identity decisions | Case services record `duplicate_review_case_opened` and `duplicate_review_case_resolved` for self-applicant, guardian, and dependent decisions, in the business transaction. Keep-separate records one case per actual pair; existing-person selection creates no second user. See [paper intake](../development/paper_application_architecture.md). |
| Paper follow-up failure | `Applications::PaperCreationFollowUp` attempts an `application_post_creation_step_failed` event for each failed independent follow-up after a confirmed commit, identifying the failed step and error class. The transaction owner invokes the same recorder for a callback error after confirming the commit. Failure to record this warning must not invite duplicate intake. |
| Review follow-up failure | When a proof review or a certification rejection commits but a later step fails, [ReviewCommit](../../app/services/applications/review_commit.rb) hands the error to `ProofReview#log_follow_up_failure`, which attempts a `proof_review_follow_up_failed` event naming the review, its proof type, and the error class. The reviewer reports the saved decision with a warning. |
| Communication | `NotificationService` sets the notification row's `audited` flag when `audit: true`; it does not compose a generic `Event`. Business events belong to their workflow owners. |
| Delivery controls | [ControlWriter](../../app/services/email_delivery/control_writer.rb) owns `email_control_changed` and `email_template_pair_toggled`. Bulk template changes include each pair event and one `email_templates_bulk_enabled` or `email_templates_bulk_disabled` summary in the same transaction. Operation IDs prevent a replay from reversing a later change. |
| Delivery outcomes | [EmailDelivery::Outcome](../../app/services/email_delivery/outcome.rb) owns `email_delivery_suppressed`, `email_delivery_configuration_error`, `email_delivery_enqueue_failed`, and `essential_communication_submitted`, keyed by the original delivery request. The job records adapter failures at the actual enqueue boundary, including after commit. Essential handoff records provider submission under a control exception; none of these events proves recipient delivery. |
| Legacy mail cleanup | [LegacyMailJobs](../../app/services/email_delivery/legacy_mail_jobs.rb) records `email_delivery_legacy_job_removal_requested` before deleting the queue job, then `email_delivery_legacy_job_removed` for confirmed absence. Reruns complete unfinished requests even when the queue row has already gone. |
| Staff access and assignment | [CapabilityWriter](../../app/services/users/capability_writer.rb) records `capability_granted` and `capability_removed` on the affected user, one event per capability with a shared operation correlation, and `staff_capability_operation_applied` as the replay receipt. Each affected application gets `trainer_access_removed` or `evaluator_access_removed`; the assignment stays with its former holder. [Applications::TrainerAssignment](../../app/services/applications/trainer_assignment.rb) and [Applications::EvaluatorAssignment](../../app/services/applications/evaluator_assignment.rb) own `trainer_assigned`, `trainer_reassigned`, `trainer_unassigned`, `evaluator_assigned` and `evaluator_reassigned`; every assignment and reassignment event carries the `operation_id` that its notices name. |
| Contact changes | [ContactChangeAudit](../../app/models/concerns/contact_change_audit.rb) records `alternate_contact_updated`, and `certifying_professional_info_updated` for a submitted application, from every write path that changes a value; a save that only swaps an empty value for an empty string records nothing. These events store masked old and new values so staff can see what was replaced without copying full personal values. [SubmitProviderInfo](../../app/services/applications/submit_provider_info.rb) refuses conflicting provider details before saving. A refusal leaves the request open and records no provider change. The audit can flag a change in the stored format of an otherwise matching value for review. |
| Vendor W9 | Changing the business name, tax ID or address on an approved or pending W9 records `w9_details_changed` with the changed field names and status. Without a replacement form, [Vendor](../../app/models/users/vendor.rb) resets the W9 to `not_submitted`. A replacement goes to pending review. Voucher processing requires an approved vendor and an attached, approved W9. |
| Secure request links | Revocation and expiration events come from each form model's audit hooks; see [secure request links](secure_request_links.md). |

[SecureRequestDelivery](../../app/services/secure_request_delivery.rb) pairs late-suppression notification updates with link revocation in one transaction. The issuing service still owns recipient selection and any application-state compensation; [SecureFormReplacement](../../app/services/secure_form_replacement.rb) applies the cooldown. Invoice/evaluation workflow events retain domain attribution and errors before enqueue; they are distinct from the shared transport outcome. Voucher warnings record `expiration_warning_requested` with the request ID and enqueue outcome; historical `expiration_warning_sent` rows remain part of warning deduplication.

Equipment uses the same Event records throughout purchasing and fulfillment. Needs edits, bid creation and amendments, PO award and sending, vendor and price edits, stock intake and receipt, allocation and release, shipments, and corrections record the actor, recording time, and relevant before/after values. Bid and PO numbers and initial awarded prices are captured when recorded. Stock receipts produce one event per received physical unit; device identifiers use the existing encrypted audit storage. Bid, PO, and purchasing-needs pages show these events at the bottom. Application Activity History reaches the same events through beneficiary and physical-device links, including stock acquisition before allocation. Separate financial edits carry operation IDs so rapid valid edits remain distinct. Business dates such as shipment and PO-sent dates remain separate from the audit recording time. Initial entries display only the recorded value; later corrections display the old and new values, including explicit removals and zero amounts.

Stock allocation also records the purchasing-need quantity change or the original device's withdrawal and replacement link. Releasing or swapping that replacement keeps the original device's history connected. Admin and evaluator equipment-profile edits use the same change audit; the admin editor rejects stale profile versions before saving either the profile or purchasing needs. Admin address drafts may be incomplete, while explicitly confirmed evaluator destinations must be complete.

Application Activity History includes iCanConnect assessment, training and service-bill evidence edits, filing and corrections. Ordinary device-price edits from either the PO form or financial review use `equipment_purchase_cost_recorded` once. Filed-cost corrections retain their separate reason, external reference and before/after evidence audit.

Device-price entry uses the same dollars-and-cents parser for PO awards, ordinary cost edits and filed corrections. Malformed amounts and fractional cents are rejected before a durable price or success audit is recorded; unknown prices remain blank.

Delivery outcomes and legacy cleanup use database-enforced identities in addition to the ordinary five-second audit window. The four Outcome actions retain one event per nonblank original request ID and action, including retries after the window. Contextless delivery refusals remain separate observations. Legacy cleanup identifies each queued record across its removal-request and confirmation events; confirmation distinguishes deletion by the current call from a row already absent during recovery. Queue unavailability leaves the request incomplete. All these writes pass through `AuditEventService` and its metadata privacy filter.

Invoice generation and payment notice failures include their notice kind and operation ID, retaining system attribution for generation and the authenticated payment actor for payment. Feedback bounce events identify the delivery attempt, so separate recipients or attempts for the same originating record retain their own events; the attempt lock, provider receipt key and bounce-event association still guard replay.

`paper_identity_no_match_confirmed` remains readable as historical evidence and has no new writer. Historical audit-only rows are not automatically treated as pair decisions.

Action names are an interface: displays and reports match on them, so renaming one silently changes what those surfaces find, and a near-duplicate name splits a history that used to be whole. Adding an event does not put it on any timeline either — the builder decides which records to load.

## Actors and metadata

Metadata must be a JSON object; both the model and a database check enforce this. The database default is `{}`.
The check is added without validating existing rows, then validated in a separate migration so the table scan
does not hold the addition's exclusive lock. New writes are checked as soon as the constraint is added.
When present and non-null, `changes` must also be an object so field-history readers can iterate its entries.
Individual change values retain their existing array, old/new, or from/to formats. Feature-flag toggle events require
a nonblank string `flag_name` and boolean `old_value` and `new_value`; `false` is valid. Other keys remain optional
unless their workflow requires them, and additional metadata keys are allowed.

`auditable` identifies the event's subject. Related `application_id`, `evaluation_id`, and `training_session_id`
values stay in metadata and have partial expression indexes for history lookups. These indexes use text extraction,
matching existing queries for both numeric and string JSON IDs. Multi-application events retain `application_ids`.
The whole-metadata GIN index continues to support containment queries.

Personal-value masking has one owner, [AuditMetadataPrivacy](../../app/services/audit_metadata_privacy.rb), called before the audit service logs or persists metadata. Personal changes store their masks directly in metadata; only device history uses the encrypted change-value cell. Readers display the stored values without a second privacy transformation. The [PII guide](../security/pii_encryption.md#audit-events) describes the field masks and device-history storage. Profile and contact writes without an operation ID bypass the five-second creation deduplication window, and their timelines retain stored mutations by event identity. An explicit operation ID suppresses retries of the same operation within five seconds. Eligible structural actions retain their action-specific five-second fingerprints; masked-value equality does not prove a retry or a reversion.

Masking follows personal fields through nested hashes and collections and also applies to values wrapped in a secret or withheld field. Metadata name snapshots, including staff assignment and completion names, retain initials. The exact actor ID and any role metadata are preserved. `Event#user` remains the account association for authorized screens to resolve the actor's current identity, so a masked name snapshot does not remove attribution.

The actor is the authenticated person who performed the action. Public proof and provider-info submissions instead record [PublicAuditActor](../../app/services/public_audit_actor.rb), since anyone can hold a bearer link; the person the submission was made for belongs in metadata rather than in the actor.

Notification creation failures propagate to their workflow owner and attempt a `notification_creation_failed` event with the supplied actor, notification type, recipient ID and error class. An enclosing transaction rolls that event back with its failed operation; after a committed decision, it records incomplete follow-up without erasing the decision. Failed MFA verification uses the system audit actor and identifies the targeted account separately.

`PublicAuditActor` resolves the administrator at `system@mdmat.org`, provisioned by [`bin/rails db:bootstrap`](../infrastructure/setup_and_maintenance.md#bootstrapping-an-environment). Missing that account skips public audit events; public registrations needing a duplicate-review case roll back. Creating a staff administrator alone does not satisfy this dependency.

Metadata stays small and bounded — stable IDs, reason codes, status changes, channel, batch or form identifiers, the failed step. Raw tokens and bearer URLs are credentials and do not belong in a durable row. Notes, identity rationales, and free-text rejection/decline reasons are withheld from audit metadata; the owning workflow's authorized detail view remains responsible for full text. Stored case snapshots and other workflow records still require their own privacy review.

The `Event` model reads request context from `Current`. Background work may have no request context, so pass the actor explicitly. Workflow flags such as `Current.paper_context` belong to their owning service. A native `Current.set` block restores the caller's previous value, including `nil`, `false`, or `true`, when the scope ends.

## Troubleshooting and changes

| Symptom | Check |
| --- | --- |
| Missing database event | Owning workflow, event validation, the five-second creation fingerprint, and the system audit account for public requests. |
| Stored event missing from the screen | Builder inclusion rules, related-record lookup, and display fingerprint. |
| Duplicate history | Multiple writers for the same business action before adjusting deduplication. |
| Different actions collapsed together | The distinguishing metadata in both creation and display fingerprints. |

The interesting assertion is rarely that an event exists — it is that a genuinely repeated action produces two rows while a retried one produces a single row, which only shows up in a test that exercises the owner rather than `AuditEventService` directly. An export built from the timeline isn't an audit dataset either. For that, query the underlying models in batches.

[Timeline builder tests](../../test/services/applications/audit_log_builder_test.rb), [display deduplication tests](../../test/services/applications/event_deduplication_service_test.rb), and [status-history tests](../../test/models/application_status_change_lifecycle_test.rb) are the references. [Notifications](notifications.md) and [proof review](proof_review_process_guide.md) own their own histories.
