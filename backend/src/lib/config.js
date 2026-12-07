import { join } from 'node:path';

const env = process.env;
const isProd = env.NODE_ENV === 'production';

// Secrets are read on first use, not at import: `next build` imports every route module, and a
// missing variable should fail the request that needs it (with a clear message), not the build.
function required(name) {
  const v = env[name];
  if (!v) throw new Error(`Missing required environment variable ${name}`);
  return v;
}

function jwtSecret() {
  const secret = required('JWT_SECRET');
  if (secret.length < 32) throw new Error('JWT_SECRET must be at least 32 characters');
  return secret;
}

const list = (value, fallback = '') =>
  (value || fallback)
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);

export const config = {
  isProd,
  get databaseUrl() {
    return required('DATABASE_URL');
  },
  get jwtSecret() {
    return jwtSecret();
  },
  accessTtlSeconds: 60 * 60, // the app refreshes silently
  refreshTtlDays: 60,
  otpTtlMinutes: 10,
  otpMaxAttempts: 5,
  // Where the student web app is hosted; the home page links there (otherwise it is a small status page).
  webAppUrl: ['http://', 'https://'].some((p) => (env.WEB_APP_URL || '').trim().startsWith(p)) ? env.WEB_APP_URL.trim() : '',
  corsOrigins: list(env.CORS_ORIGINS, '*'),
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
    environments: list(env.APPLE_ENVIRONMENTS, isProd ? 'Production,Sandbox' : 'Sandbox'),
    // Folder of DER/PEM Apple root certificates the signed data must chain to (bundled in the
    // deployment through `outputFileTracingIncludes` in next.config.mjs).
    rootCertDir: env.APPLE_ROOT_CERTS_DIR || join(process.cwd(), 'certs', 'apple'),
    // Audiences accepted on Sign in with Apple identity tokens: the app's bundle id, plus a
    // Services ID if the web app signs in with Apple too (APPLE_SIGNIN_AUDIENCES, comma-separated).
    signInAudiences: list(env.APPLE_SIGNIN_AUDIENCES || env.APPLE_BUNDLE_ID, 'com.studybuddy.studybuddy'),
    // OCSP revocation checks hit Apple's servers; keep on in production.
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
    clientIds: list(env.GOOGLE_CLIENT_IDS || env.GOOGLE_CLIENT_ID),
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
    // App accounts allowed to plug in their own model ("Custom AI model" in Settings › Advanced).
    // Comma-separated; an app account whose email matches an active admin-panel admin also qualifies.
    customEmails: list(env.CUSTOM_AI_EMAILS).map((e) => e.toLowerCase()),
  },
  // Encrypts secrets saved from the admin panel (falls back to a key derived from JWT_SECRET).
  settingsKey: env.SETTINGS_ENCRYPTION_KEY || '',
  admin: {
    // Set ADMIN_PANEL=false to remove /admin and /api/admin entirely (e.g. on a public replica).
    // The panel's static files are served from public/admin.
    enabled: (env.ADMIN_PANEL ?? 'true') !== 'false',
    tokenTtlSeconds: 8 * 60 * 60,
  },
  authRateLimit: Number(env.AUTH_RATE_LIMIT) || 60, // per IP per 15 minutes; tests raise it
  legal: {
    company: env.LEGAL_COMPANY || 'the StudyBuddy team',
    contactEmail: env.LEGAL_CONTACT_EMAIL || 'support@studybuddy.app',
  },
  mailFrom: env.MAIL_FROM || 'StudyBuddy <no-reply@studybuddy.app>',
};
