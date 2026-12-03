import { Router } from 'express';
import { aiAdminRouter } from './ai.js';
import { announcementsRouter } from './announcements.js';
import { auditRouter } from './audit.js';
import { adminAuthRouter, requireAdmin } from './auth.js';
import { peopleRouter } from './people.js';
import { plansRouter } from './plans.js';
import { settingsRouter } from './settings.js';
import { statsRouter } from './stats.js';
import { subscriptionsRouter } from './subscriptions.js';
import { usageRouter } from './usage.js';
import { usersRouter } from './users.js';

/**
 * Everything under /api/admin. Sign-in is the only open route; every other router
 * sits behind requireAdmin. See backend/README.md ("Admin panel").
 */
export const adminRouter = Router();

adminRouter.use((_req, res, next) => {
  res.set('Cache-Control', 'no-store'); // personal data: never cache
  next();
});
adminRouter.use('/auth', adminAuthRouter);
adminRouter.use(requireAdmin);
adminRouter.use(statsRouter, usersRouter, peopleRouter, subscriptionsRouter, plansRouter, aiAdminRouter, usageRouter, settingsRouter, announcementsRouter, auditRouter);
