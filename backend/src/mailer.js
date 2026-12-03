import nodemailer from 'nodemailer';
import { config } from './config.js';
import { HttpError } from './http.js';

const transport = config.smtp
  ? nodemailer.createTransport({
      host: config.smtp.host,
      port: config.smtp.port,
      secure: config.smtp.port === 465,
      auth: config.smtp.user ? { user: config.smtp.user, pass: config.smtp.pass } : undefined,
    })
  : null;

/** True when codes can be delivered by email. */
export const mailConfigured = Boolean(transport);

/**
 * True when the API may hand the code straight back to the app (local
 * development without SMTP). Never true in production.
 */
export const exposeDevCodes = !config.isProd && !transport;

export async function sendCodeEmail(to, { code, purpose }) {
  const verify = purpose === 'verify_email';
  const subject = verify ? 'Verify your StudyBuddy email' : 'Reset your StudyBuddy password';
  const intro = verify
    ? 'Use this code to verify your email address'
    : 'Use this code to reset your password';
  const text = `${intro}:\n\n    ${code}\n\nIt expires in ${config.otpTtlMinutes} minutes. If you didn't ask for this, you can ignore this email.`;

  if (!transport) {
    if (config.isProd) {
      throw new HttpError(503, 'Email delivery is not configured.', 'mail_unavailable');
    }
    console.log(`[mail] (SMTP not configured) ${subject} → ${to}: ${code}`);
    return;
  }
  await transport.sendMail({ from: config.mailFrom, to, subject, text });
}

/** Invitation from an admin. The recipient signs up in the app with this address. Returns true when sent. */
export async function sendInviteEmail(to, { role, invitedBy }) {
  const subject = 'You are invited to StudyBuddy';
  const text = `${invitedBy} invited you to join StudyBuddy as a ${role}.\n\nOpen the StudyBuddy app and sign up with this email address (${to}) to get started.\n\nIf you weren't expecting this, you can ignore this email.`;
  if (!transport) {
    if (config.isProd) {
      throw new HttpError(503, 'Email delivery is not configured.', 'mail_unavailable');
    }
    console.log(`[mail] (SMTP not configured) ${subject} → ${to}`);
    return false;
  }
  await transport.sendMail({ from: config.mailFrom, to, subject, text });
  return true;
}
