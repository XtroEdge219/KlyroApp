// The way back in when the admin panel's own security settings lock everyone out (needs server/database access):
//
//   npm run admin:security -- --clear-allowlist                 empty the IP allowlist saved in the panel
//   npm run admin:security -- --no-require-2fa                  stop requiring two-step sign-in
//   npm run admin:security -- --reset-2fa --email you@x.com     turn off one admin's two-step sign-in (lost phone)
//   npm run admin:security -- --unlock --email you@x.com        clear the wrong-password lock
//
// ADMIN_IP_ALLOWLIST in the environment is not touched: edit it where it is set.
import { pool } from '../src/lib/db.js';
import { cleanEmail } from '../src/lib/http.js';

const has = (name) => process.argv.includes(`--${name}`);
function arg(name) {
  const i = process.argv.indexOf(`--${name}`);
  const next = i < 0 ? undefined : process.argv[i + 1];
  return next && !next.startsWith('--') ? next : undefined;
}

async function patchSettings(patch) {
  await pool.query(
    `INSERT INTO app_settings (key, value, updated_at, updated_by) VALUES ('admin_security', $1, now(), 'cli')
     ON CONFLICT (key) DO UPDATE SET value = app_settings.value || EXCLUDED.value, updated_at = now(), updated_by = 'cli'`,
    [JSON.stringify(patch)],
  );
}

async function audit(action, label) {
  await pool.query(
    `INSERT INTO admin_audit_log (admin_id, admin_email, action, target_type, target_label, details, ip)
     VALUES (NULL, 'cli', $1, 'settings', $2, '{}', '')`,
    [action, label],
  );
}

async function main() {
  let did = false;
  if (has('clear-allowlist')) {
    await patchSettings({ ipAllowlist: [] });
    await audit('settings.security.update', 'IP allowlist cleared from the command line');
    console.log('IP allowlist cleared (other instances pick it up within 10 seconds).');
    did = true;
  }
  if (has('no-require-2fa')) {
    await patchSettings({ requireTwoFactor: false });
    await audit('settings.security.update', 'Two-step sign-in no longer required (command line)');
    console.log('Two-step sign-in is no longer required.');
    did = true;
  }
  if (has('reset-2fa') || has('unlock')) {
    const email = cleanEmail(arg('email'));
    const sets = [];
    if (has('reset-2fa')) sets.push("totp_secret_enc = NULL, totp_enabled_at = NULL, totp_last_step = 0, recovery_codes = '[]', token_version = token_version + 1");
    if (has('unlock')) sets.push('failed_logins = 0, locked_until = NULL');
    const { rowCount } = await pool.query(`UPDATE admins SET ${sets.join(', ')} WHERE lower(email) = $1`, [email]);
    if (!rowCount) throw new Error(`No admin with email ${email}.`);
    if (has('reset-2fa')) await audit('admin.2fa.reset', email);
    if (has('unlock')) await audit('admin.unlock', email);
    console.log(`Updated ${email}.`);
    did = true;
  }
  if (!did) console.log('Nothing to do. Options: --clear-allowlist, --no-require-2fa, --reset-2fa --email <e>, --unlock --email <e>');
}

main()
  .catch((e) => {
    console.error(e.message);
    process.exitCode = 1;
  })
  .finally(() => pool.end());
