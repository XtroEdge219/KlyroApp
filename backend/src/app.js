import { existsSync } from 'node:fs';
import { join } from 'node:path';
import cors from 'cors';
import express from 'express';
import helmet from 'helmet';
import { adminRouter } from './admin/index.js';
import { config } from './config.js';
import { pool } from './db.js';
import { errorHandler, HttpError } from './http.js';
import { legalRouter } from './legal.js';
import { loadPlans } from './plans.js';
import { aiRouter } from './routes/ai.js';
import { authRouter } from './routes/auth.js';
import { classroomRouter } from './routes/classroom.js';
import { clientErrorsRouter } from './routes/clientErrors.js';
import { meRouter } from './routes/me.js';
import { mountResources } from './routes/resources.js';
import {
  appleWebhookRouter,
  billingPageRouter,
  stripeWebhookRouter,
  subscriptionRouter,
} from './routes/subscription.js';
import { requireAuth } from './security.js';


export function createApp() {
  const app = express();
  app.disable('x-powered-by');
  if (config.isProd) app.set('trust proxy', 1);

  app.use(
    helmet({
      // The default also forces https for sub-requests, which breaks http://localhost.
      contentSecurityPolicy: {
        useDefaults: true,
        directives: { 'upgrade-insecure-requests': config.isProd ? [] : null },
      },
    }),
  );
  app.use(
    cors({
      origin: config.corsOrigins.includes('*') ? true : config.corsOrigins,
      methods: ['GET', 'POST', 'PUT', 'PATCH', 'DELETE'],
      allowedHeaders: ['Content-Type', 'Authorization'],
      maxAge: 600,
    }),
  );
  // Photos for the AI scan are bigger than any other body, so this route parses its own
  // (and only after the caller is signed in).
  app.use(
    '/api/ai',
    requireAuth,
    express.json({ limit: '20mb' }),
    (req, _res, next) => {
      req.body ??= {};
      next();
    },
    aiRouter,
  );
  // Stripe signs the exact bytes it sends, so its webhook gets the raw body.
  app.use('/api/stripe', express.raw({ type: 'application/json', limit: '1mb' }), stripeWebhookRouter);
  app.use(express.json({ limit: '5mb' }));
  app.use((req, _res, next) => {
    req.body ??= {}; // Express 5 leaves body undefined when none was sent
    next();
  });

  app.get('/health', async (_req, res) => {
    try {
      await pool.query('SELECT 1');
      res.json({ status: 'ok' });
    } catch {
      res.status(503).json({ status: 'database_unreachable' });
    }
  });

  app.get('/', (_req, res) => {
    if (config.webAppUrl) return res.redirect(302, config.webAppUrl);
    const link = (href, label) => `<li><a href="${href}">${label}</a></li>`;
    res.type('html').send(
      `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>StudyBuddy API</title>` +
        `<style>body{font:16px/1.5 system-ui,sans-serif;max-width:32rem;margin:15vh auto;padding:0 1.5rem;color:#0d1f17}h1{font-size:1.5rem;margin:0 0 .25rem}a{color:#0f7a43}p{color:#4b5c53}</style>` +
        `<h1>StudyBuddy API</h1><p>The server is running.</p><ul>${config.admin.enabled ? link('/admin/', 'Admin panel') : ''}${link('/health', 'Health check')}${link('/terms', 'Terms')}${link('/privacy', 'Privacy')}</ul></html>`,
    );
  });

  app.use(legalRouter());
  app.use('/billing', billingPageRouter);

  if (config.admin.enabled) {
    // Admin panel: a static, build-free web app plus its own API with its own sign-in.
    if (existsSync(join(config.admin.uiDir, 'index.html'))) {
      app.use('/admin', express.static(config.admin.uiDir, { index: 'index.html', maxAge: config.isProd ? '5m' : 0 }));
    } else {
      console.warn(`Admin UI not found at ${config.admin.uiDir}; /admin is off (the /api/admin API still runs). Set ADMIN_UI_DIR.`);
    }
    app.use('/api/admin', adminRouter);
  }

  app.use('/api/auth', authRouter);
  app.use('/api/apple', appleWebhookRouter);
  app.use('/api/client-errors', clientErrorsRouter);
  app.use('/api/subscription', requireAuth, subscriptionRouter);
  app.use('/api', requireAuth, meRouter);
  app.use('/api', requireAuth, classroomRouter);
  mountResources(app, requireAuth);

  app.use((_req, _res, next) => next(new HttpError(404, 'Route not found.', 'not_found')));
  app.use(errorHandler);
  return app;
}

// Serverless entry (Vercel): the platform imports this module and calls the default export per request.
// The plan catalogue is loaded once per cold start; server.js remains the long-running entry.
let ready;
export default async function handler(req, res) {
  ready ??= (async () => {
    await loadPlans().catch((e) => console.warn('plans: using built-in catalogue:', e.message));
    return createApp();
  })();
  return (await ready)(req, res);
}
