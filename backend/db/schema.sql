-- StudyBuddy schema. Idempotent: safe to run on every deploy.
-- Client-generated string ids are unique per user, so every table is keyed on (user_id, id).

CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE IF NOT EXISTS users (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email          text NOT NULL,
  password_hash  text NOT NULL,
  name           text NOT NULL,
  role           text NOT NULL DEFAULT 'student' CHECK (role IN ('student','teacher')),
  affiliation    text NOT NULL DEFAULT '',
  institution    text NOT NULL DEFAULT '',
  subjects       jsonb NOT NULL DEFAULT '[]',
  study_goal     text NOT NULL DEFAULT '',
  settings       jsonb NOT NULL DEFAULT '{}',
  email_verified boolean NOT NULL DEFAULT false,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS users_email_lower_idx ON users (lower(email));

CREATE TABLE IF NOT EXISTS otp_codes (
  id          bigserial PRIMARY KEY,
  user_id     uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  purpose     text NOT NULL CHECK (purpose IN ('verify_email','reset_password')),
  code_hash   text NOT NULL,
  attempts    int NOT NULL DEFAULT 0,
  expires_at  timestamptz NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS otp_codes_lookup_idx ON otp_codes (user_id, purpose);

CREATE TABLE IF NOT EXISTS refresh_tokens (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  token_hash  text NOT NULL UNIQUE,
  expires_at  timestamptz NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS refresh_tokens_user_idx ON refresh_tokens (user_id);

CREATE TABLE IF NOT EXISTS notifications (
  user_id     uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id          text NOT NULL,
  title       text NOT NULL,
  body        text NOT NULL DEFAULT '',
  read        boolean NOT NULL DEFAULT false,
  created_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, id)
);

CREATE TABLE IF NOT EXISTS library_docs (
  user_id     uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id          text NOT NULL,
  title       text NOT NULL,
  subject     text NOT NULL DEFAULT '',
  pages       int NOT NULL DEFAULT 0,
  kind        text NOT NULL DEFAULT 'pdf' CHECK (kind IN ('pdf','image','note','link')),
  summary     text NOT NULL DEFAULT '',
  topics      jsonb NOT NULL DEFAULT '[]',
  created_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, id)
);

-- doc_id of the empty string is the general conversation (not tied to a document).
CREATE TABLE IF NOT EXISTS chat_messages (
  user_id     uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id          text NOT NULL,
  doc_id      text NOT NULL DEFAULT '',
  from_user   boolean NOT NULL,
  body        text NOT NULL DEFAULT '',
  source      text CHECK (source IN ('notes','general','notFound')),
  citations   jsonb NOT NULL DEFAULT '[]',
  created_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, id)
);
CREATE INDEX IF NOT EXISTS chat_messages_doc_idx ON chat_messages (user_id, doc_id, created_at);

CREATE TABLE IF NOT EXISTS flashcards (
  user_id     uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id          text NOT NULL,
  front       text NOT NULL,
  back        text NOT NULL,
  source      text NOT NULL DEFAULT '',
  mastered    boolean NOT NULL DEFAULT false,
  created_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, id)
);

CREATE TABLE IF NOT EXISTS quiz_attempts (
  user_id          uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id               text NOT NULL,
  title            text NOT NULL,
  kind             text NOT NULL DEFAULT 'practice' CHECK (kind IN ('practice','test')),
  questions        jsonb NOT NULL DEFAULT '[]',
  answers          jsonb NOT NULL DEFAULT '[]',
  duration_seconds int NOT NULL DEFAULT 0,
  created_at       timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, id)
);
CREATE INDEX IF NOT EXISTS quiz_attempts_recent_idx ON quiz_attempts (user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS saved_quizzes (
  user_id       uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id            text NOT NULL,
  title         text NOT NULL,
  difficulty    int NOT NULL DEFAULT 2 CHECK (difficulty BETWEEN 1 AND 3),
  source_names  jsonb NOT NULL DEFAULT '[]',
  questions     jsonb NOT NULL DEFAULT '[]',
  source_text   text NOT NULL DEFAULT '',
  last_answers  jsonb,
  attempts      int NOT NULL DEFAULT 0,
  best_percent  int NOT NULL DEFAULT 0,
  created_at    timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, id)
);

CREATE TABLE IF NOT EXISTS classes (
  user_id     uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id          text NOT NULL,
  name        text NOT NULL,
  subject     text NOT NULL DEFAULT '',
  section     text NOT NULL DEFAULT '',
  room        text NOT NULL DEFAULT '',
  schedule    text NOT NULL DEFAULT '',
  students    jsonb NOT NULL DEFAULT '[]',
  created_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, id)
);

CREATE TABLE IF NOT EXISTS lesson_plans (
  user_id           uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id                text NOT NULL,
  class_id          text,
  title             text NOT NULL,
  subject           text NOT NULL DEFAULT '',
  grade             text NOT NULL DEFAULT '',
  duration_minutes  int NOT NULL DEFAULT 45,
  objectives        jsonb NOT NULL DEFAULT '[]',
  sections          jsonb NOT NULL DEFAULT '[]',
  created_at        timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, id)
);

CREATE TABLE IF NOT EXISTS exams (
  user_id           uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id                text NOT NULL,
  class_id          text NOT NULL DEFAULT '',
  title             text NOT NULL,
  subject           text NOT NULL DEFAULT '',
  status            text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','ready','grading','published')),
  school_name       text NOT NULL DEFAULT '',
  duration_minutes  int NOT NULL DEFAULT 60,
  questions         jsonb NOT NULL DEFAULT '[]',
  submissions       jsonb NOT NULL DEFAULT '[]',
  created_at        timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, id)
);

-- Student question sets (MCQ / short / long from uploaded pages) with AI and own answers.
CREATE TABLE IF NOT EXISTS question_sets (
  user_id          uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id               text NOT NULL,
  title            text NOT NULL,
  subject          text NOT NULL DEFAULT '',
  source_names     jsonb NOT NULL DEFAULT '[]',
  source_text      text NOT NULL DEFAULT '',
  items            jsonb NOT NULL DEFAULT '[]',
  mode             text NOT NULL DEFAULT 'none' CHECK (mode IN ('none','ai','manual')),
  student_answers  jsonb NOT NULL DEFAULT '{}',
  evaluation       jsonb NOT NULL DEFAULT '{}',
  submitted_at     timestamptz,
  created_at       timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, id)
);

-- Teacher question papers (sections of MCQ / short / long questions with marks).
CREATE TABLE IF NOT EXISTS question_papers (
  user_id           uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id                text NOT NULL,
  title             text NOT NULL,
  subject           text NOT NULL DEFAULT '',
  grade             text NOT NULL DEFAULT '',
  chapter           text NOT NULL DEFAULT '',
  school_name       text NOT NULL DEFAULT '',
  duration_minutes  int NOT NULL DEFAULT 60,
  instructions      text NOT NULL DEFAULT '',
  items             jsonb NOT NULL DEFAULT '[]',
  status            text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','final')),
  created_at        timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, id)
);

-- Teacher question bank, one row per question (subject → chapter → topic).
CREATE TABLE IF NOT EXISTS bank_questions (
  user_id      uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id           text NOT NULL,
  type         text NOT NULL DEFAULT 'mcq' CHECK (type IN ('mcq','short','long')),
  text         text NOT NULL,
  options      jsonb NOT NULL DEFAULT '[]',
  correct      int NOT NULL DEFAULT 0,
  answer       text NOT NULL DEFAULT '',
  explanation  text NOT NULL DEFAULT '',
  subject      text NOT NULL DEFAULT '',
  chapter      text NOT NULL DEFAULT '',
  topic        text NOT NULL DEFAULT '',
  difficulty   int NOT NULL DEFAULT 2 CHECK (difficulty BETWEEN 1 AND 3),
  marks        int NOT NULL DEFAULT 1,
  origin       text NOT NULL DEFAULT 'manual' CHECK (origin IN ('manual','ai')),
  created_at   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, id)
);

-- ───────── Authorization ─────────

-- Sessions: one row per signed-in device. The refresh token rotates in place, so
-- session_id stays stable and can be listed / revoked. Access tokens carry it.
ALTER TABLE refresh_tokens ADD COLUMN IF NOT EXISTS session_id uuid NOT NULL DEFAULT gen_random_uuid();
ALTER TABLE refresh_tokens ADD COLUMN IF NOT EXISTS user_agent text NOT NULL DEFAULT '';
ALTER TABLE refresh_tokens ADD COLUMN IF NOT EXISTS last_used_at timestamptz NOT NULL DEFAULT now();
CREATE UNIQUE INDEX IF NOT EXISTS refresh_tokens_session_idx ON refresh_tokens (session_id);

-- Brute-force protection: temporary lock after repeated wrong passwords.
ALTER TABLE library_docs ADD COLUMN IF NOT EXISTS content text NOT NULL DEFAULT '';
ALTER TABLE users ADD COLUMN IF NOT EXISTS failed_logins int NOT NULL DEFAULT 0;
ALTER TABLE quiz_attempts ADD COLUMN IF NOT EXISTS negative_marking boolean NOT NULL DEFAULT false;
ALTER TABLE quiz_attempts ADD COLUMN IF NOT EXISTS hide_explanations boolean NOT NULL DEFAULT false;
ALTER TABLE users ADD COLUMN IF NOT EXISTS locked_until timestamptz;

-- Classes get a server-generated join code that students use to enrol.
ALTER TABLE classes ADD COLUMN IF NOT EXISTS join_code text NOT NULL DEFAULT
  upper(substr(translate(upper(encode(gen_random_bytes(24), 'base64')), '+/=01OIL', ''), 1, 8));
CREATE UNIQUE INDEX IF NOT EXISTS classes_join_code_idx ON classes (join_code);

CREATE TABLE IF NOT EXISTS class_members (
  teacher_id  uuid NOT NULL,
  class_id    text NOT NULL,
  student_id  uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  joined_at   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (teacher_id, class_id, student_id),
  FOREIGN KEY (teacher_id, class_id) REFERENCES classes(user_id, id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS class_members_student_idx ON class_members (student_id);
ALTER TABLE classes ALTER COLUMN join_code SET DEFAULT
  upper(substr(translate(upper(encode(gen_random_bytes(24), 'base64')), '+/=01OIL', ''), 1, 8));

-- ───────── Subscriptions ─────────

-- One row per user. Entitlement is computed from these timestamps on every read,
-- so an expired period stops granting access even if no webhook ever arrives.
CREATE TABLE IF NOT EXISTS subscriptions (
  user_id                  uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  -- Sent to StoreKit as appAccountToken so a purchase can be tied back to this account.
  app_account_token        uuid NOT NULL DEFAULT gen_random_uuid(),
  trial_started_at         timestamptz,
  trial_ends_at            timestamptz,
  plan                     text,
  status                   text NOT NULL DEFAULT 'none'
                             CHECK (status IN ('none','active','grace','billing_retry','expired','revoked')),
  product_id               text,
  original_transaction_id  text,
  latest_transaction_id    text,
  environment              text,
  period_started_at        timestamptz,
  access_until             timestamptz,
  auto_renew               boolean NOT NULL DEFAULT true,
  pending_plan             text,
  last_signed_at           timestamptz NOT NULL DEFAULT 'epoch',
  created_at               timestamptz NOT NULL DEFAULT now(),
  updated_at               timestamptz NOT NULL DEFAULT now()
);
-- Plans are managed from the admin panel, so the ids are no longer fixed to pro/max.
ALTER TABLE subscriptions DROP CONSTRAINT IF EXISTS subscriptions_plan_check;
ALTER TABLE subscriptions DROP CONSTRAINT IF EXISTS subscriptions_pending_plan_check;
CREATE UNIQUE INDEX IF NOT EXISTS subscriptions_app_account_token_idx ON subscriptions (app_account_token);
CREATE UNIQUE INDEX IF NOT EXISTS subscriptions_original_tx_idx
  ON subscriptions (original_transaction_id) WHERE original_transaction_id IS NOT NULL;

-- Who bills the subscription: Apple (in-app purchase) or Stripe (card, web/Android).
-- For Stripe, original_transaction_id holds the Stripe subscription id and
-- latest_transaction_id the latest invoice id, so ownership checks work for both.
ALTER TABLE subscriptions ADD COLUMN IF NOT EXISTS provider text NOT NULL DEFAULT 'apple'
  CHECK (provider IN ('apple','stripe'));
ALTER TABLE subscriptions ADD COLUMN IF NOT EXISTS stripe_customer_id text;
CREATE UNIQUE INDEX IF NOT EXISTS subscriptions_stripe_customer_idx
  ON subscriptions (stripe_customer_id) WHERE stripe_customer_id IS NOT NULL;

-- Who has already used the free trial. Keyed by a hash of the normalised email and
-- deliberately NOT linked to users(id), so deleting and re-creating an account
-- (or using name+tag@ aliases) does not hand out a second trial.
CREATE TABLE IF NOT EXISTS trial_claims (
  email_hash  text PRIMARY KEY,
  claimed_at  timestamptz NOT NULL DEFAULT now()
);

-- Audit trail + idempotency for App Store Server Notifications and client-submitted transactions.
CREATE TABLE IF NOT EXISTS subscription_events (
  id            bigserial PRIMARY KEY,
  user_id       uuid REFERENCES users(id) ON DELETE CASCADE,
  source        text NOT NULL,
  event_key     text NOT NULL,
  type          text NOT NULL,
  subtype       text,
  original_transaction_id text,
  created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS subscription_events_key_idx ON subscription_events (source, event_key);
CREATE INDEX IF NOT EXISTS subscription_events_user_idx ON subscription_events (user_id, created_at DESC);

-- One row per AI quiz generation a user was allowed to start (quota accounting).
CREATE TABLE IF NOT EXISTS ai_usage_events (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind        text NOT NULL DEFAULT 'quiz',
  released    boolean NOT NULL DEFAULT false,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS ai_usage_user_idx ON ai_usage_events (user_id, created_at DESC);

-- Profile pictures. Bytes live in their own table so the hot `users` row stays small;
-- users.avatar_updated_at is the cheap "has a picture / which version" marker.
ALTER TABLE users ADD COLUMN IF NOT EXISTS avatar_updated_at timestamptz;
CREATE TABLE IF NOT EXISTS user_avatars (
  user_id       uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  content_type  text NOT NULL CHECK (content_type IN ('image/png','image/jpeg','image/webp')),
  data          bytea NOT NULL CHECK (octet_length(data) <= 1048576),
  updated_at    timestamptz NOT NULL DEFAULT now()
);

-- ───────── Sign in with Google ─────────

-- Accounts created through Google have no password until the owner adds one
-- (password reset works for them). google_sub is Google's stable account id.
ALTER TABLE users ALTER COLUMN password_hash DROP NOT NULL;
ALTER TABLE users ADD COLUMN IF NOT EXISTS google_sub text;
CREATE UNIQUE INDEX IF NOT EXISTS users_google_sub_idx ON users (google_sub) WHERE google_sub IS NOT NULL;

-- ───────── Admin panel ─────────

-- Admins are NOT rows in `users`: they never sign in through the app, and the app's
-- student/teacher role model stays untouched. Create one with `npm run admin:create`.
CREATE TABLE IF NOT EXISTS admins (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email          text NOT NULL,
  password_hash  text NOT NULL,
  name           text NOT NULL DEFAULT '',
  disabled       boolean NOT NULL DEFAULT false,
  failed_logins  int NOT NULL DEFAULT 0,
  locked_until   timestamptz,
  -- Bumped on sign-out / password change; tokens carrying an older value stop working.
  token_version  int NOT NULL DEFAULT 0,
  last_login_at  timestamptz,
  created_at     timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS admins_email_lower_idx ON admins (lower(email));

-- Every admin action. Not linked to users(id) so the trail survives account deletion;
-- admin_email / target_label are snapshots for the same reason.
CREATE TABLE IF NOT EXISTS admin_audit_log (
  id            bigserial PRIMARY KEY,
  admin_id      uuid REFERENCES admins(id) ON DELETE SET NULL,
  admin_email   text NOT NULL,
  action        text NOT NULL,
  target_type   text,
  target_id     text,
  target_label  text,
  details       jsonb NOT NULL DEFAULT '{}',
  ip            text NOT NULL DEFAULT '',
  created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS admin_audit_recent_idx ON admin_audit_log (created_at DESC);
CREATE INDEX IF NOT EXISTS admin_audit_target_idx ON admin_audit_log (target_type, target_id, created_at DESC);

CREATE TABLE IF NOT EXISTS admin_announcements (
  id           bigserial PRIMARY KEY,
  title        text NOT NULL,
  body         text NOT NULL DEFAULT '',
  audience     text NOT NULL,
  recipients   int NOT NULL DEFAULT 0,
  admin_email  text NOT NULL,
  created_at   timestamptz NOT NULL DEFAULT now()
);

-- Suspended accounts cannot sign in or call the API; their sessions are revoked.
ALTER TABLE users ADD COLUMN IF NOT EXISTS suspended_at timestamptz;
ALTER TABLE users ADD COLUMN IF NOT EXISTS suspended_reason text NOT NULL DEFAULT '';
-- Switches the built-in AI (chat proxy + quiz quota) off for one account.
ALTER TABLE users ADD COLUMN IF NOT EXISTS ai_blocked boolean NOT NULL DEFAULT false;

-- ai_usage_events also records chat calls (kind = 'chat') so the panel can show real
-- volume; only kind = 'quiz' rows count against a plan's monthly quiz quota.
CREATE INDEX IF NOT EXISTS ai_usage_created_idx ON ai_usage_events (created_at);

-- ───────── Teacher → student assignments ─────────

-- An assigned exam is visible to the students enrolled in its class; they sit it
-- in the app and the server grades it. Online results live in their own table
-- (the teacher's own copy of the exam is rewritten wholesale by the teacher app).
ALTER TABLE exams ADD COLUMN IF NOT EXISTS assigned boolean NOT NULL DEFAULT false;
ALTER TABLE exams ADD COLUMN IF NOT EXISTS due_at timestamptz;

CREATE TABLE IF NOT EXISTS exam_submissions (
  teacher_id        uuid NOT NULL,
  exam_id           text NOT NULL,
  student_id        uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  answers           jsonb NOT NULL DEFAULT '[]',
  score             int NOT NULL DEFAULT 0,
  total             int NOT NULL DEFAULT 0,
  duration_seconds  int NOT NULL DEFAULT 0,
  submitted_at      timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (teacher_id, exam_id, student_id),
  FOREIGN KEY (teacher_id, exam_id) REFERENCES exams(user_id, id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS exam_submissions_student_idx ON exam_submissions (student_id);

-- ───────── Admin settings, AI telemetry, activity ─────────

-- Settings the admin panel can change at runtime (one row per key). Secrets inside
-- `value` are stored encrypted (see src/settings.js); the environment stays the fallback.
CREATE TABLE IF NOT EXISTS app_settings (
  key         text PRIMARY KEY,
  value       jsonb NOT NULL DEFAULT '{}',
  updated_at  timestamptz NOT NULL DEFAULT now(),
  updated_by  text NOT NULL DEFAULT ''
);

-- What each AI call used. Chat rows carry the model, token counts and latency; a failed
-- call is logged as kind = 'chat_error' so it never counts as an answer.
ALTER TABLE ai_usage_events ADD COLUMN IF NOT EXISTS model text;
ALTER TABLE ai_usage_events ADD COLUMN IF NOT EXISTS provider text;
ALTER TABLE ai_usage_events ADD COLUMN IF NOT EXISTS prompt_tokens int;
ALTER TABLE ai_usage_events ADD COLUMN IF NOT EXISTS completion_tokens int;
ALTER TABLE ai_usage_events ADD COLUMN IF NOT EXISTS latency_ms int;
ALTER TABLE ai_usage_events ADD COLUMN IF NOT EXISTS error_code text;

-- One row per user per UTC day they opened the app (written at most every few minutes).
CREATE TABLE IF NOT EXISTS user_activity (
  user_id        uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  day            date NOT NULL,
  first_seen_at  timestamptz NOT NULL DEFAULT now(),
  last_seen_at   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, day)
);
CREATE INDEX IF NOT EXISTS user_activity_day_idx ON user_activity (day);

-- ───────── Spaced repetition (flashcards) ─────────
-- `due_at` NULL = a new card, due now. `ease_x100` is the SM-2 ease factor times 100.
ALTER TABLE flashcards ADD COLUMN IF NOT EXISTS due_at timestamptz;
ALTER TABLE flashcards ADD COLUMN IF NOT EXISTS interval_days int NOT NULL DEFAULT 0;
ALTER TABLE flashcards ADD COLUMN IF NOT EXISTS ease_x100 int NOT NULL DEFAULT 250;
ALTER TABLE flashcards ADD COLUMN IF NOT EXISTS reps int NOT NULL DEFAULT 0;
ALTER TABLE flashcards ADD COLUMN IF NOT EXISTS lapses int NOT NULL DEFAULT 0;

-- ───────── Crash reports from the app ─────────
CREATE TABLE IF NOT EXISTS client_errors (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id      uuid REFERENCES users(id) ON DELETE SET NULL,
  platform     text NOT NULL DEFAULT '',
  app_version  text NOT NULL DEFAULT '',
  message      text NOT NULL,
  stack        text NOT NULL DEFAULT '',
  context      text NOT NULL DEFAULT '',
  created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS client_errors_created_idx ON client_errors (created_at DESC);

-- ───────── Sign in with Apple ─────────
-- apple_sub is Apple's stable id for the user (per app team); email may be a private relay address.
ALTER TABLE users ADD COLUMN IF NOT EXISTS apple_sub text;
CREATE UNIQUE INDEX IF NOT EXISTS users_apple_sub_idx ON users (apple_sub) WHERE apple_sub IS NOT NULL;

-- ───────── Daily study target ─────────
-- Minutes the student wants to study per day (0 = not chosen); set during onboarding.
ALTER TABLE users ADD COLUMN IF NOT EXISTS daily_goal_minutes int NOT NULL DEFAULT 0;

-- Fixed-window request counters (src/lib/ratelimit.js). Serverless instances share no memory, so rate limits live here.
CREATE TABLE IF NOT EXISTS rate_limits (
  key          text        NOT NULL,
  window_start timestamptz NOT NULL,
  hits         int         NOT NULL DEFAULT 1,
  PRIMARY KEY (key, window_start)
);

-- Plan display names changed: Pro -> Starter, Max -> Pro. Ids (`pro`, `max`) stay, because Apple/Stripe products,
-- subscription rows and the trial plan point at them. Only an untouched stored name is renamed (idempotent), and
-- updated_at moves so running instances reload the catalogue.
UPDATE app_settings
   SET value = jsonb_set(value, '{plans,pro,name}', '"Starter"'), updated_at = now()
 WHERE key = 'plans' AND value #>> '{plans,pro,name}' = 'Pro';
UPDATE app_settings
   SET value = jsonb_set(value, '{plans,max,name}', '"Pro"'), updated_at = now()
 WHERE key = 'plans' AND value #>> '{plans,max,name}' = 'Max';

-- Pages of a scanned library item (JPEG, one row per page), kept with the item in the user's account.
CREATE TABLE IF NOT EXISTS doc_scans (
  user_id      uuid        NOT NULL,
  doc_id       text        NOT NULL,
  page         int         NOT NULL CHECK (page BETWEEN 1 AND 20),
  content_type text        NOT NULL,
  data         bytea       NOT NULL,
  created_at   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, doc_id, page),
  FOREIGN KEY (user_id, doc_id) REFERENCES library_docs(user_id, id) ON DELETE CASCADE
);

-- ───────── Study calendar ─────────
-- One row per study session or recurring series (resource `schedule`, src/lib/resources.js).
-- Wall-clock date/time as text so recurrences keep their local time across DST.
CREATE TABLE IF NOT EXISTS study_sessions (
  user_id          uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id               text NOT NULL,
  subject          text NOT NULL,
  title            text NOT NULL DEFAULT '',
  notes            text NOT NULL DEFAULT '',
  start_date       text NOT NULL,
  start_time       text NOT NULL,
  duration_minutes int  NOT NULL DEFAULT 60 CHECK (duration_minutes BETWEEN 5 AND 600),
  repeat_rule      text NOT NULL DEFAULT 'none' CHECK (repeat_rule IN ('none','daily','weekly','monthly')),
  weekdays         jsonb NOT NULL DEFAULT '[]',
  until_date       text,
  reminder_minutes int CHECK (reminder_minutes BETWEEN 0 AND 1440),
  overrides        jsonb NOT NULL DEFAULT '{}',
  created_at       timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, id)
);

-- ───────── Custom AI model (admin only, src/lib/aiAccess.js) ─────────
-- The authorized admin's own provider. The key is AES-256-GCM encrypted (settings.js) and never returned.
CREATE TABLE IF NOT EXISTS user_ai_settings (
  user_id      uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  enabled      boolean NOT NULL DEFAULT true,
  base_url     text NOT NULL,
  model        text NOT NULL,
  api_key_enc  text NOT NULL,
  updated_at   timestamptz NOT NULL DEFAULT now()
);

-- ───────── Admin security (src/lib/admin/twoFactor.js, src/lib/admin/admins.js, src/lib/admin/security.js) ─────────
-- Two-step sign-in: an authenticator-app (TOTP) secret, AES-256-GCM encrypted like other stored secrets. A secret
-- without totp_enabled_at is a setup that was started but not confirmed with a code yet. totp_last_step stops a
-- code from being used twice. recovery_codes holds sha256 hashes of the one-time backup codes.
ALTER TABLE admins ADD COLUMN IF NOT EXISTS totp_secret_enc text;
ALTER TABLE admins ADD COLUMN IF NOT EXISTS totp_enabled_at timestamptz;
ALTER TABLE admins ADD COLUMN IF NOT EXISTS totp_last_step bigint NOT NULL DEFAULT 0;
ALTER TABLE admins ADD COLUMN IF NOT EXISTS recovery_codes jsonb NOT NULL DEFAULT '[]';
ALTER TABLE admins ADD COLUMN IF NOT EXISTS last_login_ip text NOT NULL DEFAULT '';
ALTER TABLE admins ADD COLUMN IF NOT EXISTS created_by text NOT NULL DEFAULT '';
-- Set when another admin created the account or reset its password: the panel asks for a new one at sign-in.
ALTER TABLE admins ADD COLUMN IF NOT EXISTS must_change_password boolean NOT NULL DEFAULT false;

-- ───────── Feedback from the app (src/lib/feedback.js, src/lib/admin/feedback.js) ─────────
-- name/email/role are snapshots so the message still reads well after the account is deleted.
CREATE TABLE IF NOT EXISTS feedback (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id      uuid REFERENCES users(id) ON DELETE SET NULL,
  email        text NOT NULL DEFAULT '',
  name         text NOT NULL DEFAULT '',
  role         text NOT NULL DEFAULT '',
  category     text NOT NULL CHECK (category IN ('bug','idea','question','other')),
  message      text NOT NULL,
  app_version  text NOT NULL DEFAULT '',
  platform     text NOT NULL DEFAULT '',
  status       text NOT NULL DEFAULT 'new' CHECK (status IN ('new','read','resolved')),
  reply        text NOT NULL DEFAULT '',
  replied_at   timestamptz,
  replied_by   text NOT NULL DEFAULT '',
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS feedback_created_idx ON feedback (created_at DESC);
CREATE INDEX IF NOT EXISTS feedback_status_idx ON feedback (status, created_at DESC);

-- ───────── Scheduled announcements ─────────
-- status: scheduled (waits for scheduled_at) → sent, or cancelled. Rows from before scheduling existed were sent at once.
ALTER TABLE admin_announcements ADD COLUMN IF NOT EXISTS status text NOT NULL DEFAULT 'sent';
ALTER TABLE admin_announcements ADD COLUMN IF NOT EXISTS scheduled_at timestamptz;
ALTER TABLE admin_announcements ADD COLUMN IF NOT EXISTS sent_at timestamptz;
ALTER TABLE admin_announcements ADD COLUMN IF NOT EXISTS user_id uuid;
ALTER TABLE admin_announcements DROP CONSTRAINT IF EXISTS admin_announcements_status_check;
ALTER TABLE admin_announcements ADD CONSTRAINT admin_announcements_status_check CHECK (status IN ('scheduled','sent','cancelled'));
UPDATE admin_announcements SET sent_at = created_at WHERE status = 'sent' AND sent_at IS NULL;
CREATE INDEX IF NOT EXISTS admin_announcements_due_idx ON admin_announcements (scheduled_at) WHERE status = 'scheduled';

-- ───────── Housekeeping (src/lib/maintenance.js) ─────────
-- When each background job last ran; the conditional UPDATE on this row is also the lock that keeps two
-- server instances from running the same job at once.
CREATE TABLE IF NOT EXISTS maintenance_runs (
  job          text PRIMARY KEY,
  last_run_at  timestamptz NOT NULL DEFAULT 'epoch',
  last_result  jsonb NOT NULL DEFAULT '{}'
);

-- Refund amounts for the Revenue page (Stripe charge.refunded rows; minor units, e.g. cents). Null for other events.
ALTER TABLE subscription_events ADD COLUMN IF NOT EXISTS amount_cents int;
ALTER TABLE subscription_events ADD COLUMN IF NOT EXISTS currency text;
CREATE INDEX IF NOT EXISTS subscription_events_created_idx ON subscription_events (created_at);

-- ───────── App errors in the admin panel (src/lib/admin/appErrors.js) ─────────
-- Reports are grouped by message; resolving a group stamps every report in it. A new report of the same
-- error arrives unresolved, so the group opens again by itself.
ALTER TABLE client_errors ADD COLUMN IF NOT EXISTS resolved_at timestamptz;
ALTER TABLE client_errors ADD COLUMN IF NOT EXISTS resolved_by text NOT NULL DEFAULT '';
