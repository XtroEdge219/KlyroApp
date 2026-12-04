import 'dotenv/config';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const env = process.env;
const isProd = env.NODE_ENV === 'production';

function required(name) {
  const v = env[name];
  if (!v) throw new Error(`Missing required environment variable ${name}`);
  return v;
}

const jwtSecret = required('JWT_SECRET');
if (jwtSecret.length < 32) throw new Error('JWT_SECRET must be at least 32 characters');

export const config = {
  isProd,
  port: Number(env.PORT) || 4000,
  databaseUrl: required('DATABASE_URL'),
  jwtSecret,
  accessTtlSeconds: 60 * 60, // the app refreshes silently
  refreshTtlDays: 60,
  otpTtlMinutes: 10,
  otpMaxAttempts: 5,
  // Where the student web app is hosted; `/` redirects there (otherwise a small status page is shown).
  webAppUrl: ['http://', 'https://'].some((p) => (env.WEB_APP_URL || '').trim().startsWith(p)) ? env.WEB_APP_URL.trim() : '',
  corsOrigins: (env.CORS_ORIGINS || '*')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean),
  smtp: env.SMTP_HOST
    ? {
        host: env.SMTP_HOST,
        port: Number(env.SMTP_PORT) || 587,
        user: env.SMTP_USER || undefined,
        pass: env.SMTP_PASS || undefined,
      }
    : null,
  apple: {
    bundleId: env.APPLE_BUNDLE_ID || 'com.studybuddy.studybuddy',
    // Numeric App Store app id. Required to verify Production transactions.
    appAppleId: env.APPLE_APP_ID ? Number(env.APPLE_APP_ID) : undefined,
    // Environments accepted for purchases. TestFlight / App Review use Sandbox even
    // against a production server, so production accepts both by default.
    environments: (env.APPLE_ENVIRONMENTS || (isProd ? 'Production,Sandbox' : 'Sandbox'))
      .split(',')
      .map((s) => s.trim())
      .filter(Boolean),
    // Folder of DER/PEM Apple root certificates the signed data must chain to.
    rootCertDir: env.APPLE_ROOT_CERTS_DIR || fileURLToPath(new URL('../certs/apple/', import.meta.url)),
    // OCSP revocation checks hit Apple's servers; keep on in production.
    // Audiences accepted on Sign in with Apple identity tokens: the app's bundle id, plus a
    // Services ID if the web app signs in with Apple too (APPLE_SIGNIN_AUDIENCES, comma-separated).
    signInAudiences: (env.APPLE_SIGNIN_AUDIENCES || env.APPLE_BUNDLE_ID || 'com.studybuddy.studybuddy')
      .split(',')
      .map((s) => s.trim())
      .filter(Boolean),
    onlineChecks: (env.APPLE_ONLINE_CHECKS ?? (isProd ? 'true' : 'false')) === 'true',
  },
  stripe: {
    // Card payments for the web (and any non-iOS) app. Without a secret key they report
    // themselves unavailable and the app keeps pointing people to the iPhone app.
    secretKey: env.STRIPE_SECRET_KEY || '',
    // Signing secret of the webhook endpoint (https://<host>/api/stripe/webhook).
    webhookSecret: env.STRIPE_WEBHOOK_SECRET || '',
  },
  google: {
    // OAuth client ids whose ID tokens we accept (web, iOS, Android / server client).
    clientIds: (env.GOOGLE_CLIENT_IDS || env.GOOGLE_CLIENT_ID || '')
      .split(',')
      .map((s) => s.trim())
      .filter(Boolean),
  },
  ai: {
    // Built-in AI for the app (any OpenAI-compatible chat-completions endpoint).
    // Without a key the feature reports itself unavailable.
    baseUrl: env.AI_BASE_URL || 'https://generativelanguage.googleapis.com/v1beta/openai',
    apiKey: env.AI_API_KEY || '',
    model: env.AI_MODEL || 'gemini-2.5-flash',
    perMinute: Number(env.AI_RATE_PER_MINUTE) || 20,
    maxOutputTokens: Number(env.AI_MAX_OUTPUT_TOKENS) || 4096,
    timeoutSeconds: Number(env.AI_TIMEOUT_SECONDS) || 90,
    // Tests flip this so a provider saved in the admin panel can't leak into them.
    ignoreStored: false,
  },
  // Encrypts secrets saved from the admin panel (falls back to a key derived from JWT_SECRET).
  settingsKey: env.SETTINGS_ENCRYPTION_KEY || '',
  admin: {
    // Set ADMIN_PANEL=false to remove /admin and /api/admin entirely (e.g. on a public replica).
    enabled: (env.ADMIN_PANEL ?? 'true') !== 'false',
    // The web UI lives in its own top-level folder (../admin next to backend/); ADMIN_UI_DIR points elsewhere (e.g. a deploy bundle).
    uiDir: env.ADMIN_UI_DIR ? resolve(env.ADMIN_UI_DIR) : fileURLToPath(new URL('../../admin/', import.meta.url)),
    tokenTtlSeconds: 8 * 60 * 60,
  },
  legal: {
    company: env.LEGAL_COMPANY || 'the StudyBuddy team',
    contactEmail: env.LEGAL_CONTACT_EMAIL || 'support@studybuddy.app',
  },
  mailFrom: env.MAIL_FROM || 'StudyBuddy <no-reply@studybuddy.app>',
};
