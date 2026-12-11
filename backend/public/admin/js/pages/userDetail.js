import { del, download, get, post, saveFile } from '../api.js';
import { asyncRegion, attempt, avatar, badge, btn, card, confirmDialog, copyButton, formDialog, kv, meter, mono, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { actionLabel, describeDetails, fmtDate, fmtDateTime, isForever, fmtMs, fmtNum, fmtTokens, PLAN_LABEL, relTime, ROLE_LABEL } from '../format.js';
import { planLabel, plansNow } from '../plansStore.js';
import { changePlanDialog } from './planDialog.js';
import { learningTitle, learningView } from './learning.js';
import { planBadge } from './users.js';

const STATUS_TEXT = {
  active: 'Active, renews automatically',
  cancelled: 'Won’t renew, runs until the end date',
  grace: 'Grace period (payment issue)',
  trial: 'Free trial',
  billing_retry: 'Billing issue, Apple is retrying',
  expired: 'Expired',
  revoked: 'Refunded or revoked',
  free: 'Free plan',
};

export default function userDetailPage({ params }) {
  const id = params.id;
  const region = asyncRegion({
    label: 'Loading account…',
    load: () => get(`/users/${id}`),
    view: (d) => {
      const students = d.user.role !== 'teacher';
      back.href = students ? '#/students' : '#/teachers';
      back.lastChild.textContent = students ? 'Students' : 'Teachers';
      return view(d, () => region.refresh());
    },
  });
  region.refresh();
  const back = h('a', { class: 'back-link', href: '#/students' }, icon('back', 16), 'Back');
  const el = h('div', null, back, region);
  el.destroy = () => region.dispose();
  return el;
}

function view(d, reload) {
  const { user, subscription: sub, ai } = d;
  const id = user.id;
  const run = async (fn, message) => {
    if (await attempt(fn, message)) reload();
  };

  // ───── actions ─────
  const suspend = () =>
    formDialog({
      title: 'Suspend this account?',
      description: `${user.email} is signed out everywhere right away and can’t sign in until you reinstate it. Their data is kept.`,
      fields: [{ name: 'reason', label: 'Reason', type: 'textarea', maxlength: 300, hint: 'Only admins see this.' }],
      submitLabel: 'Suspend account',
      danger: true,
      onSubmit: (v) => post(`/users/${id}/suspend`, { reason: v.reason }),
    }).then((ok) => {
      if (ok) {
        toast('Account suspended');
        reload();
      }
    });
  const unsuspend = () =>
    confirmDialog({ title: 'Reinstate this account?', message: `${user.email} will be able to sign in again.`, confirmLabel: 'Reinstate', onConfirm: () => post(`/users/${id}/unsuspend`) }).then((ok) => {
      if (ok) {
        toast('Account reinstated');
        reload();
      }
    });
  const revokeAll = () =>
    confirmDialog({ title: 'Sign out of every device?', message: 'They’ll need to sign in again on all their devices.', confirmLabel: 'Sign out everywhere', danger: true, onConfirm: () => post(`/users/${id}/revoke-sessions`) }).then((ok) => {
      if (ok) {
        toast('Signed out of all devices');
        reload();
      }
    });
  const remove = () =>
    formDialog({
      title: 'Delete this account?',
      description: 'This permanently removes the account and everything in it: library, quizzes, flashcards, classes and subscription record. It can’t be undone.',
      fields: [{ name: 'confirmEmail', label: `Type ${user.email} to confirm`, required: true, type: 'email' }],
      submitLabel: 'Delete permanently',
      danger: true,
      onSubmit: (v) => del(`/users/${id}`, { confirmEmail: v.confirmEmail }),
    }).then((ok) => {
      if (ok) {
        toast('Account deleted');
        location.hash = user.role === 'teacher' ? '#/teachers' : '#/students';
      }
    });

  const changePlan = () =>
    changePlanDialog({ userId: id, email: user.email, current: { plan: sub.plan, adminGranted: sub.adminGranted, expiresAt: sub.expiresAt } }).then((ok) => ok && reload());
  const revokeGrant = () =>
    confirmDialog({ title: 'End the granted plan now?', message: `${user.email} goes back to the Free plan immediately.`, confirmLabel: 'End plan', danger: true, onConfirm: () => post(`/users/${id}/subscription/revoke`) }).then((ok) => {
      if (ok) {
        toast('Granted plan ended');
        reload();
      }
    });
  const extendTrial = () =>
    formDialog({
      title: sub.trial.active ? 'Extend the trial' : 'Start a trial',
      description: sub.trial.active ? 'Adds days to the end of the current trial.' : `Starts a free ${planLabel(plansNow()?.trial?.plan ?? 'pro')} trial for this account.`,
      fields: [{ name: 'days', label: 'Days', type: 'number', value: '7', min: 1, max: 90, required: true, hint: 'Between 1 and 90.' }],
      submitLabel: sub.trial.active ? 'Extend trial' : 'Start trial',
      onSubmit: (v) => post(`/users/${id}/trial/extend`, { days: Number(v.days) }),
    }).then((ok) => {
      if (ok) {
        toast('Trial updated');
        reload();
      }
    });
  const resetTrial = () =>
    confirmDialog({ title: 'Offer the free trial again?', message: 'Clears their trial so the app offers it once more. Only possible if they never had a paid plan.', confirmLabel: 'Reset trial', onConfirm: () => post(`/users/${id}/trial/reset`) }).then((ok) => {
      if (ok) {
        toast('Trial reset');
        reload();
      }
    });

  const blockAi = () =>
    formDialog({
      title: 'Block AI for this user?',
      description: 'They keep their account but quiz generation and AI chat stop working for them.',
      fields: [{ name: 'reason', label: 'Reason', type: 'textarea', maxlength: 300 }],
      submitLabel: 'Block AI',
      danger: true,
      onSubmit: (v) => post(`/users/${id}/ai/block`, { blocked: true, reason: v.reason }),
    }).then((ok) => {
      if (ok) {
        toast('AI blocked');
        reload();
      }
    });
  const allowAi = () => run(() => post(`/users/${id}/ai/block`, { blocked: false }), 'AI allowed again');
  const resetQuota = () =>
    confirmDialog({ title: 'Reset this month’s AI quota?', message: `Gives back the ${fmtNum(ai.quizUsed)} quiz generation${ai.quizUsed === 1 ? '' : 's'} used so far this month.`, confirmLabel: 'Reset quota', onConfirm: () => post(`/users/${id}/ai/reset-quota`) }).then((ok) => {
      if (ok) {
        toast('Quota reset');
        reload();
      }
    });
  const exportData = async (button) => {
    button.disabled = true;
    try {
      const { blob, name } = await download(`/users/${id}/export`);
      saveFile(blob, name === 'download.csv' ? `studybuddy-${id}.json` : name);
      toast('Export downloaded');
    } catch (e) {
      toast(e.message, 'error');
    } finally {
      button.disabled = false;
    }
  };
  const signOutDevice = (s) =>
    confirmDialog({ title: 'Sign out this device?', message: s.device, confirmLabel: 'Sign out', danger: true, onConfirm: () => del(`/users/${id}/sessions/${s.id}`) }).then((ok) => {
      if (ok) {
        toast('Device signed out');
        reload();
      }
    });

  // ───── header ─────
  const name = user.name || user.email.split('@')[0];
  const badges = [badge(ROLE_LABEL[user.role] ?? user.role, 'neutral'), planBadge(sub.plan)];
  if (user.suspended) badges.push(badge('Suspended', 'danger', 'ban'));
  if (!user.emailVerified) badges.push(badge('Email not verified', 'warn'));
  if (user.aiBlocked) badges.push(badge('AI blocked', 'warn', 'sparkles'));
  if (user.locked) badges.push(badge('Sign-in locked', 'warn', 'lock'));

  const header = h(
    'header',
    { class: 'user-head' },
    avatar(user.name, user.email, 56),
    h('div', { class: 'user-head-text' }, h('h1', { class: 'page-title' }, name), h('p', { class: 'page-sub' }, user.email), h('div', { class: 'badge-row' }, badges)),
    h(
      'div',
      { class: 'page-actions' },
      user.locked ? btn('Unlock sign-in', { icon: 'unlock', onclick: () => run(() => post(`/users/${id}/unlock`), 'Sign-in unlocked') }) : null,
      btn('Export data', { icon: 'download', onclick: (e) => exportData(e.currentTarget), title: 'Everything this account has stored, as one JSON file' }),
      btn('Sign out everywhere', { icon: 'logout', onclick: revokeAll, disabled: d.sessions.length === 0 }),
      user.suspended ? btn('Reinstate', { icon: 'shield', variant: 'primary', onclick: unsuspend }) : btn('Suspend', { icon: 'ban', onclick: suspend }),
      btn('Delete', { icon: 'trash', variant: 'danger', onclick: remove }),
    ),
  );

  const suspendedNote = user.suspended
    ? h('div', { class: 'callout callout-danger', role: 'status' }, icon('ban', 18), h('p', null, h('strong', null, `Suspended ${fmtDateTime(user.suspendedAt)}. `), user.suspendedReason || 'No reason was recorded.'))
    : null;

  // ───── account ─────
  const methods = [user.hasPassword ? 'Password' : null, user.googleLinked ? 'Google' : null].filter(Boolean).join(' · ') || '—';
  const account = card(
    { title: 'Account' },
    kv([
      ['User ID', h('span', { class: 'inline' }, mono(user.id), copyButton(user.id, 'Copy user ID'))],
      ['Role', ROLE_LABEL[user.role] ?? user.role],
      ['Email', user.emailVerified ? h('span', { class: 'inline' }, user.email, badge('Verified', 'success', 'check')) : h('span', { class: 'inline' }, user.email, badge('Not verified', 'warn'))],
      ['Sign-in methods', methods],
      ['Joined', `${fmtDate(user.createdAt)} (${relTime(user.createdAt)})`],
      user.institution ? ['Institution', user.institution] : null,
      user.affiliation ? ['Affiliation', user.affiliation] : null,
      user.studyGoal ? ['Study goal', user.studyGoal] : null,
      user.dailyGoalMinutes ? ['Daily target', `${user.dailyGoalMinutes} min`] : null,
      user.subjects?.length ? ['Subjects', user.subjects.join(', ')] : null,
    ]),
  );

  // ───── plan ─────
  const source = sub.adminGranted ? 'Admin grant' : sub.source === 'apple' ? 'App Store' : sub.source === 'trial' ? 'Free trial' : '—';
  const endDate = sub.source === 'trial' ? sub.trial.endsAt : sub.expiresAt;
  const trialLine = sub.trial.active
    ? `${sub.trial.daysLeft} day${sub.trial.daysLeft === 1 ? '' : 's'} left, ends ${fmtDate(sub.trial.endsAt)}`
    : sub.trial.expired
      ? `Ended ${fmtDate(sub.trial.endsAt)}`
      : sub.trial.eligible
        ? 'Not started, eligible'
        : 'Not available';
  const paidByApple = sub.source === 'apple' && !sub.adminGranted;
  const plan = card(
    { title: 'Plan & trial' },
    kv([
      ['Plan', h('span', { class: 'inline' }, planBadge(sub.plan), sub.plan === 'free' ? null : `${PLAN_LABEL[sub.plan] ?? sub.plan} access`)],
      ['Status', sub.adminGranted ? 'Given by an admin' : (STATUS_TEXT[sub.status] ?? sub.status)],
      ['Source', source],
      endDate ? [sub.autoRenew ? 'Renews' : 'Ends', isForever(endDate) ? 'No end date' : `${fmtDate(endDate)} (${relTime(endDate)})`] : null,
      sub.environment && sub.environment !== 'admin' ? ['Environment', sub.environment] : null,
      sub.pendingPlan ? ['Switching to', PLAN_LABEL[sub.pendingPlan] ?? sub.pendingPlan] : null,
      ['Trial', trialLine],
    ]),
    paidByApple ? h('p', { class: 'hint' }, 'Billed by Apple. Refunds, cancellations and plan changes happen in the App Store.') : null,
    h(
      'div',
      { class: 'btn-row' },
      btn('Change plan', { icon: 'gift', size: 'sm', variant: 'primary', onclick: changePlan, disabled: paidByApple, title: paidByApple ? 'This user pays through the App Store, so Apple controls the plan' : undefined }),
      sub.adminGranted ? btn('End granted plan', { icon: 'x', size: 'sm', onclick: revokeGrant }) : null,
      btn(sub.trial.active ? 'Extend trial' : 'Start trial', { icon: 'clock', size: 'sm', onclick: extendTrial, disabled: paidByApple }),
      sub.trial.startedAt && !sub.plan ? btn('Reset trial', { icon: 'refresh', size: 'sm', onclick: resetTrial }) : null,
    ),
  );

  // ───── AI ─────
  const recent = ai.recent?.length
    ? h(
        'ul',
        { class: 'rows rows-tight' },
        ai.recent.map((c) =>
          h(
            'li',
            null,
            h(
              'div',
              { class: 'row-item' },
              h('span', { class: 'row-icon' }, icon(c.ok ? 'circleCheck' : 'alert', 16)),
              h('span', { class: 'row-text' }, h('strong', null, c.ok ? c.model || 'AI answer' : `Failed (${c.errorCode || 'error'})`), h('small', null, `${relTime(c.at)} · ${c.ok ? `${fmtTokens(c.tokens)} tokens · ` : ''}${fmtMs(c.latencyMs)}`)),
            ),
          ),
        ),
      )
    : null;

  const aiCard = card(
    { title: 'AI usage', subtitle: `This month · resets ${fmtDate(ai.resetsAt)}` },
    h(
      'div',
      { class: 'usage' },
      h('div', { class: 'usage-row' }, h('span', null, 'Quiz & set generations'), h('strong', null, `${fmtNum(ai.quizUsed)} of ${fmtNum(ai.quizLimit)}`)),
      meter(ai.quizUsed, ai.quizLimit, { label: 'Quiz and question set generations used this month' }),
      ai.setsUsed ? h('p', { class: 'hint' }, `${fmtNum(ai.setsUsed)} of them ${ai.setsUsed === 1 ? 'was a question set' : 'were question sets'}.`) : null,
      h('div', { class: 'usage-row' }, h('span', null, 'Chat answers'), h('strong', null, fmtNum(ai.chatCalls))),
      h('div', { class: 'usage-row' }, h('span', null, 'Tokens used'), h('strong', null, fmtTokens(ai.tokens))),
      ai.errors ? h('div', { class: 'usage-row' }, h('span', null, 'Failed AI requests'), h('strong', null, fmtNum(ai.errors))) : null,
      h('div', { class: 'usage-row' }, h('span', null, 'AI access'), user.aiBlocked ? badge('Blocked', 'warn', 'ban') : badge('Allowed', 'success', 'check')),
    ),
    h('div', { class: 'btn-row' }, user.aiBlocked ? btn('Allow AI', { icon: 'check', size: 'sm', onclick: allowAi }) : btn('Block AI', { icon: 'ban', size: 'sm', onclick: blockAi }), btn('Reset quota', { icon: 'refresh', size: 'sm', onclick: resetQuota, disabled: ai.quizUsed === 0 })),
    recent ? h('h3', { class: 'subhead' }, 'Latest AI requests') : null,
    recent,
  );

  // ───── activity ─────
  const act = d.activity;
  const activity = card(
    { title: 'App activity', subtitle: act.trackedSince ? `Counted since ${fmtDate(act.trackedSince)}` : 'Not counted yet' },
    h(
      'div',
      { class: 'mini-stats' },
      [['Days active this week', act.daysThisWeek], ['Days active this month', act.daysThisMonth], ['Days active in total', act.daysTotal]].map(([k, v]) => h('div', { class: 'mini-stat' }, h('strong', null, fmtNum(v)), h('span', null, k))),
    ),
    h('p', { class: 'hint' }, `Last seen ${act.lastSeenAt ? relTime(act.lastSeenAt) : d.sessions[0] ? relTime(d.sessions[0].lastUsedAt) : 'never'}. A day counts when they open the app.`),
  );

  // ───── sessions ─────
  const sessions = card(
    { title: 'Signed-in devices', subtitle: `${d.sessions.length} active` },
    d.sessions.length === 0
      ? h('p', { class: 'muted' }, 'Not signed in anywhere.')
      : h(
          'ul',
          { class: 'rows' },
          d.sessions.map((s) =>
            h('li', null, h('div', { class: 'row-item' }, h('span', { class: 'row-icon' }, icon('phone', 16)), h('span', { class: 'row-text' }, h('strong', null, s.device), h('small', null, `Last used ${relTime(s.lastUsedAt)} · signed in ${fmtDate(s.createdAt)}`)), btn('Sign out', { size: 'sm', onclick: () => signOutDevice(s) }))),
          ),
        ),
  );

  // ───── content ─────
  const c = d.content;
  const teacher = user.role === 'teacher';
  const counts = teacher
    ? [
        ['Library items', c.docs, `#/library?owner=${id}`],
        ['Question papers', c.questionPapers, `#/questions?kind=papers&owner=${id}`],
        ['Bank questions', c.bankQuestions, `#/questions?kind=bank&owner=${id}`],
        ['Classes taught', c.classes, `#/classes?teacher=${id}`],
        ['Exams', c.exams],
        ['Chat messages', c.chats],
      ]
    : [
        ['Library items', c.docs, `#/library?owner=${id}`],
        ['Question sets', c.questionSets, `#/questions?kind=sets&owner=${id}`],
        ['Saved quizzes', c.quizzes],
        ['Quiz attempts', c.attempts],
        ['Class tests done', c.examsTaken],
        ['Flashcards', c.flashcards],
        ['Study sessions', c.studySessions],
        ['Chat messages', c.chats],
        ['Classes joined', c.enrolled],
      ];
  const content = card(
    { title: 'Content', subtitle: 'Linked numbers open the full list' },
    h(
      'div',
      { class: 'mini-stats' },
      counts.map(([k, v, href]) =>
        href && v
          ? h('a', { class: 'mini-stat mini-stat-link', href, 'aria-label': `${k}: ${fmtNum(v)}. Open the list` }, h('strong', null, fmtNum(v)), h('span', null, k, icon('right', 12)))
          : h('div', { class: 'mini-stat' }, h('strong', null, fmtNum(v ?? 0)), h('span', null, k)),
      ),
    ),
  );

  const learning = card({ title: learningTitle(d.learning) }, learningView(d.learning, id));

  // ───── history ─────
  const history = card(
    { title: 'Admin actions on this account' },
    d.history.length === 0
      ? h('p', { class: 'muted' }, 'No admin has changed this account.')
      : h('ul', { class: 'timeline' }, d.history.map((a) => h('li', null, h('span', { class: 'timeline-dot' }), h('div', null, h('p', { class: 'timeline-text' }, h('strong', null, actionLabel(a.action)), describeDetails(a.action, a.details) ? ` · ${describeDetails(a.action, a.details)}` : ''), h('p', { class: 'timeline-meta' }, `${a.admin} · ${fmtDateTime(a.at)}`))))),
  );
  const events = card(
    { title: 'Billing events' },
    d.subscriptionEvents.length === 0
      ? h('p', { class: 'muted' }, 'No subscription activity yet.')
      : h('ul', { class: 'timeline' }, d.subscriptionEvents.map((e) => h('li', null, h('span', { class: 'timeline-dot' }), h('div', null, h('p', { class: 'timeline-text' }, h('strong', null, e.type), e.subtype ? ` · ${e.subtype}` : ''), h('p', { class: 'timeline-meta' }, `${e.source} · ${fmtDateTime(e.at)}`))))),
  );

  return h('div', { class: 'stack-lg' }, header, suspendedNote, h('div', { class: 'grid-2 grid-top' }, h('div', { class: 'stack-lg' }, account, sessions, history), h('div', { class: 'stack-lg' }, plan, aiCard, learning, activity, content, events)));
}
