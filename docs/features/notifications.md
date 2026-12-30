# Notifications

A notification records what this application tried to tell someone. It can appear in the notification list, trigger an email or printable letter, or simply preserve communication history.

Audit events record what happened.

Rails flash messages give immediate request feedback.

## The normal flow

1. The workflow calls `NotificationService.create_and_deliver!` with an action, recipient, explicit actor, and related record.
2. The service creates a `Notification`. With `deliver: true`, its private [NotificationDispatch](../../app/services/email_delivery/notification_dispatch.rb) adapts the catalog arguments and attempts delivery; `deliver: false` creates history only. Creation failure raises after safe diagnostics and a `notification_creation_failed` audit when storage is available. That audit participates in the caller transaction: a rolled-back workflow does not leave a false committed notification failure; a failure during post-commit follow-up remains visible without undoing the completed operation.
3. The mailer builds the message and resolves its destination. Preference-sensitive messages can become letters in the print queue.
4. Routing metadata records the actual channel and reason. A queued message doesn't mean the recipient got it.

The requested channel is `:email`, `:letter`, or record-only `:sms`, and what happened instead is recorded in `actual_delivery_channel` and `delivery_route_reason` — the requested channel alone will not explain a message that became a letter. SMS never comes from here; specific workflows send it through `SmsService`.

## Which workflow owns delivery?

| Communication | Owner and behavior |
| --- | --- |
| Voucher expiration | [ExpirationProcessorService](../../app/services/vouchers/expiration_processor_service.rb) locks each voucher and commits its expired status, business audit, and record-only notification together. It then dispatches the notice independently of the active-voucher scope. |
| Ordinary notification | [NotificationService](../../app/services/notification_service.rb) creates the row and calls the mapped mailer. |
| Proof approval | [`ProofDecisionFollowUp`](../../app/services/applications/proof_decision_follow_up.rb) records the audit event and a notification without sending a message. |
| Proof rejection | [RequestProofResubmission](../../app/services/applications/request_proof_resubmission.rb) issues the secure upload request. A failed delivery leaves the review saved and lets staff see a warning. A link that cannot be issued records `proof_resubmission_request_failed`. |
| Request for provider details | [RequestProviderInfo](../../app/services/applications/request_provider_info.rb) owns the secure request and delivery. |
| Disability certification | [DisabilityCertificationService](../../app/services/applications/disability_certification_service.rb) and [DisabilityCertificationReviewer](../../app/services/applications/disability_certification_reviewer.rb) own provider requests and follow-up. Rejection notices use email; certifying professionals without an email address require manual contact. DocuSeal signing has separate tracking. |
| Security-key recovery approval | Always email, including for users who prefer letters. |
| Account-access SMS | [PasswordsController](../../app/controllers/passwords_controller.rb) sends through `SmsService` and records the outcome in audit events. |

Proof rejection belongs exclusively to the secure-request flow, which gives the constituent a way to replace the document. `NotificationService` refuses generic and typed proof-rejection actions before recording them. The catalog has no generic `disability_certification_rejected` notification action; certification services own provider rejection messages.

### Record-only actions

`proof_approved`, `disability_certification_received`, `disability_certification_approved`, and `documents_requested` intentionally send nothing. The first three reflect status visible in the portal; `documents_requested` has no delivery mailer.

Proof and W9 rejection-limit warnings are in-app notices for the administrator who made the decision. Their actor remains that reviewer. They do not send the constituent-facing closure email; proof rejection beyond the limit sends that closure notice separately after the application is archived.

When delivery is requested for these actions, routing metadata records `none` / `no_email_action`. This is expected behavior.

### Application closure notices

The proof archive notice records a `max_rejections_reached` notification for the applicant under the application lock, then dispatches after commit. Its mailer retains managing-guardian contact, language and letter-preference routing. Repeating the same decision's follow-up preserves that intent without dispatching again. A missing delivery status means queue handoff is unconfirmed, not that the notice was sent or that retrying it is safe. An interrupted handoff requires staff investigation and an explicit new notice, rather than another proof rejection.

### Secure-request recipients

[SecureRequestRecipientResolver](../../app/services/applications/secure_request_recipient_resolver.rb) selects the contact owner and channel for provider-info and proof requests. Each new form stores its delivery owner and source, so the issued link retains that history. Resending creates a replacement using current eligible contact details.

The stored owner's supported locale controls messages and public form responses, with a default-locale fallback. Provider certification links use the default locale, and W9 links use the vendor's locale. Older forms without an owner fall back to the logical recipient; they do not infer a guardian. Letters have no historical address snapshot.

Automatic proof-rejection delivery does not select SMS. Staff can select it from the application detail page when retrying.

## Message content and delivery tracking

[NotificationComposer](../../app/services/notification_composer.rb) supplies short in-app text. [EmailTemplate](../../app/models/email_template.rb) supplies email content and the title of each template-based letter. Mailers, previews, shared fragments, and letters use `EmailTemplate.find_with_locale` to select the requested locale with a default-locale fallback. `ProgramContact` owns support email and phone strings. Email templates use Liquid placeholders such as `{{ first_name }}` and declared variable paths; required values must be supplied, optional values render blank when absent, and Liquid filters and control tags are unsupported.

The certification reminder letter uses system-managed mailing instructions. A training completion letter uses system-managed wording and the trainer's shared summary when the postal recipient has access to the application and cannot sign in. Other training completion versions use the editable template body. **Download sample postal PDF** in each language's editor uses the saved subject, sample details, and the same renderer that prepares the letter. The sample stays outside the print queue. To update the system-managed wording, change the relevant locale entry used by [Letters::PostalBody](../../app/services/letters/postal_body.rb).

Proof-rejection and maximum-rejection notices describe remaining attempts or the current application's closure without generating a reapplication date. Rejection or archival alone starts no waiting period; admission uses the approved-only rule owned by `Applications::AdmissionEligibility`. The maximum-rejection seed templates and preview data have no `reapply_date_formatted` variable.

The application rejection limit sends a staff warning at eight rejections and archives on the ninth. An active application at eight retains one submission attempt and its correction instructions. Rejection mail selects closure text from the application's archived status and obtains its remaining-attempt count from the proof model rule. The vendor W9 warning has its own threshold and does not archive the vendor or stop W9 resubmission.

[UpdateEmailStatusJob](../../app/jobs/update_email_status_job.rb) refreshes pollable `EmailDeliveryAttempt` rows linked to a notification. The authenticated Postmark webhook records delivery, bounce and complaint feedback. [EmailDelivery::Capture](../../app/services/email_delivery/capture.rb) disables open and link tracking for outgoing messages. Legacy message IDs can't identify the provider's message, and a queued, accepted or opened message isn't proof of delivery. See [Postmark delivery visibility](../infrastructure/postmark_delivery_visibility.md) for matching, polling limits and history semantics.

In the notification list, recipients see basic delivery status on their own notifications. Diagnostic details—including suppression reasons, destination ownership, provider feedback and tracking history—and manual notification status refresh are admin-only. Both audiences use the shared delivery presenter so the status has the same meaning.

Shared communication policy refusals use one locked notification writer. All dominates the independent Email, Printed letters and SMS switches; category settings apply across channels. Letter admission and authenticated POST release use the same captured policy. Intentional suppression stores `suppressed`; missing or unreadable settings store `error` with `delivery_error.message`. Both record actual channel `none`. The enqueue adapter preserves that distinction, and routing or delivery-error updates merge fresh metadata under a row lock so they cannot erase a worker's refusal. Public account-recovery responses do not expose these internal outcomes.

### Printed letters

Addressed correspondence requires a complete address for the selected postal recipient before it enters the print queue. A missing address is recorded as a preparation error. Correct the postal recipient's address and issue the notice again. Generated letters and certification forms embed Noto Sans and use Noto Sans CJK for characters that need it. Before printing, the renderer removes soft hyphens, zero-width spaces, and left-to-right marks from pasted text. When text cannot be rendered faithfully, the failure records an unsupported character as a code point, such as `U+0E2A`. Use the approved manual process.

Template-based letters use the postal recipient's **Large-print letters** preference at the time the letter enters the print queue. The generated PDF and filename retain that format for review and printing.

Check the addresses, select **Generate PDF**, and review the downloaded PDFs before printing. The batch page keeps those letters selected. After printing and placing them in outgoing mail, choose **Confirm placed in outgoing mail** to record both steps. For letters still waiting to go in the mail and for print-only forms, choose **Mark as printed**. Staff can record mail placement later from **Printed, waiting for mail**. Leave out any copies that jammed or did not print. Expand **Recent activity** to see printing, outgoing mail, discarded copies, and cancellations.

Discard any copy marked **Do not mail**. Use **Discard printed copy** if you already recorded the printing, or cancel the pending letter if you did not print it. The print record stays in history. **Needs attention** shows failed or overdue preparation and letters that need follow-up. Close a follow-up once you’ve handled it.

For an income rejection started in paper intake, open the letter receipt to check preparation and find the printable copy. Find the receipt again under Notifications. If the receipt directs you to the approved manual process, select **Record as mailed** after mailing the letter. For letters tied to an application, record manual correspondence in **Admin Notes** and keep the note internal.

The TrueType fonts in `vendor/fonts` are used at render time without network access. Noto Sans Regular and Bold come from the [archived Noto fonts repository](https://github.com/notofonts/noto-fonts/tree/ffebf8c/hinted/ttf/NotoSans). The CJK fonts are complete static instances of the [Noto Sans CJK JP 2.004 variable TrueType font](https://github.com/notofonts/noto-cjk/blob/Sans2.004/Sans/Variable/TTF/NotoSansCJKjp-VF.ttf), built with FontTools 4.60.2 at weights 400 and 700. The upstream SIL Open Font licenses are included alongside the fonts.

Assignment notices (a trainer or evaluator told they hold work, and the constituent told their trainer changed) are written for one person and one assignment operation. Their mailers take `.with(recipient:, assignment:, operation_id:)`, and each assignment row stores the operation that last gave it to its assignee (`assignment_operation_id`). At delivery the mailer checks that the row still carries that operation and that the assignee still holds it and may still take that kind of work (the recipient of a trainer or evaluator notice, the trainer a constituent notice names); otherwise it records an `assignment_superseded` outcome and sends nothing. So two transfers before delivery send only the later notice, and returning work to an earlier recipient does not revive the earlier notice. A recipient or assignment deleted before delivery is recorded the same way instead of failing the job. [Notifier tests](../../test/integration/training_notification_delivery_test.rb) and [evaluator notice tests](../../test/models/evaluation_assignment_notice_test.rb) cover both disciplines.

Notification actors are explicit. A human action names the person who performed it; an automatic expiration names the configured system audit account. The service never substitutes an unrelated administrator or the support contact. If a system actor is missing, expiration fails before changing the voucher.

Expiration notice intents retain their original communication-policy capture and delivery correlation. A crash before dispatch or a failed queue write is retried by the next sweep using that same intent, even though the voucher is already expired. Accepted queued jobs remain owned by the queue. Transport and letter replay checks use the retained identity if an enqueue is repeated. An intentional suppression is terminal; changing communication controls does not authorize replaying the old request. Delivery errors and captures remain on the notification for staff inspection.

Proof-review reminders are administrator-only daily backlog notices. The application query includes attached required proofs awaiting review for three days in an active workflow. The job retains one notification per human administrator and local date, with its original communication-control capture and request identity. A queue retry reuses that identity; a later day may remind again while the work remains open. The system audit account supplies attribution and is excluded from the recipient roster.

Account recovery uses the same operation with `deliver: false` and verifies the returned row before committing its recovery request. `audit: true` sets the notification row's `audited` flag without composing a generic `Event`. Business audit events belong to their workflow owners.

## Adding to this

A new mapped action is three things, not one: a recipient contract, a template, and tests that assert what actually went out. Skipping the first produces a mailer that works for the case it was written against and picks the wrong person for dependent applications.

Reset, verification, and upload links are bearer credentials — anything that stores them durably turns a notification row into a way in. [SecureErrorSanitizer](../../app/services/concerns/secure_error_sanitizer.rb) exists because delivery failures otherwise carry the link into the error message, and `sensitive: true` keeps their SMS out of logs.

`Notification` validation rejects the `temp_password` metadata key on creation and update, including blank or redacted values. The error names the key without including its value. Notification creation fails before delivery is queued; there is no post-delivery password-redaction path.

Recipient, channel, locale, and history are each independently wrong-able, and intentional non-delivery looks identical to broken delivery unless a test distinguishes them. [Notification service tests](../../test/services/notification_service_test.rb), [secure proof-request tests](../../test/services/applications/request_proof_resubmission_test.rb), [delivery locale tests](../../test/services/applications/secure_request_delivery_locale_test.rb), and [webhook tests](../../test/controllers/webhooks/email_events_controller_test.rb) show the shapes.

## Troubleshooting

| Symptom | Check first |
| --- | --- |
| Row exists, no email | Record-only action, `deliver: false`, letter routing, then the mailer map. |
| Proof rejection sent no ordinary email | The secure request and its delivery result; this workflow bypasses ordinary notification delivery. |
| Delivery failed | Delivery status/error metadata, actual route, queued mail job, and provider logs when a message ID exists. |
| Template failed | Template name, format, locale fallback, syntax mode, and declared variables. |

See [proof review](proof_review_process_guide.md), [audit events](audit_event_tracking.md), and the [email system](../infrastructure/email_system.md) for the surrounding workflows.
