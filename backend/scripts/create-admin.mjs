// Creates an admin-panel account, or resets the password of an existing one.
//
//   npm run admin:create -- --email you@example.com [--name "Your Name"]
//   npm run admin:create -- --email you@example.com --disable     (switch an admin off)
//
// The password is read from the ADMIN_PASSWORD environment variable, or typed at a hidden prompt.
// Admins are separate from app users: they can only sign in to /admin.
import readline from 'node:readline';
import { pool } from '../src/lib/db.js';
import { cleanEmail, cleanPassword } from '../src/lib/http.js';
import { hashPassword } from '../src/lib/security.js';

function arg(name) {
  const i = process.argv.indexOf(`--${name}`);
  if (i < 0) return undefined;
  const next = process.argv[i + 1];
  return next && !next.startsWith('--') ? next : true;
}

function askHidden(prompt) {
  return new Promise((resolve) => {
    const rl = readline.createInterface({ input: process.stdin, output: process.stdout, terminal: true });
    rl._writeToOutput = (text) => {
      // Echo the prompt, but never the typed characters.
      if (text.includes(prompt)) process.stdout.write(text);
    };
    rl.question(prompt, (answer) => {
      rl.close();
      process.stdout.write('\n');
      resolve(answer);
    });
  });
}

async function main() {
  const email = cleanEmail(arg('email'));
  const found = await pool.query('SELECT id FROM admins WHERE lower(email) = $1', [email]);

  if (arg('disable')) {
    if (!found.rowCount) throw new Error(`No admin with email ${email}.`);
    await pool.query('UPDATE admins SET disabled = true, token_version = token_version + 1 WHERE id = $1', [
      found.rows[0].id,
    ]);
    console.log(`Disabled ${email}. Their sessions end immediately.`);
    return;
  }

  let password = process.env.ADMIN_PASSWORD;
  if (!password) {
    password = await askHidden('Password (min 8 characters): ');
    if (password !== (await askHidden('Repeat password: '))) throw new Error('The passwords do not match.');
  }
  cleanPassword(password);
  const hash = await hashPassword(password);

  if (found.rowCount) {
    await pool.query(
      `UPDATE admins SET password_hash = $2, disabled = false, failed_logins = 0, locked_until = NULL,
              token_version = token_version + 1 WHERE id = $1`,
      [found.rows[0].id, hash],
    );
    console.log(`Updated ${email}: new password set, account enabled, other sessions signed out.`);
  } else {
    const name = typeof arg('name') === 'string' ? arg('name') : email.split('@')[0];
    await pool.query('INSERT INTO admins (email, password_hash, name) VALUES ($1, $2, $3)', [email, hash, name]);
    console.log(`Created admin ${email}. Sign in at /admin.`);
  }
}

try {
  await main();
} catch (e) {
  console.error(`Error: ${e.message}`);
  process.exitCode = 1;
} finally {
  await pool.end();
}
