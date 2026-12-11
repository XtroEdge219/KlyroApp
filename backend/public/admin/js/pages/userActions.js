import { del, get, post } from '../api.js';
import { attempt, confirmDialog, formDialog, toast } from '../components.js';
import { changePlanDialog } from './planDialog.js';

// Account actions shared by the Users table menu and the side panel. Each resolves to true when
// something changed (so the caller can reload) and shows its own toast.

export async function copyText(text, message) {
  try {
    await navigator.clipboard.writeText(text);
    toast(message);
  } catch {
    toast('Copy isn’t available in this browser.', 'error');
  }
}

export async function suspendUser({ id, email }) {
  const ok = await formDialog({
    title: 'Suspend this account?',
    description: `${email} is signed out everywhere right away and can’t sign in until you reinstate it. Their data is kept.`,
    fields: [{ name: 'reason', label: 'Reason', type: 'textarea', maxlength: 300, hint: 'Only admins see this.' }],
    submitLabel: 'Suspend account',
    danger: true,
    onSubmit: (v) => post(`/users/${id}/suspend`, { reason: v.reason }),
  });
  if (ok) toast('Account suspended');
  return ok;
}

const DELETES = {
  teacher: 'their classes (students lose access to them), exams and results, lesson plans, question papers',
  student: 'their library, quizzes, flashcards, test results, class memberships',
};

/** Permanently removes the account after the admin types its email. The server cancels a card subscription first. */
export async function deleteUser({ id, email, role }) {
  let appStoreRenews = false;
  const ok = await formDialog({
    title: 'Delete this account?',
    description: `This permanently removes ${email} and everything in it: ${DELETES[role] ?? DELETES.student} and the subscription record. A card subscription is cancelled. It can’t be undone; suspend the account instead if you may need it back.`,
    fields: [{ name: 'confirmEmail', label: 'Type the account’s email to confirm', type: 'email', required: true, placeholder: email, maxlength: 254 }],
    submitLabel: 'Delete permanently',
    danger: true,
    onSubmit: async (v) => {
      appStoreRenews = (await del(`/users/${id}`, { confirmEmail: v.confirmEmail.trim() })).appStoreRenews;
    },
  });
  if (ok) {
    toast('Account deleted');
    if (appStoreRenews) toast('Their App Store subscription keeps renewing until they cancel it in their Apple ID settings.', 'error');
  }
  return ok;
}

export async function reinstateUser({ id, email }) {
  const ok = await confirmDialog({ title: 'Reinstate this account?', message: `${email} will be able to sign in again.`, confirmLabel: 'Reinstate', onConfirm: () => post(`/users/${id}/unsuspend`) });
  if (ok) toast('Account reinstated');
  return ok;
}

/** Emails the user a password-reset code (the same one "Forgot password" sends). */
export async function sendPasswordReset({ id, email }) {
  let devCode;
  const ok = await confirmDialog({
    title: 'Send a password reset code?',
    message: `${email} gets an email with a 6-digit code to choose a new password. Their current password keeps working until they use it.`,
    confirmLabel: 'Send code',
    onConfirm: async () => {
      devCode = (await post(`/users/${id}/send-reset`)).devCode;
    },
  });
  if (ok) toast(devCode ? `Code created (no email server here): ${devCode}` : `Reset code sent to ${email}`);
  return ok;
}

/** Opens the plan dialog for [id]. Pass the loaded user detail when you already have it. */
export async function changePlanFor({ id, email }, detail) {
  const d = detail ?? (await attempt(() => get(`/users/${id}`)));
  if (!d || d === true) return false;
  const sub = d.subscription;
  if (sub.source === 'apple' && !sub.adminGranted) {
    toast('This user pays through the App Store, so Apple controls the plan.', 'error');
    return false;
  }
  return changePlanDialog({ userId: id, email, current: { plan: sub.plan, adminGranted: sub.adminGranted, expiresAt: sub.expiresAt } });
}
