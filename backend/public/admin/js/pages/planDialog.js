import { get, post, ApiError } from '../api.js';
import { avatar, btn, confirmDialog, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { fmtDate, fmtNum, isForever, PLAN_LABEL, relTime } from '../format.js';
import { activePaidPlans, ensurePlans, paidNames, plansNow } from '../plansStore.js';
import { openSheet } from '../sheet.js';

// What a tile says when the plan has no description of its own.
const BUILT_IN_TEXT = {
  free: 'Basic limits, no payment',
  pro: 'Higher limits for daily study',
  max: 'Highest limits, every feature',
};

/** Free, then every plan that can be given out. A person on an archived plan still sees it, so the dialog can show where they are. */
function planChoices(currentPlan) {
  const all = plansNow()?.plans;
  if (!all) {
    return ['free', 'pro', 'max'].map((id) => ({ value: id, title: PLAN_LABEL[id], text: BUILT_IN_TEXT[id] }));
  }
  const offered = [all.find((p) => p.free), ...activePaidPlans()].filter(Boolean);
  const held = all.find((p) => p.id === currentPlan && !offered.includes(p));
  if (held) offered.push(held);
  return offered.map((p) => ({
    value: p.id,
    title: p.name,
    text: p.description || BUILT_IN_TEXT[p.id] || `${fmtNum(p.limits.aiQuizzesPerMonth)} AI quizzes a month`,
    archived: !p.active,
  }));
}
const SOURCE_LABEL = { admin: 'Admin grant', apple: 'App Store', trial: 'Free trial' };
const PRESETS = [
  { label: '30 days', days: 30 },
  { label: '90 days', days: 90 },
  { label: '1 year', days: 365 },
];
const NOTE_MAX = 200;
const YEARS_AHEAD = 10;

const pad = (n) => String(n).padStart(2, '0');
const toInput = (d) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
const inDays = (n) => {
  const d = new Date();
  d.setDate(d.getDate() + n);
  return toInput(d);
};
// the chosen day counts up to its last minute, in the admin's own time zone
const endOfDay = (value) => {
  const [y, m, d] = value.split('-').map(Number);
  return new Date(y, m - 1, d, 23, 59, 59);
};

/**
 * The one place an admin picks which plan someone has, as a panel on the right.
 * `current` is { plan, adminGranted, expiresAt, source?, autoRenew? }; `name` is optional.
 * A person paying through the App Store is read-only (Apple owns that subscription).
 * Resolves true when the plan was changed.
 */
export async function changePlanDialog({ userId, email, name, current }) {
  await ensurePlans();
  const sheet = openSheet({ label: 'Manage subscription' });
  manage(sheet, { userId, email, name, current });
  return sheet.closed;
}

/** "Grant plan": find a user first, then the same panel. Resolves true when a plan was set. */
export async function grantPlanDialog() {
  await ensurePlans();
  const sheet = openSheet({ label: 'Grant a plan' });
  pickUser(sheet);
  return sheet.closed;
}

// ───────── Step 1 (grant only): find the person ─────────

function pickUser(sheet) {
  const results = h('ul', { class: 'picker-results sheet-results' });
  const status = h('p', { class: 'hint', 'aria-live': 'polite' }, 'Type at least two letters of a name or email.');
  let timer;
  let seq = 0;

  async function choose(u) {
    sheet.render({ body: h('div', { class: 'sheet-loading' }, h('span', { class: 'spinner' }), h('span', null, `Loading ${u.email}…`)), foot: [] });
    try {
      const d = await get(`/users/${u.id}`);
      const s = d.subscription;
      manage(sheet, {
        userId: u.id,
        email: d.user.email,
        name: d.user.name,
        current: { plan: s.plan, adminGranted: s.adminGranted, expiresAt: s.expiresAt, source: s.source, autoRenew: s.autoRenew },
        onBack: () => pickUser(sheet),
      });
    } catch (e) {
      toast(e instanceof ApiError ? e.message : 'Couldn’t load that user.', 'error');
      pickUser(sheet);
    }
  }

  async function search(q) {
    const mine = ++seq;
    results.replaceChildren();
    if (q.length < 2) {
      status.textContent = 'Type at least two letters of a name or email.';
      return;
    }
    status.textContent = 'Searching…';
    try {
      const d = await get('/users', { q, pageSize: 8 });
      if (mine !== seq) return;
      status.textContent = d.items.length ? `${d.total} ${d.total === 1 ? 'person' : 'people'} found${d.total > d.items.length ? ', showing the first ' + d.items.length : ''}.` : '';
      if (!d.items.length) results.append(h('li', { class: 'picker-none' }, 'No one matches that search.'));
      for (const u of d.items) {
        results.append(
          h(
            'li',
            null,
            h(
              'button',
              { type: 'button', class: 'picker-item', onclick: () => choose(u) },
              avatar(u.name, u.email, 32),
              h('span', null, h('strong', null, u.name || u.email.split('@')[0]), h('small', null, u.email)),
              h('span', { class: 'picker-plan' }, PLAN_LABEL[u.plan] ?? u.plan),
            ),
          ),
        );
      }
    } catch (e) {
      if (mine !== seq) return;
      status.textContent = e instanceof ApiError ? e.message : 'Search failed. Try again.';
    }
  }

  const input = h('input', {
    id: 'grant-user', class: 'input input-search', type: 'search', placeholder: 'Search name or email', autocomplete: 'off', spellcheck: 'false',
    oninput: (e) => {
      clearTimeout(timer);
      const q = e.target.value.trim();
      timer = setTimeout(() => search(q), 250);
    },
  });
  sheet.render({
    head: h('div', { class: 'sheet-intro' }, h('p', null, `Pick who gets the plan. ${paidNames()} given here need no payment and can be ended at any time.`)),
    body: h('div', { class: 'sheet-section' }, h('label', { class: 'sheet-label', for: 'grant-user' }, 'Find a user'), h('label', { class: 'search sheet-search' }, icon('search', 16), input), status, results),
    foot: [],
  });
  input.focus();
}

// ───────── Step 2: the plan itself ─────────

function describeCurrent(c) {
  const plan = PLAN_LABEL[c.plan] ?? c.plan;
  if (!c.plan || c.plan === 'free') return 'Current: Free';
  const bits = [`Current: ${plan}${c.source && SOURCE_LABEL[c.source] ? ` (${SOURCE_LABEL[c.source]})` : ''}`];
  if (c.source !== 'trial') bits.push(c.autoRenew ? 'Renews automatically' : 'Won’t renew');
  return bits.join(' • ');
}

// The tag on the tile of the plan the user has now (tiles are narrow, so it stays short).
const currentTag = (c) => (c.source === 'trial' && c.plan !== 'free' ? 'Current · trial' : 'Current');

function manage(sheet, { userId, email, name, current, onBack }) {
  const apple = current.source === 'apple' && !current.adminGranted;
  const choices = planChoices(current.plan);
  const initialPlan = current.plan && choices.some((c) => c.value === current.plan) ? current.plan : 'free';
  const grantEnd = current.adminGranted && current.expiresAt && new Date(current.expiresAt) > new Date() ? current.expiresAt : null;
  const initialForever = grantEnd ? isForever(grantEnd) : false;
  const initialDate = grantEnd && !initialForever ? toInput(new Date(grantEnd)) : inDays(30);

  const form = { plan: initialPlan, forever: initialForever, date: initialDate, note: '' };
  const endKey = () => (form.plan === 'free' ? null : form.forever ? 'forever' : form.date);
  const initialEndKey = initialPlan === 'free' ? null : initialForever ? 'forever' : initialDate;

  // ── header
  const endsLine = current.expiresAt && current.plan !== 'free' && current.source !== 'apple' ? (isForever(current.expiresAt) ? 'No end date' : `${current.source === 'trial' ? 'Trial ends' : 'Ends'} ${fmtDate(current.expiresAt)} (${relTime(current.expiresAt)})`) : null;
  const head = h(
    'div',
    { class: 'sheet-user' },
    avatar(name, email, 48),
    h(
      'div',
      { class: 'sheet-user-text' },
      h('strong', null, name || email.split('@')[0]),
      h('span', null, email),
      h('span', { class: 'sheet-current' }, describeCurrent(current)),
      endsLine ? h('span', { class: 'sheet-current-sub' }, endsLine) : null,
    ),
    onBack ? btn('Change user', { variant: 'ghost', size: 'sm', onclick: onBack }) : null,
  );

  if (apple) {
    sheet.render({
      head,
      body: h(
        'div',
        { class: 'sheet-section' },
        h('div', { class: 'callout callout-info', role: 'status' }, icon('info', 18), h('p', null, h('strong', null, 'Paid through the App Store. '), 'Apple controls this subscription, so its plan and dates can’t be changed here. The user manages it in their Apple subscriptions.')),
        h('a', { class: 'link sheet-link', href: `#/users/${userId}`, onclick: () => sheet.close(false) }, 'Open the account'),
      ),
      foot: btn('Close', { onclick: () => sheet.close(false) }),
    });
    sheet.focus();
    return;
  }

  // ── plan tiles
  const tiles = choices.map((p) => {
    const input = h('input', {
      type: 'radio', name: 'sheet-plan', value: p.value, checked: p.value === form.plan,
      onchange: () => {
        form.plan = p.value;
        paint();
      },
    });
    const held = p.value === initialPlan ? currentTag(current) : null;
    const tile = h(
      'label',
      { class: `sheet-choice${held ? ' is-current' : ''}` },
      input,
      h('span', { class: 'sheet-choice-body' }, held ? h('span', { class: 'sheet-choice-tag' }, held) : null, h('strong', null, p.title), h('small', null, p.archived ? `Disabled. ${p.text}` : p.text)),
      h('span', { class: 'sheet-radio', 'aria-hidden': 'true' }, icon('check', 14)),
    );
    return { p, input, tile };
  });
  const tileGroup = h('div', { class: 'sheet-choices', role: 'radiogroup', 'aria-label': 'Plan' }, tiles.map((t) => t.tile));

  // ── end date
  const dateInput = h('input', {
    id: 'sheet-until', class: 'input', type: 'date', value: form.date, min: inDays(0), max: inDays(365 * YEARS_AHEAD),
    oninput: (e) => {
      form.date = e.target.value;
      form.forever = false;
      paint();
    },
  });
  const presets = PRESETS.map((p) =>
    h('button', { type: 'button', class: 'chip-btn', onclick: () => {
      form.date = inDays(p.days);
      form.forever = false;
      paint();
    } }, p.label),
  );
  const foreverBtn = h('button', { type: 'button', class: 'chip-btn', 'aria-pressed': 'false', onclick: () => {
    form.forever = !form.forever;
    paint();
  } }, 'No end date');
  const endHint = h('p', { class: 'hint', 'aria-live': 'polite' });
  const endSection = h('div', { class: 'sheet-section' }, h('label', { class: 'sheet-label', for: 'sheet-until' }, 'Grant expires on'), dateInput, h('div', { class: 'chip-row' }, presets, foreverBtn), endHint);

  // ── note
  const noteCount = h('span', { class: 'sheet-count' }, `0/${NOTE_MAX}`);
  const note = h('textarea', {
    id: 'sheet-note', class: 'input', rows: 3, maxlength: NOTE_MAX, placeholder: 'Why you are changing this (kept in the audit log)',
    oninput: (e) => {
      form.note = e.target.value;
      noteCount.textContent = `${e.target.value.length}/${NOTE_MAX}`;
      paint();
    },
  });
  const noteSection = h('div', { class: 'sheet-section' }, h('div', { class: 'sheet-label-row' }, h('label', { class: 'sheet-label', for: 'sheet-note' }, 'Reason / note ', h('span', { class: 'optional' }, '(optional)')), noteCount), note);

  const errorBox = h('p', { class: 'form-error', role: 'alert', hidden: true });

  // ── footer
  const save = h('button', { class: 'btn btn-primary', type: 'button', onclick: () => submit() }, h('span', null, 'Save changes'));
  const revoke = grantEnd
    ? h('button', { class: 'btn btn-danger-outline', type: 'button', onclick: () => revokeGrant() }, icon('ban', 16), h('span', null, 'Revoke grant'))
    : null;
  const cancel = btn('Cancel', { onclick: () => sheet.close(false) });

  function dateProblem() {
    if (form.plan === 'free' || form.forever) return null;
    if (!form.date) return 'Pick the last day of access.';
    const d = endOfDay(form.date);
    if (Number.isNaN(d.getTime()) || d < new Date()) return 'Pick a date that hasn’t passed yet.';
    if (form.date > inDays(365 * YEARS_AHEAD)) return `Pick a date within ${YEARS_AHEAD} years, or choose “No end date”.`;
    return null;
  }

  function paint(keepError = false) {
    for (const t of tiles) t.tile.classList.toggle('is-selected', t.p.value === form.plan);
    const paid = form.plan !== 'free';
    endSection.hidden = !paid;
    dateInput.disabled = form.forever;
    foreverBtn.setAttribute('aria-pressed', String(form.forever));
    if (dateInput.value !== form.date) dateInput.value = form.date;
    const problem = dateProblem();
    if (!paid) endHint.textContent = '';
    else if (problem) endHint.textContent = problem;
    else if (form.forever) endHint.textContent = 'Access never expires on its own. You can still revoke it at any time.';
    else {
      const iso = endOfDay(form.date).toISOString();
      endHint.textContent = `Access ends ${fmtDate(iso)} (${relTime(iso)}). Nothing renews automatically.`;
    }
    endHint.classList.toggle('hint-error', Boolean(paid && problem));
    const dirty = form.plan !== initialPlan || endKey() !== initialEndKey || form.note.trim() !== '';
    save.disabled = !dirty || Boolean(problem);
    save.firstChild.textContent = form.plan === 'free' && initialPlan !== 'free' ? 'Move to Free' : 'Save changes';
    if (!keepError) errorBox.hidden = true;
  }

  async function submit() {
    const body = { plan: form.plan, note: form.note.trim() };
    if (form.plan !== 'free') {
      if (form.forever) body.forever = true;
      // an untouched end date on a running grant is left alone, so it keeps its exact end time
      else if (!(grantEnd && form.date === initialDate)) body.until = endOfDay(form.date).toISOString();
    }
    sheet.busy = true;
    save.disabled = true;
    cancel.disabled = true;
    if (revoke) revoke.disabled = true;
    save.prepend(h('span', { class: 'spinner spinner-sm', 'aria-hidden': 'true' }));
    try {
      await post(`/users/${userId}/subscription/set`, body);
      sheet.busy = false;
      toast(form.plan === 'free' ? 'Moved to the Free plan' : 'Plan updated');
      sheet.close(true);
    } catch (e) {
      sheet.busy = false;
      save.querySelector('.spinner')?.remove();
      cancel.disabled = false;
      if (revoke) revoke.disabled = false;
      errorBox.textContent = e instanceof ApiError ? e.message : 'Something went wrong. Try again.';
      errorBox.hidden = false;
      paint(true);
    }
  }

  async function revokeGrant() {
    const ok = await confirmDialog({
      title: 'End the granted plan now?',
      message: `${email} goes back to the Free plan immediately.`,
      confirmLabel: 'Revoke grant',
      danger: true,
      onConfirm: () => post(`/users/${userId}/subscription/revoke`),
    });
    if (ok) {
      toast('Granted plan ended');
      sheet.close(true);
    }
  }

  sheet.render({
    head,
    body: h(
      'div',
      { class: 'sheet-form' },
      h('div', { class: 'sheet-section' }, h('div', { class: 'sheet-label-row' }, h('span', { class: 'sheet-label' }, 'Subscription type'), h('span', { class: 'sheet-label-note' }, 'Plan')), tileGroup),
      endSection,
      noteSection,
      errorBox,
    ),
    foot: [revoke, h('span', { class: 'sheet-foot-spacer' }), cancel, save],
  });
  paint();
  sheet.focus();
}
