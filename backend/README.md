# StudyBuddy API

Next.js 16 (App Router route handlers) / Node 20.9+ / PostgreSQL (Neon). Deployed to Vercel. Accounts, email verification, password reset, and per-user storage for
everything the Flutter app keeps (library, chats, flashcards, quiz attempts, saved quizzes, classes, lesson plans, exams).

## Setup

```bash
cd backend
npm install
cp .env.example .env     # then fill in DATABASE_URL and JWT_SECRET
npm run migrate          # creates tables (idempotent, safe to re-run)
npm run dev              # http://localhost:4000
npm run build && npm start   # production build, http://localhost:4000
npm test                 # integration tests against TEST_DATABASE_URL (refuses a remote DATABASE_URL)
```

| Variable | Purpose |
| --- | --- |
| `DATABASE_URL` | Postgres connection string (Neon pooled URL works). |
| `JWT_SECRET` | 32+ random chars; signs access tokens. |
| `CORS_ORIGINS` | Comma-separated web origins, or `*`. Lock this down in production. |
| `SMTP_*`, `MAIL_FROM` | Optional. Without SMTP, codes are logged and returned as `devCode` (never in production — production without SMTP answers 503 `mail_unavailable` before saving anything; a failed send discards the code, 502 `mail_failed`). Register/forgot repeated within the 30 s resend cooldown keep the code already sent (`alreadySent: true`) instead of 429. |
| `NODE_ENV` | `production` disables `devCode` and requires SMTP. |

`.env` is gitignored. Never commit it.

## Auth model

- Access token: JWT, 1 h. Refresh token: opaque, hashed at rest, rotated on every use, 60 days.
- Passwords: bcrypt (cost 11). OTPs: 6 digits, HMAC-hashed, 10 min, 5 attempts, 30 s resend cooldown.
- Password reset: verify code → short-lived single-use reset token → new password (revokes all refresh tokens).
- `/api/auth/*` is rate-limited (60 / 15 min per IP).

## Authorization

- **Roles.** `student` or `teacher`, chosen at sign-up and locked (`PATCH /api/me` with another role → 403 `role_locked`).
  The role is read from the DB on every request. Classes, lessons and exams are teacher-only; `/api/enrollments*` is
  student-only; other roles get 403 `forbidden`. `GET /api/bootstrap` returns `[]` for collections the role can't use.
- **Sessions.** One row per device in `refresh_tokens` (`session_id`); the access JWT carries `sid` and `authenticate()`
  (in `src/lib/security.js`, called by `route()`) re-checks the session on every request, so revoking a device or deleting the account is instant (401 `session_revoked`).
  Max 10 devices. `GET /api/me/sessions`, `DELETE /api/me/sessions/:id`, `POST /api/me/sessions/revoke-others`.
  Changing the password signs out every other device.
- **Lockout.** 8 wrong passwords → 15 min lock (429 `account_locked`), cleared by a successful login or password reset.
- **Ownership.** Every query is scoped to the caller; other accounts' ids behave as 404.
- **Class enrolment.** Each class gets a server-issued 8-character join code (read-only for clients). Students:
  `POST /api/enrollments {code}` (case and dashes ignored), `GET /api/enrollments`, `DELETE /api/enrollments/:code`.
  Teachers (own classes only): `GET /api/classes/:id/members`, `DELETE /api/classes/:id/members/:studentId`,
  `POST /api/classes/:id/regenerate-code` (old code stops working, members stay).

## Endpoints

Auth (no token): `POST /api/auth/register | verify-email | resend | login | google | forgot | verify-reset | reset | refresh | logout`

Account (Bearer token): `GET/PATCH/DELETE /api/me`, `POST /api/me/password`, `GET /api/bootstrap` (everything in one call).

Data (Bearer token), each scoped to the signed-in user:
`/api/notifications`, `/api/docs`, `/api/chat`, `/api/flashcards`, `/api/attempts`, `/api/quizzes`,
`/api/schedule`, `/api/classes`, `/api/lessons`, `/api/exams` — all support `GET /`, `PUT /:id` (create or update; ids are chosen by the
client), `DELETE /:id`. Extras: `DELETE /api/chat?docId=`, `POST /api/notifications/read-all`; deleting a doc removes its chat. A doc carries its extracted `content` (max 12,000 chars) and the library is capped per plan (`maxLibraryDocs`; the 11th free item gets 402 `plan_limit`, existing items stay editable).

`/api/schedule` stores the student's study calendar (`study_sessions` table): subject, date/time in local wall clock, recurring rules (none/daily/weekly/monthly), reminder lead, and per-occurrence overrides (completed/skipped/rescheduled). Student accounts only.

Account custom AI (admin only): `GET/PUT/DELETE /api/me/custom-ai`, `POST /api/me/custom-ai/test`. Only the authorized admin (an account listed in `CUSTOM_AI_EMAILS` or an active admin in the `admins` table) can view or change this. The API key is stored encrypted (AES-256-GCM) and is never sent back. When configured, `/api/ai/chat` transparently routes the admin's requests to their own model. Regular users receive 403 `forbidden`.

## Built-in AI

`POST /api/ai/chat` (Bearer) forwards `{ messages, temperature?, json? }` to an OpenAI-compatible provider and returns its
completion; `GET /api/ai/status` → `{ available }`. The provider key stays on the server, and the model and `max_tokens`
are chosen by the server. Only text and inline PNG/JPEG/WebP images are accepted (this route alone takes 20 MB bodies, for
scanned photos; **Vercel itself rejects request bodies over 4.5 MB**, so on Vercel large scans fail with 413 until the app downsizes
photos). Per-user burst limit `AI_RATE_PER_MINUTE` (default 20, fixed window stored in Postgres so it holds across serverless
instances), plus the per-plan daily quota. Env: `AI_API_KEY` (required, else 503 `ai_unavailable`), `AI_BASE_URL`
(default Gemini's OpenAI-compatible endpoint), `AI_MODEL` (default `gemini-2.5-flash`). Tests: `test/ai.test.js`.

## Sign in with Google

`POST /api/auth/google {idToken, role?}` — the app gets a Google **ID token** and the server verifies it
(`google-auth-library`, audience must be one of `GOOGLE_CLIENT_IDS`; the email must be `email_verified`). Responds like `login`.

- Known Google account → signed in.
- Verified email matches an existing account → Google is **linked** to it and they're signed in. If that account's email was never verified,
  its password is cleared on linking (so whoever registered the address first can't keep a way in).
- New address → 409 `role_required` (body also carries `email`, `name`); the app asks student/teacher and calls again with `role`.
- Address already linked to a different Google account → 409 `google_conflict`. No client ids configured → 503 `google_not_configured`.
- Google-only accounts have `password_hash` NULL: `POST /api/me/password` → 400 `no_password` (they add one via forgot-password);
  `DELETE /api/me` takes `{confirmEmail}` (their account email) instead of `{password}`. `publicUser` exposes `hasPassword` / `googleLinked`.
- Tests: `backend/test/google.test.js` (fake verifier, no network).

Setup (Google Cloud Console → APIs & Services → Credentials):

1. **Web client** — authorized JavaScript origins: every origin the web app is served from (e.g. `http://localhost:8099`). Its client id goes in
   `GOOGLE_CLIENT_IDS` (comma-separated) **and** `--dart-define=GOOGLE_CLIENT_ID=<id>`. It is also the `serverClientId` on Android/iOS, so the token audience is the same everywhere.
2. **iOS client** — bundle id `com.studybuddy.studybuddy`. Pass `--dart-define=GOOGLE_IOS_CLIENT_ID=<id>`, and add its reversed id
   (`com.googleusercontent.apps.…`) as a URL scheme in `ios/Runner/Info.plist`.
3. **Android client** — package `com.studybuddy.studybuddy` plus the SHA-1 of the signing key (debug and release). No id is passed to the app.

Without `GOOGLE_CLIENT_ID` the button tells the user Google sign-in isn't available in this build; email sign-in keeps working.

**It needs to be set in three places** (missing any one gives "isn't available yet" or `google_not_configured`):

| Where | What |
| --- | --- |
| Backend (Vercel project `klyro-app`, Production env) | `GOOGLE_CLIENT_IDS=<web id>[,<ios id>]`, then redeploy |
| Web build (Vercel project `klyro-web`, env) | `GOOGLE_CLIENT_ID=<web id>` (read by `frontend/vercel-build.sh`; the project is not git-connected, so deploy it) |
| Android / iOS build | `--dart-define-from-file=env/prod.json` (copy `frontend/env/example.json`; git-ignored) |

- Web: add **every** origin the app is served from (the Vercel `klyro-web` URL, any custom domain, `http://localhost:8099`) as an *Authorized JavaScript origin*. No redirect URI is needed (ID-token flow).
- Android: the OAuth client is matched by package + **SHA-1**. Register the SHA-1 of every key you sign with. Debug key on this machine:
  `9E:02:81:7E:55:31:EB:B9:C7:68:AF:93:9A:C7:89:B8:EF:5E:18:1E`. Release builds use the debug key until `android/key.properties`
  exists (storeFile / storePassword / keyAlias / keyPassword); once you sign with your own key (or Play App Signing), add that SHA-1 as well.
  The web client id is passed as `serverClientId`, so the server accepts the token.
- iOS: copy `ios/Flutter/Google.xcconfig.example` to `Google.xcconfig` and set `GOOGLE_REVERSED_CLIENT_ID` (the iOS client id reversed). `Info.plist`
  registers it as the URL scheme Google returns to. Also pass `GOOGLE_IOS_CLIENT_ID` in the dart-define file.
- OAuth consent screen in *Testing* mode only lets listed test users sign in; publish it for everyone else.

## Sign in with Apple

`POST /api/auth/apple {identityToken, nonce, name?, role?}` — the app (iOS / macOS only) gets an Apple **identity token** (RS256 JWT) and the
server verifies it against Apple's published keys (`appleid.apple.com/auth/keys`, cached an hour, refetched when Apple rotates): issuer, expiry,
audience (`APPLE_SIGNIN_AUDIENCES`, default `APPLE_BUNDLE_ID`) and the **nonce** (the app sends a random string and Apple echoes its SHA-256 in the
token, so a captured token can't be replayed). Responds like `login`; the flow mirrors Google: known Apple id → signed in (works even when Apple
omits the email on later sign-ins); verified email matches an account → linked; new address → 409 `role_required` then call again with `role`.

- `name` is only provided by Apple on the very first authorisation, so the app forwards it. The email can be a private-relay address.
- 401 `apple_invalid_token` / `apple_unverified`; email already linked to another Apple id → 409 `apple_conflict`.
- Setup: enable the **Sign in with Apple** capability for the App ID in the developer portal; the app ships `ios/Runner/Runner.entitlements`.
- Not implemented: revoking the Apple token when an account is deleted (needs a .p8 client secret and Apple's `/auth/revoke`).
- Tests: `backend/test/apple-signin.test.js` (locally generated key pair stands in for Apple's).

## Profile pictures

- `PUT /api/me/avatar` — raw body (`application/octet-stream`), max 1 MB. The type is decided from the bytes
  (PNG/JPEG/WebP magic numbers); the client's `Content-Type` is ignored. Returns `{ avatarUpdatedAt }`.
- `GET /api/me/avatar` — your own picture (404 when you have none). The app loads it on every sign-in / launch; this
  route was lost in the Express → Next.js move, which is why photos vanished after a restart.
- `DELETE /api/me/avatar` — removes it.
- `GET /api/avatars/:userId` — the image. Only the owner, or someone who shares a class with them (teacher ↔ enrolled
  student), can fetch it; everyone else gets 404. Served `private, no-cache` + `nosniff`, with an `ETag` (the version)
  so `If-None-Match` revalidation returns 304.
- Bytes live in `user_avatars` (cascade-deleted with the account); `users.avatar_updated_at` is the version and is
  returned by `/api/me`, `/api/bootstrap` and class member lists so clients know when to refetch.

## Subscriptions (Free / Starter / Pro)

**Names vs ids:** the plan ids stay `pro` and `max` (Apple/Stripe product ids, subscription rows, the trial plan); only the display names changed: `pro` is shown as **Starter** and `max` as **Pro**. `npm run migrate` renames the stored override in `app_settings` too.

Plans, limits and prices live in `src/lib/plans.json` (single source; the Flutter `plan_catalog.dart` mirrors it and a test
fails if they drift). Entitlement is computed on the server from timestamps (`src/lib/subscriptions.js`), never trusted from
the client. Statuses: `free`, `trial`, `active`, `cancelled` (access until period end), `grace`, `billing_retry`,
`expired`, `revoked`.

- **Free trial.** 3 days of Starter, once per person, no card. Eligibility is keyed by an HMAC of the normalised email
  (`trial_claims`), so deleting and re-registering the account does not give a second trial. Setting the trial plan to
  **Free** (Plans › Edit trial) turns the trial off: nobody is eligible, `POST /trial` answers 409, trials already running
  give Free limits and admins can't extend them.
- **Purchases.** StoreKit 2 signed transactions (JWS) are verified with `@apple/app-store-server-library`
  (`SignedDataVerifier`, Apple root certificates in `certs/apple/`). A purchase is bound to the account through
  `appAccountToken`; one belonging to another account is refused (409 `purchase_belongs_to_another_account`).
- **Webhook.** App Store Server Notifications V2 at `POST /api/apple/notifications` (set this URL for both Sandbox and
  Production in App Store Connect). Handles renewals, cancellations, grace period, billing retry, expiry, refunds and
  plan changes.
- **Quota.** `POST /api/subscription/usage/reserve` checks the plan (questions, difficulty, files, sizes, regenerate) and
  counts one AI quiz for the calendar month; `/usage/:id/release` gives it back when generation fails. Saved quizzes are
  capped on `PUT /api/quizzes/:id`. 402 `plan_limit` / `quota_exceeded` on refusal.

Endpoints (Bearer token): `GET /api/subscription`, `POST /trial`, `POST /trial/cancel`, `POST /apple/verify`,
`POST /apple/restore`, `POST /usage/reserve`, `POST /usage/:id/release` (all under `/api/subscription`).
`GET /api/bootstrap` also returns the current state.

| Variable | Purpose |
| --- | --- |
| `APPLE_BUNDLE_ID` | App bundle id (default `com.studybuddy.studybuddy`); transactions for other apps are rejected. |
| `APPLE_APP_ID` | Numeric App Store id. Required to accept Production transactions. |
| `APPLE_ENVIRONMENTS` | `Sandbox`, `Production` or both (default `Sandbox`; `Production,Sandbox` when `NODE_ENV=production`). |
| `APPLE_ROOT_CERTS_DIR` | Override for the bundled Apple root certificates. |
| `APPLE_ONLINE_CHECKS` | `true` enables OCSP revocation checks (default on in production). |

App Store Connect setup: subscription group `studybuddy_premium` with auto-renewable products — monthly
`com.studybuddy.studybuddy.pro.monthly` ($2.99–3 tier) and `com.studybuddy.studybuddy.max.monthly` ($4.99–5 tier), yearly
`com.studybuddy.studybuddy.pro.yearly` ($29.99–30 tier) and `com.studybuddy.studybuddy.max.yearly` ($49.99–50 tier). Rank within the
group, highest first: Pro yearly, Pro monthly, Starter yearly, Starter monthly. Each plan has a monthly and a yearly product id in
`plans.json` (`productId` / `productIdYearly`, `priceUsdMonthly` / `priceUsdYearly`); both grant the same limits, and
`subscription.billing` (`monthly` | `yearly`) in the API tells the client which one the user is on. The admin dashboard counts a
yearly subscriber as a twelfth of the yearly price in monthly revenue. Do **not** configure an Apple introductory offer: the 3-day trial is server-side.

### Card payments (Stripe) — web and non-iOS

Inside the iPhone app the App Store is the only way to pay (App Store rules). Everywhere else (web, desktop) people pay by card
through **Stripe Checkout**; the same `subscriptions` row holds the result, with `provider = 'stripe'` (the Stripe subscription id
is stored in `original_transaction_id`, plus `stripe_customer_id`). Code: `src/lib/stripe.js` (client), `src/lib/stripeBilling.js`
(everything else), routes in `src/app/api/subscription/**` and `src/app/api/stripe/webhook`. Without `STRIPE_SECRET_KEY` it reports itself unavailable
(`payments.stripe: false` in `GET /api/subscription`) and the app keeps showing "Subscribe on iPhone".

- Prices need no dashboard setup: the server creates a Stripe Price per plan + period on first use, keyed by `lookup_key` = our product
  id (`com.studybuddy.studybuddy.pro.monthly`, …) from `plans.json`. Change a price in `plans.json` and a new Stripe Price is created.
- Flow: `POST /api/subscription/stripe/checkout {plan, billing, returnUrl?}` → `{url, sessionId}` (send the browser to `url`), or, for
  someone already paying by card, the plan is switched in place with proration and the new state returned (`updated: true`).
  After paying, the app calls `POST /stripe/confirm {sessionId}`, which re-reads the subscription from Stripe — nothing is trusted
  from the client. The webhook does the same, so a plan unlocks even if the person never comes back.
- Subscribing during the 3-day trial charges immediately and replaces the trial. A person already covered another way (App Store, a
  support grant) gets 409 `subscribed_elsewhere`; a second checkout paid in parallel is cancelled automatically (refund it by hand in
  the dashboard).
- `POST /stripe/cancel` / `/resume` toggle `cancel_at_period_end` (access continues to the end of the paid period), `POST /stripe/portal`
  returns the Stripe billing portal (card, invoices). Failed renewals keep access for 3 days (`grace`), then drop to Free.
- `returnUrl` must be on one of `CORS_ORIGINS`; otherwise Stripe returns to `GET /billing/return` on the API host (a plain "you can close
  this tab" page — used by mobile apps).
- Account deletion cancels the Stripe subscription.

| Variable | Purpose |
| --- | --- |
| `STRIPE_SECRET_KEY` | `sk_test_…` / `sk_live_…`. Leave empty to switch card payments off. |
| `STRIPE_WEBHOOK_SECRET` | Signing secret (`whsec_…`) of the webhook endpoint below. Without it webhooks are rejected (confirm-on-return still works). |

Stripe dashboard setup: (1) Developers → Webhooks → add endpoint `https://<host>/api/stripe/webhook` with events
`checkout.session.completed`, `customer.subscription.created`, `customer.subscription.updated`, `customer.subscription.deleted`,
`invoice.paid`, `invoice.payment_failed`; copy its signing secret. (2) Settings → Billing → Customer portal: save the configuration once
(and allow payment-method updates and invoice history). Local testing: `stripe listen --forward-to localhost:4000/api/stripe/webhook`.
Tests (`test/stripe.test.js`) use an in-memory Stripe with real webhook signatures; nothing there proves Stripe's own behaviour, so run a
test-mode purchase (card `4242 4242 4242 4242`) before going live.

## Admin panel

A separate web panel for running the app: users, plans, AI usage, announcements and an audit log. It is served by this same
project at `/admin` (static files in `public/admin`, no build step) and talks to `/api/admin/*`.

```bash
npm run migrate                                     # adds admins, admin_audit_log, admin_announcements, users.suspended_*/ai_blocked
npm run admin:create -- --email you@example.com --name "Your Name"   # prompts for a password (or set ADMIN_PASSWORD)
npm run dev                                         # open http://localhost:4000/admin
```

`npm run admin:create -- --email … --disable` turns an admin off. Admins are created only from the command line; there is no sign-up.
Set `ADMIN_PANEL=false` to remove `/admin` and `/api/admin` entirely (for example on a public replica).

**What it can do**
- **Overview**: totals, new accounts and AI usage per day, plan split, accounts needing attention, recent admin activity.
- **Users**: search plus a Filters panel (role, plan, status, sign-in method, joined, last active; applied filters show as removable chips;
  `GET /users?q=&role=&plan=&status=&signin=&joined=&active=&sort=`), detail page, suspend/reinstate (revokes sessions, blocks sign-in with 403 `account_suspended`), sign a
  device or every device out, unlock a locked login, delete (typed email), change plan (Free/Starter/Pro, with a length or no end date), start/extend/reset a trial.
  The list page has four headline tiles (`GET /users/summary`: total, active, unverified, Pro; clicking one filters the table), quick pills, row
  checkboxes, a "⋯" menu per row and a **User Details** side panel (click a row: change plan, reset password, suspend/reinstate, last audit entries).
  **Export CSV** (`GET /users/export?<list filters>&ids=a,b`, max 5000 rows, formula-safe, audited as `users.export`) downloads the filtered or selected rows.
  **Invite user** (`POST /users/invite {email, role}`, 30/hour per admin, 409 `email_taken`) emails an invitation but creates no account; without SMTP it is only logged
  (`delivered: false`). **Reset password** (`POST /users/:id/send-reset`, 409 `email_unverified`) sends the normal reset code to the user; audited as `user.invite` / `user.send_reset`.
- **Usage**: students and teachers separately — active today/7/30 days, a daily "people opening the app" chart, and a per-person table
  (days active, AI quizzes/chat/tokens, content made, last active) with a Filters panel (plan, sign-in method, opened the app in the range or not).
  `GET /usage/overview?days=`, `GET /usage/users?role=&days=&plan=&signin=&activity=&sort=&q=&page=`.
  Four sparkline cards (active today, active in 7 days, tests/quizzes or exams/lesson plans, AI activity) compare with the previous period of the same length
  (`series` in the overview covers twice the range; a % badge only shows once the earlier period has data), next to an Activity Breakdown bar.
  **Export report** downloads the filtered per-person table as CSV (`GET /usage/export`, same filters, up to 5000 rows, audited as `usage.export`).
  Activity comes from `user_activity` (one row per user per UTC day), written from `requireAuth` at most once per 5 minutes per user, so
  history starts from the day this shipped.
- **AI usage**: per-user usage, block AI (403 `ai_blocked`), reset the monthly quiz quota. Only quiz generations count toward the quota; chat is logged for stats.
  Also shows the provider in use and its health, tokens, response time, failed requests, a by-model table and a recent-requests list (`GET /ai/overview`, `/ai/calls`).
- **AI settings**: provider preset, model, base URL, API key, on/off, requests per minute, max answer tokens and timeout
  (`GET/PUT/DELETE /settings/ai`, `POST /settings/ai/test`). `.env` stays the default; whatever is saved here overrides it per field
  (stored in `app_settings`, key `ai`) and "Reset to server defaults" removes the overrides. The key is encrypted with AES-256-GCM using
  `SETTINGS_ENCRYPTION_KEY` (falls back to `JWT_SECRET`, so set it explicitly: rotating `JWT_SECRET` otherwise makes the saved key
  unreadable and the panel asks for it again). The key is never returned or written to the audit log. Each server instance caches
  settings for 15 s. `AI_MAX_OUTPUT_TOKENS` and `AI_TIMEOUT_SECONDS` are the `.env` defaults for the limits.
- **Subscriptions**: current/paid/trials/lapsed lists and the billing event feed, with a Filters panel (plan, source App Store / admin grant / trial,
  renewal, ends within 7/30 days; `GET /subscriptions?state=&plan=&source=&renewal=&ends=&q=&page=`) and a Change plan button per row
  (`POST /users/:id/subscription/set` `{plan, days? | forever?, note?}`). Someone paying through the App Store gets 409 `has_subscription`:
  Apple owns that plan. Plan limits themselves live in `src/lib/plans.json`, not in the panel. Billing stays in the App Store.
- **Announcements**: in-app notification to everyone, a role, a plan group or one person (verified, non-suspended accounts only). Shows the reach before sending.
- **Audit log**: every change an admin makes, with who, whom, details and IP.

**Security model**
- Admins live in their own `admins` table, never mixed with app accounts. The token is `{typ:'admin', tv}` (HS256, 8 h), and
  `authenticateAdmin` re-reads the admin row on every request, so disabling an admin or changing a password takes effect at once.
  Sign-out and password change bump `token_version`, which invalidates every other browser.
- Login is rate limited (20 per 15 min) and 5 failed attempts lock that admin for 15 minutes.
- The browser keeps the token in `sessionStorage` (cleared when the tab closes). All data is rendered with `textContent`; the CSP stays strict.
- An admin-granted plan is stored with `environment='admin'`, `auto_renew=false`.
- Not built yet: 2FA, an IP allowlist, managing admins from the UI, a retention policy for chat rows in `ai_usage_events`.

Tests: `npm test` includes `test/admin.test.js`. Tests preload `test/setup.mjs` (blanks `SMTP_HOST` so no real mail is sent); to run one
file use `node --env-file=.env --import ./test/setup.mjs --test test/<file>`. The admin tests briefly write a test provider into `app_settings` and restore it.

## Running the app against it

```bash
flutter run                                        # Android emulator → http://10.0.2.2:4000, others → localhost:4000
flutter run --dart-define=API_BASE_URL=https://api.example.com
```

## Deploying on Vercel

1. Import the GitHub repository in Vercel, set **Root Directory** to `backend` (framework preset: Next.js; `vercel.json` is already there).
2. Add the environment variables from `.env.example` for **Production** (at least `DATABASE_URL`, `JWT_SECRET`, `CORS_ORIGINS`, SMTP_*, `AI_API_KEY`; `GOOGLE_CLIENT_IDS`, `APPLE_*`, `STRIPE_*`, `SETTINGS_ENCRYPTION_KEY`, `LEGAL_*` as you use them). Never commit `.env`.
3. Run `npm run migrate` once against the production database (it is idempotent; this release adds the `rate_limits` table) and create an admin with `npm run admin:create`.
4. Point the Apple notification URL and the Stripe webhook at `https://<host>/api/apple/notifications` and `https://<host>/api/stripe/webhook`.
5. Check it: `npm run verify:live -- --url https://<host>` or open `/health`.

Serverless notes: there is no shared memory between instances, so every limit (auth, join, AI burst, crash reports) is counted in
Postgres (`rate_limits`); the plan catalogue refreshes from the database about every 20 s. Vercel caps request bodies at 4.5 MB.

## Before production

HTTPS, a real SMTP provider (production never returns one-time codes in responses, so without SMTP nobody can verify an email),
explicit `CORS_ORIGINS`, rotate any credentials that were shared in chat, and store tokens in the platform keychain
(`flutter_secure_storage`) instead of SharedPreferences.

## Scanned pages

The Add material › Scan flow keeps the pictures with the library item (signed-in accounts only; the offline demo keeps nothing).
- `PUT /api/docs/:id/scans/:page` — raw body, one page (1–20), max 2 MB. The type comes from the bytes (PNG/JPEG/WebP). 404 when the
  item does not exist, 413 `too_large`, 400 `invalid_image` / `invalid_page`.
- `GET /api/docs/:id/scans` — `{ pages: [{ page, contentType, size }] }`; `GET /api/docs/:id/scans/:page` — the image (owner only).
- `DELETE /api/docs/:id/scans` — drops the pictures (the item and its text stay). They are also deleted with the item or the account.
- Table `doc_scans`; the extracted text is the item's `content` (12,000 chars) and the quiz is saved by the quiz results screen.
- Tests: `backend/test/doc-scans.test.js`.
