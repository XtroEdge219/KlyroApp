import { Router } from 'express';
import { config } from './config.js';

// Public Terms of Service and Privacy Policy pages. App Store Connect and the app link to
// https://<host>/terms and https://<host>/privacy. The text describes what this server and
// app actually do; have it reviewed before launch and set LEGAL_* in the environment.

const esc = (s) =>
  String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

const UPDATED = '1 December 2026';

function documents() {
  const { company, contactEmail } = config.legal;
  const who = esc(company);
  const mail = `<a href="mailto:${esc(contactEmail)}">${esc(contactEmail)}</a>`;
  return {
    terms: {
      title: 'Terms of Service',
      intro: `These terms cover your use of StudyBuddy, provided by ${who}. By creating an account or using the app you agree to them.`,
      blocks: [
        ['Your account', [
          'You must give accurate details and keep your password secret. You choose a student or teacher role when you sign up and it cannot be changed afterwards.',
          'You are responsible for what happens under your account. Tell us at once if you think someone else has access.',
        ]],
        ['What you upload', [
          'You keep ownership of the notes, files, questions, exams and other content you add. You give us permission to store and process it only to run StudyBuddy for you and the classmates or students you share it with.',
          'Only upload material you have the right to use. Do not upload anything unlawful, abusive or that infringes someone else’s rights.',
        ]],
        ['AI features', [
          'Quizzes, chat answers, solutions and scans are produced by an AI model and can be wrong. Treat them as study help, not as official marking or professional advice, and check important results yourself.',
          'Content you send to an AI feature is passed to our AI provider to produce the reply (see the Privacy Policy). Plans include a monthly allowance and we may limit use that is excessive or abusive.',
        ]],
        ['Teachers and classes', [
          'Teachers are responsible for the exams, assignments and grades they publish. Students who join a class with a join code share their name, email and results for that class with its teacher.',
        ]],
        ['Subscriptions', [
          'Pro and Max are auto-renewing subscriptions bought through the Apple App Store. Payment is charged to your Apple ID, renews unless cancelled at least 24 hours before the period ends, and is managed or cancelled in your App Store account settings. Paid features stay on until the period you paid for ends.',
          'The free trial is available once per person and ends on its own with no charge unless you subscribe. Refunds are handled by Apple under its own policy.',
        ]],
        ['Ending your account', [
          'You can delete your account at any time in Profile → Security. Your data is then removed as described in the Privacy Policy. We may suspend accounts that break these terms.',
        ]],
        ['Availability and liability', [
          'StudyBuddy is provided as it is. We work to keep it available and accurate but cannot promise it will be uninterrupted or error-free. To the extent the law allows, we are not liable for indirect or consequential loss, or for results you rely on without checking them.',
        ]],
        ['Changes and contact', [
          `We may update these terms; for material changes we will tell you in the app. Questions: ${mail}.`,
        ]],
      ],
    },
    privacy: {
      title: 'Privacy Policy',
      intro: `This explains what ${who} collects when you use StudyBuddy, why, and the choices you have.`,
      blocks: [
        ['What we collect', [
          'Account details: your name, email address, role, school or institution, and a password stored only as a salted hash. If you sign in with Google or Apple we receive the name and email they share.',
          'Study content you create: library documents and the text we extract from them, flashcards, quiz attempts and scores, chat history, saved quizzes, classes, exams, assignments and results, and an optional profile picture.',
          'Usage and plan data: your subscription plan and trial dates, monthly AI usage, and the devices signed in to your account (device name, last active time).',
          'We do not use advertising or cross-app tracking, and the app contains no third-party analytics.',
        ]],
        ['How we use it', [
          'To run the app: sync your content across devices, grade assignments, show results to your teacher, send verification codes, and enforce plan limits. We do not sell personal data.',
        ]],
        ['AI processing', [
          'When you use an AI feature (quiz generation, chat, solver, photo scan, grading help), the text or image you submit and the instructions around it are sent to our AI provider to generate the answer. We send only what that request needs and do not use your content to train our own models.',
        ]],
        ['Who else sees it', [
          'Your teacher sees your name, email and results for classes you join. Classmates see your name and profile picture where the class lists members. Service providers act on our behalf: database hosting, email delivery, the AI provider, and Apple for purchases (we receive signed receipts, never your card details).',
          'We may disclose information when the law requires it.',
        ]],
        ['On your device', [
          'The app asks for the camera and photo library only when you choose to scan or upload, and for notification permission only if you turn on study reminders. Reminders are scheduled on your phone from data already on it.',
        ]],
        ['Retention and deletion', [
          'We keep your data while your account exists. Deleting your account in Profile → Security removes your profile, content, classes you own and sessions from our database; backups roll off within 30 days. Records Apple requires us to keep for purchases may remain.',
        ]],
        ['Your choices', [
          `You can edit your details in the app, turn reminders off, sign out of other devices, and delete your account. To ask for a copy of your data or raise a concern, write to ${mail}.`,
        ]],
        ['Children', [
          'StudyBuddy is aimed at students aged 13 and over. If you believe a younger child has created an account, contact us and we will remove it.',
        ]],
        ['Changes and contact', [
          `If this policy changes in a material way we will tell you in the app. Contact: ${mail}.`,
        ]],
      ],
    },
  };
}

function page(doc, key) {
  const body = doc.blocks
    .map(([h, ps]) => `<section><h2>${esc(h)}</h2>${ps.map((p) => `<p>${p}</p>`).join('')}</section>`)
    .join('');
  const cur = (k) => (k === key ? ' aria-current="page"' : '');
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(doc.title)} · StudyBuddy</title>
<style>
:root{--bg:#f7f8fa;--card:#fff;--ink:#111827;--muted:#6b7280;--line:#e5e7eb;--brand:#15803d}
@media(prefers-color-scheme:dark){:root{--bg:#0e1116;--card:#161b22;--ink:#e6edf3;--muted:#9aa4b2;--line:#262d36;--brand:#4ade80}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.65 -apple-system,BlinkMacSystemFont,"Segoe UI",Inter,Roboto,sans-serif}
main{max-width:720px;margin:0 auto;padding:48px 20px 80px}
nav{display:flex;gap:16px;font-size:14px;margin-bottom:32px}nav a{color:var(--muted);text-decoration:none}nav a[aria-current]{color:var(--ink);font-weight:600}
h1{font-size:32px;line-height:1.15;letter-spacing:-.02em;margin:0 0 8px}
.meta{color:var(--muted);font-size:14px;margin:0 0 24px}
.lead{font-size:17px}
section{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:20px 24px;margin-top:16px}
h2{font-size:18px;margin:0 0 8px;letter-spacing:-.01em}section p{margin:8px 0}
a{color:var(--brand)}
</style></head><body><main>
<nav aria-label="Legal"><a href="/terms"${cur('terms')}>Terms of Service</a><a href="/privacy"${cur('privacy')}>Privacy Policy</a></nav>
<h1>${esc(doc.title)}</h1>
<p class="meta">Last updated ${UPDATED}</p>
<p class="lead">${doc.intro}</p>
${body}
</main></body></html>`;
}

export function legalRouter() {
  const router = Router();
  const docs = documents();
  for (const key of ['terms', 'privacy']) {
    const html = page(docs[key], key);
    router.get(`/${key}`, (_req, res) => {
      res.set('Cache-Control', 'public, max-age=3600').type('html').send(html);
    });
  }
  return router;
}
