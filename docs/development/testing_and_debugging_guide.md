# Testing and Debugging

Minitest for Ruby, Jest for JavaScript, Capybara with Cuprite for the browser.

What follows is the repository-specific part: shared setup that changes behavior, helpers that are easy to pick wrong, and the switches worth knowing when something fails.

```bash
bin/rails test test/models/user_contact_predicates_test.rb
bin/rails test test/models/user_contact_predicates_test.rb -n /real_email/
SYSTEM_TEST_WORKERS=1 bin/rails test test/system/registrations_test.rb
yarn test test/javascript/controllers/document_upload_controller_test.js --runInBand
```

CI runs the full system suite. Locally, browser runs share the test database, so two suites at once will interfere, and browser tests exercise built assets — `yarn build` and `yarn build:css` after frontend changes.

## Shared setup that changes behavior

[`test_helper.rb`](../../test/test_helper.rb) loads factories and support helpers, seeds shared data, configures mail and job adapters, and resets request state between tests. Ordinary tests run in transactions; [`ApplicationSystemTestCase`](../../test/application_system_test_case.rb) truncates instead, which is why adding a cleaning strategy to an individual test causes trouble rather than fixing it.

The [initialization tasks](../infrastructure/setup_and_maintenance.md#baseline-tasks) are for setting up an environment. Tests should use the shared seed and scenario-specific policy records/helpers. Policy defaults are declared once, in `Baseline::Policies`, which the demo seed and the tasks share.

Four pieces of that setup surprise people:

- **The waiting-period rule runs in every test.** An approved application inside `Policy.waiting_period_years` blocks a new one for the same user; build the history a test needs, and set `application_date` to move an application outside the period.
- **[Paper application context](../../test/support/paper_application_context_helpers.rb) relaxes contact validation and defers delivery to paper intake.** It belongs to paper-intake scenarios; used in a portal test it can hide the defect under test. It does not change whether a proof rule runs.
- **Income eligibility needs [`setup_fpl_policies`](../../test/support/fpl_policy_helpers.rb)** — thresholds come from policy rows, not constants.
- **Transaction races need [`ConcurrencyTestHelper`](../../test/support/concurrency_test_helper.rb)**, because a second database connection cannot see uncommitted setup data.

Factories are in [users](../../test/factories/users.rb) and [applications](../../test/factories/applications.rb); traits like `:with_income_proof` attach real fixture files, which matters when the test covers upload, download, rendering, or validation rather than mere attachment presence.

## Sign-in helpers are per base class

Choosing by directory rather than by base class is the usual cause of a session that does not stick.

| Base class | Helper |
| --- | --- |
| `ActionController::TestCase` | `sign_in_for_controller_test(user)` |
| `ActionDispatch::IntegrationTest` | `sign_in_for_integration_test(user)` |
| Model or service needing an actor | `sign_in_for_unit_test(user)` |
| `ApplicationSystemTestCase` | `system_test_sign_in(user)` |

The [request helpers](../../test/support/authentication_test_helper.rb) create a persisted `Session` and install its signed cookie. Requests use the production cookie lookup, expiration, and activity checks; headers, environment variables, and `Current.user` do not sign in an HTTP request. The [browser helper](../../test/support/system_test_authentication.rb) fills the real sign-in form. MFA enrollment stays enforced by default. A business scenario that intentionally excludes enrollment can pass `bypass_mfa_enrollment: true` to either helper; that exception does not bypass an MFA challenge. Tests of sign-in, recovery, or MFA itself drive the real flow with the default enforcement.

## Browser tests

[`ApplicationSystemTestCase`](../../test/application_system_test_case.rb) holds driver configuration and cleanup. Locators favor labels, button text, and scoped sections, falling back to a stable ID or `data-testid` where no semantic locator is unambiguous.

The [browser helpers](../../test/support/system_test_helpers.rb) cover the recurring waits — `wait_for_turbo`, `wait_for_stimulus_controller`, modal open and close. A page going idle doesn't mean the operation worked, so put the wait before the assertion, not in place of it. After a Turbo replacement, an element captured earlier is detached.

`js_errors: true` fails browser tests on uncaught errors and rejected promises; a small hook rethrows Stimulus-reported errors. Runtime errors and missing declared controllers invalidate screenshot sidecars.

Screenshots taken in system tests write a JSON sidecar alongside the image recording whether the capture is usable — a blank page or an `about:blank` URL is flagged with its reasons rather than being saved as apparent evidence.

### Retest the evaluator workflow with a screen reader

Use a test account with two assigned evaluations. Leave one unscheduled and set the other appointment in the past so the tester can submit a report. Use sample data and a test inbox. Record the browser, screen reader and language.

Start on the Evaluations Dashboard. Give the tester these tasks one at a time without naming the controls.

1. Find the person who needs an appointment.
2. Schedule an afternoon appointment. Confirm who it is for and when it will happen.
3. Find the other person’s appointment and start the report.
4. Record a product the person tried, add a recommendation and submit the report.
5. Return to the Evaluations Dashboard.

Repeat the report task as the assigned administrator. Try both provider choices. Select another evaluator, cause a validation error and check that the selection remains editable. Verify the correct names for the evaluator and submitter after saving.

Note what the tester hears and where focus goes. Check whether the headings and links make sense on their own, the time instructions repeat, and the tester can find the confirmation without searching. Ask who can read the working notes and the recommendations. Record any step that required a hint.

## When something fails

Reproduce the single file or test name first; for order-dependent failures, keep the reported seed and rerun the group with `--seed`. `log/test.log` and, for browser failures, the screenshot and saved HTML under `tmp/capybara/` show what the test actually reached — often a different page than assumed. Setup is worth checking before timeouts: the right user, the required policy rows, current assets, the expected frame or modal.

| Switch | Effect |
| --- | --- |
| `bin/test-quiet <file>` | Reduced logging (the default). |
| `bin/test-verbose <file>` | Verbose output. |
| `bin/run-test <file>` | Authentication diagnostics plus failure screenshot/HTML settings. |
| `HEADLESS=false` | Show the Cuprite browser. |
| `SLOWMO=0.5` | Slow Cuprite actions down. |
| `DEBUG_AUTH=true` | Authentication helper diagnostics. |
| `SYSTEM_TEST_WORKERS=1` | One browser worker, for isolating interference. |

```bash
HEADLESS=false SLOWMO=0.5 SYSTEM_TEST_WORKERS=1 bin/run-test test/system/registrations_test.rb
```

`debugger` works in the failing path when the focused test runs in a terminal.

## Where tests live

`test/models` for model rules, `test/services` for workflow state and side effects, `test/controllers` and `test/integration` for access and responses, `test/system` for tasks a person completes in a browser, `test/javascript` for Stimulus controllers. Assertions target the observable result — saved state, response, audit event, queued delivery, visible behavior — and a regression test carries the condition that caused it, including what the unsuccessful attempt left behind.

Related: [proof review](../features/proof_review_process_guide.md) · [service architecture](service_architecture.md) · [test support helpers](../../test/support)

### Trainer keyboard and screen reader check

Run in English and Spanish with an assigned trainer and an administrator viewing another trainer’s session.

1. Use heading navigation on the Training Dashboard. Activate a summary link and verify focus lands on the matching heading. Check the action, participant and session number from the screen reader’s list of links.
2. Schedule training using the keyboard. Check the Eastern time hint, AM/PM choice, invalid-time recovery and focused confirmation. Return to the filtered session list.
3. Activate **Enter training report**. Verify the report heading receives focus and the next controls ask who provided training. Check both choices and tab past the hidden name field when **I did** is selected. Verify read-only staff see a view link.
4. Try a future end time. Use the error summary to correct it. Keep all other values. For iCanConnect, verify start and end labels, duration, eligible devices and travel. Leave business miles blank on a new trip and submit. Switch to a trainer whose terms exclude travel. Verify the mileage error and its link disappear, any unrelated errors remain, and the other trainer’s trips stay private. Change the end date to exclude a checked device and listen for its name.
5. Submit once. Check that focus moves to the confirmation, the applicant sees the shared summary and provider, and staff notes remain private. Verify the completion notification names the person who provided training. Use the return links to revisit the same list and dashboard.
6. Open a cancellation or no-show after scheduling a newer appointment. Check that the historical session links to the open appointment and offers no follow-up form.
