import crypto from 'node:crypto';
import { query, tx } from '../db.js';
import { badRequest, cleanEmail, HttpError, notFound } from '../http.js';
import { hashPassword } from '../security.js';
import { audit } from './auth.js';
import { optionalText, uuidParam } from './common.js';
import { getSecuritySettings, normalizeIp, saveSecuritySettings } from './security.js';

// Admin accounts, managed from the panel's Admins & security page. Nobody can disable or remove themselves, so
// at least one active admin (the caller) always remains; the last-admin check below is a backstop for that.

const TEMP_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789';
/** A temporary password, shown once to the admin who made it: 16 characters from an unambiguous alphabet. */
const tempPassword = () => [...crypto.randomBytes(16)].map((b) => TEMP_ALPHABET[b % TEMP_ALPHABET.length]).join('');

const view = (a, meId) => ({
  id: a.id,
  email: a.email,
  name: a.name,
  disabled: a.disabled,
  twoFactor: Boolean(a.totp_enabled_at),
  mustChangePassword: a.must_change_password,
  locked: Boolean(a.locked_until && a.locked_until > new Date()),
  lastLoginAt: a.last_login_at?.toISOString() ?? null,
  lastLoginIp: a.last_login_ip || '',
  createdAt: a.created_at.toISOString(),
  createdBy: a.created_by || '',
  isYou: a.id === meId,
});

async function load(id, db = { query }) {
  const { rows } = await db.query('SELECT * FROM admins WHERE id = $1', [uuidParam(id)]);
  if (!rows[0]) throw notFound('No such admin.');
  return rows[0];
}

const target = (a, details) => ({ type: 'admin', id: a.id, label: a.email, details });

// GET /api/admin/admins
export async function listAdmins(ctx) {
  const { rows } = await query('SELECT * FROM admins ORDER BY disabled, lower(email)');
  return { admins: rows.map((a) => view(a, ctx.admin.id)) };
}

// POST /api/admin/admins — { email, name } → the new admin plus a temporary password (shown once).
export async function createAdmin(ctx) {
  const email = cleanEmail(ctx.body.email);
  const name = optionalText(ctx.body.name, 'Name', 80);
  const password = tempPassword();
  const hash = await hashPassword(password);
  const row = await tx(async (db) => {
    const taken = await db.query('SELECT 1 FROM admins WHERE lower(email) = $1', [email]);
    if (taken.rowCount) throw new HttpError(409, 'An admin with this email already exists.', 'email_taken');
    const { rows } = await db.query(
      `INSERT INTO admins (email, password_hash, name, must_change_password, created_by)
       VALUES ($1, $2, $3, true, $4) RETURNING *`,
      [email, hash, name, ctx.admin.email],
    );
    await audit(ctx, 'admin.create', target(rows[0]), db);
    return rows[0];
  });
  return { admin: view(row, ctx.admin.id), temporaryPassword: password };
}

/** Throws when [a] is the caller or the only remaining active admin. */
async function assertCanTurnOff(ctx, a, db, verb) {
  if (a.id === ctx.admin.id) throw new HttpError(409, `You can’t ${verb} your own account.`, 'self');
  if (a.disabled) return;
  const { rows } = await db.query('SELECT count(*)::int AS n FROM admins WHERE NOT disabled AND id <> $1', [a.id]);
  if (rows[0].n === 0) throw new HttpError(409, `This is the last active admin, so it can’t be ${verb === 'remove' ? 'removed' : 'disabled'}.`, 'last_admin');
}

// PATCH /api/admin/admins/:id — { disabled: boolean } and/or { name }
export async function updateAdmin(ctx) {
  return tx(async (db) => {
    // Lock the table's rows for this decision so two admins can't disable each other at the same moment.
    await db.query('SELECT id FROM admins FOR UPDATE');
    const a = await load(ctx.params.id, db);
    const sets = [];
    const args = [a.id];
    const details = {};
    if (typeof ctx.body.disabled === 'boolean' && ctx.body.disabled !== a.disabled) {
      if (ctx.body.disabled) await assertCanTurnOff(ctx, a, db, 'disable');
      args.push(ctx.body.disabled);
      // Disabling also ends every open session of that admin.
      sets.push(`disabled = $${args.length}`, 'token_version = token_version + 1', 'failed_logins = 0', 'locked_until = NULL');
      details.disabled = ctx.body.disabled;
    }
    if (ctx.body.name !== undefined) {
      const name = optionalText(ctx.body.name, 'Name', 80);
      if (name !== a.name) {
        args.push(name);
        sets.push(`name = $${args.length}`);
        details.name = name;
      }
    }
    if (!sets.length) return { admin: view(a, ctx.admin.id) };
    const { rows } = await db.query(`UPDATE admins SET ${sets.join(', ')} WHERE id = $1 RETURNING *`, args);
    const action = details.disabled === true ? 'admin.disable' : details.disabled === false ? 'admin.enable' : 'admin.update';
    await audit(ctx, action, target(a, details), db);
    return { admin: view(rows[0], ctx.admin.id) };
  });
}

// DELETE /api/admin/admins/:id — { confirmEmail }. The audit trail keeps their past actions (admin_email snapshot).
export async function deleteAdmin(ctx) {
  return tx(async (db) => {
    await db.query('SELECT id FROM admins FOR UPDATE');
    const a = await load(ctx.params.id, db);
    if (String(ctx.body?.confirmEmail ?? '').trim().toLowerCase() !== a.email.toLowerCase()) {
      throw badRequest('Type the admin’s email to confirm removing them.', 'confirm_mismatch');
    }
    await assertCanTurnOff(ctx, a, db, 'remove');
    await db.query('DELETE FROM admins WHERE id = $1', [a.id]);
    await audit(ctx, 'admin.delete', target(a), db);
    return { ok: true };
  });
}

// POST /api/admin/admins/:id/reset-password → a new temporary password (shown once); signs them out everywhere.
export async function resetAdminPassword(ctx) {
  const a = await load(ctx.params.id);
  if (a.id === ctx.admin.id) throw new HttpError(409, 'Change your own password from “Change password” instead.', 'self');
  const password = tempPassword();
  await query(
    `UPDATE admins SET password_hash = $2, must_change_password = true, token_version = token_version + 1,
            failed_logins = 0, locked_until = NULL WHERE id = $1`,
    [a.id, await hashPassword(password)],
  );
  await audit(ctx, 'admin.password_reset', target(a));
  return { temporaryPassword: password };
}

// POST /api/admin/admins/:id/reset-2fa — for a lost phone: turns their two-step sign-in off and signs them out.
export async function resetAdminTwoFactor(ctx) {
  const a = await load(ctx.params.id);
  if (a.id === ctx.admin.id) throw new HttpError(409, 'Manage your own two-step sign-in from your security card.', 'self');
  await query(
    `UPDATE admins SET totp_secret_enc = NULL, totp_enabled_at = NULL, totp_last_step = 0, recovery_codes = '[]',
            token_version = token_version + 1 WHERE id = $1`,
    [a.id],
  );
  await audit(ctx, 'admin.2fa.reset', target(a));
  return { ok: true };
}

// POST /api/admin/admins/:id/unlock — clears the wrong-password lock.
export async function unlockAdmin(ctx) {
  const a = await load(ctx.params.id);
  await query('UPDATE admins SET failed_logins = 0, locked_until = NULL WHERE id = $1', [a.id]);
  await audit(ctx, 'admin.unlock', target(a));
  return { ok: true };
}

// ───────── Panel-wide rules ─────────

const securityView = (s, ctx) => ({
  ipAllowlist: s.ipAllowlist,
  envAllowlist: s.envAllowlist,
  requireTwoFactor: s.requireTwoFactor,
  updatedAt: s.updatedAt,
  updatedBy: s.updatedBy,
  yourIp: normalizeIp(ctx.ip),
});

// GET /api/admin/security
export async function securitySettings(ctx) {
  return securityView(await getSecuritySettings(), ctx);
}

// PUT /api/admin/security — { ipAllowlist?, requireTwoFactor? }
export async function updateSecuritySettings(ctx) {
  const { changed, settings } = await saveSecuritySettings(ctx, ctx.admin, ctx.body ?? {});
  if (changed.length) {
    await audit(ctx, 'settings.security.update', {
      type: 'settings',
      label: 'Admin security',
      details: { changed, ipAllowlist: settings.ipAllowlist.length, requireTwoFactor: settings.requireTwoFactor },
    });
  }
  return securityView(settings, ctx);
}
