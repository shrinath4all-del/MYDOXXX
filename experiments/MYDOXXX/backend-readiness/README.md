# BFAST back-end readiness

Prepared 27 Nov 2026 for the owner, Codex and the IT team. **Review document
only: nothing described here was deployed, and no Firebase setting was changed.**
It was written from the repository alone; whoever holds Firebase access must
confirm the items marked *not verified*.

Scope: test project `mydoxxx-dev-261102`, named database `mydoxxx-testing`.
The preserved `(default)` database and the other projects stay untouched.

## 1. The short version

- The app (screens and logic) is up to date with the IT team's deliveries
  through 25 Nov on `main`; the 27 Nov delivery is prepared on a branch.
- The **server side has not moved with it.** The repository holds the server
  code as source, but the only package that can be deployed to the test
  project is an older, deliberately switched-off copy.
- So on the private test site, everything that the app does by reading and
  writing the database directly works. Everything that needs a server function
  (notifications, payment, price checks, account deletion, the reset-link time
  limit) does not run.
- Three things block deploying the IT team's server code as it stands. See
  section 3. The first one is a safety issue, not a formality.

## 2. Feature by feature

| Feature | Works in the test room today | Server piece it needs | Where the source is |
|---|---|---|---|
| Agency attendance, join requests, invite codes, "referred by", leave requests, rosters, earnings, hospitals list | Yes: app and database only | None. Needs proper security rules on a live database | `app/lib` |
| Push notifications: calls, appointments, chat, shift and job alerts for care physicians, nurses and technicians, team and duty requests, leave withdrawn | No | 22 functions (database triggers and timed sweeps), plus device push tokens | `app/functions_push` |
| Marking a no-show "absent" after 4 hours; follow-up when a duty is created | No | `markAbsentDuties` (timed), `onDutyCreated` | `app/functions/care_agency.js` |
| Server check of prices and money split | No | `enforceAppointmentPrice`, `enforceVisitFee`, `enforceDutySplit` | `app/functions/pricing.js` |
| Payments, payouts, chat recharge and refunds | No, off by design | 9 Razorpay and wallet functions, Razorpay TEST keys | `app/functions/razorpay*.js`, `chat_recharge.js`, `wallet.js` |
| Account deletion | No; the button is hidden in the test room | `requestAccountDeletion`, `cancelAccountDeletion`, `purgeDeletedAccounts` | `app/functions/delete_account.js` |
| 15-minute limit on password-reset links | No; Firebase's own expiry still applies | `passwordReset` | `app/functions/password_reset.js` |
| Verify-your-email and password emails | No; real emails are blocked in the test build, and the test room has no sign-up or normal login | Firebase Auth email sending and a live page for the links | `app/lib/services/auth_service.dart` |
| Test-room sign-in (the 36 synthetic accounts) | Yes | The role-token broker, recorded as deployed in `CLOUD-TEST-ROOM-HANDOFF.md` | `cloud-test-room-broker` |

Why the missing price check matters: until the three `enforce…` functions run,
the amounts and the doctor / agency / app split are whatever the app wrote.
Nothing on the server confirms them. That is acceptable for a synthetic test
room and not for real money.

## 3. Three blockers before the IT server code can be deployed here

### 3.1 It targets the wrong database (safety)

All 13 server files in `app/functions` and `app/functions_push` open the
**default** database (`admin.firestore()`), and their database triggers listen
on the default database. None mentions `mydoxxx-testing`.

In the test project the default database is the preserved copy that must not
be modified. Deployed as written, these functions would read and write that
copy and would ignore the test database the app actually uses.

Before any deployment to this project, every database handle and every trigger
has to be pointed at `mydoxxx-testing`, with a test that fails if one is missed.
The alternative is to deploy them only in a project whose default database is
the intended one.

### 3.2 The deployable package is out of date

`experiments/MYDOXXX/backend` is the only package wired for deployment to the
test project. It holds the 36 recovered handlers from an earlier snapshot.
Compared with the IT team's current source:

| File | State |
|---|---|
| `care_agency.js`, `pricing.js`, `razorpay.js`, `razorpay_route.js` | Different (roughly 200 to 900 changed lines each) |
| `care_physician.js`, `nurse_staffing.js` | Different (about 1,270 changed lines each) |
| `technician_staffing.js` | Different (2 lines) |
| `chat_recharge.js`, `wallet.js`, `notifications.js` | Same |
| `delete_account.js`, `password_reset.js`, `care_duty_pricing.js` | Missing from the package |

The 27 Nov delivery changes `care_physician.js` and `nurse_staffing.js` again
(the "leave withdrawn" notification).

### 3.3 It is deliberately switched off

Per `backend/README.md`: recovery mode is on, the 23 event handlers do nothing,
and the callable and timed functions are staged as private endpoints so nothing
is exposed or scheduled. The Razorpay secrets hold disabled placeholders. Do not
simply turn recovery mode off; activation is meant to be staged and reviewed.

## 4. Firebase settings

| Area | State in the repository | To confirm in Firebase (*not verified*) |
|---|---|---|
| Security rules, test database | One rule: the 36 synthetic accounts may read and write everything in `mydoxxx-testing` (`cloud-test-room-rules`). No change needed for the test room | That the deployed rules match this file |
| Security rules, live database | **None on file.** No IT delivery has contained a rules file | Ask the IT team for the rules they run today |
| New data that live rules must cover | `referrals`, `referrers`, `password_resets`, join-request fields in `agency_doctors`, session fields on `users` | See the draft for the first two in `referral-data.rules.draft` |
| Who is the admin | The app decides by an email address written in `auth_service.dart`. That is a screen-level check, not protection | Live rules must decide it on the server (for example a custom claim) |
| Indexes | 4 on file (`duties` ×3, `agency_doctors` ×1), unchanged in the last four IT deliveries. A scan of the app's queries found one that needs a composite index (duties of an agency in a date range) and it is covered. The scan is approximate | That these indexes exist on `mydoxxx-testing`. If not, agency screens show a "requires an index" error |
| Sign-in settings | Not in the repository | Email/password enabled, email templates, authorised domains |
| Link target | Verify-email and reset links return to `https://mydoxxx-dev-261102.web.app`. The test room is hosted on Netlify | Whether anything is published at that address. If not, the links lead nowhere |
| File storage | `backend/storage.rules` denies everything | Whether document uploads work in the test room |
| Push | The app saves device tokens on `users` | Web push key and that tokens are being saved |
| Secrets | `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET` expected, placeholders only | Never put values in the repository or in chat |

## 5. Suggested order of work

Each step is its own reviewed change. Steps that touch Firebase need the
owner's explicit go-ahead each time.

1. **Decide the target.** Bring the server to life in the test project against
   `mydoxxx-testing`, or leave the server to the IT team's own project and keep
   the test room database-only.
2. **Ask the IT team** for: the security rules they run, the list of functions
   they have deployed, and whether verification and reset emails are set up.
3. **Code only, no deployment:** bring the backend package up to the current
   function source, add the three missing files, point every handle and trigger
   at `mydoxxx-testing`, and add a test that proves none still uses the default
   database.
4. **Rules for the referral data:** review the draft, test it in the Firebase
   emulator, then deploy with the rest of the live rules.
5. **Switch on in stages**, lowest risk first: notifications, then the price
   checks, then account deletion, and payments last with Razorpay TEST keys.
   After each stage, run the multi-role checks in the test room.

## 6. What could not be checked from the repository

- What is actually deployed in Firebase: functions, rules, indexes, sign-in
  settings, storage.
- Anything in the IT team's original project.
- The draft rules have not been run in an emulator.
