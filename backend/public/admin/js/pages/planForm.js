import { ApiError, get, post, put } from '../api.js';
import { avatar, btn, errorBlock, loadingBlock, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { dropdown } from '../dropdown.js';
import { fmtDate, fmtNum, PLAN_LABEL, relTime } from '../format.js';
import { invalidate, loadPlans } from '../plansStore.js';
import { openSheet } from '../sheet.js';
import { LIMIT_GROUPS, LIMIT_UNIT } from './planKit.js';

// The create / edit form, as a side sheet: long, scrolling, with a fixed Save bar.
// Rules mirror the server's, so mistakes show while typing; the server still has the last word
// and its message (a taken name, a product id in use...) appears inside the form.

const NAME_MAX = 24;
const DESC_MAX = 160;
const FEATURE_MAX = 80;
const FEATURES_MAX = 8;
const MAX_PRICE = { monthly: 1000, yearly: 10_000 };
const RESERVED = new Set(['free', 'trial', 'all', 'none', 'paid', 'new', 'options', 'trial-settings']);
const PRODUCT_ID = /^[A-Za-z0-9][A-Za-z0-9._-]*$/;

// What a limit does, in the words an admin needs (the label itself comes from the server).
const LIMIT_HELP = {
  maxContextChars: 'How much text from a person’s files and notes is sent to the AI for one quiz.',
  maxHardDifficulty: 'Lets people pick the Hard difficulty when they make a quiz.',
  canRegenerate: 'Lets people regenerate a quiz they already made.',
  adFree: 'Hides ads in the app.',
  priorityAi: 'Quizzes with several files are processed faster.',
};

const MEMBERS_MAX = 50;
const MEMBER_YEARS_AHEAD = 10;
const MEMBER_PRESETS = [
  { label: '30 days', days: 30 },
  { label: '90 days', days: 90 },
  { label: '1 year', days: 365 },
];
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

const slug = (text) => text.toLowerCase().replace(/[^a-z0-9]/g, '').replace(/^[0-9]+/, '').slice(0, 20);

function withUnit(input, unit) {
  return h('div', { class: 'input-unit' }, input, h('span', { class: 'unit', 'aria-hidden': 'true' }, unit));
}

/**
 * Opens the form. Pass `id` to edit that plan, nothing to create a new one.
 * Resolves with the saved plan (the server's full view of it), or null if the sheet was closed.
 */
export async function openPlanForm({ id = null } = {}) {
  const sheet = openSheet({ label: id ? 'Edit plan' : 'New plan', wide: true });
  async function start() {
    sheet.render({ body: loadingBlock('Loading the plan…'), foot: [] });
    try {
      const [catalog, plan] = await Promise.all([loadPlans({ fresh: true }), id ? get(`/plans/${id}`) : null]);
      build(sheet, { catalog, plan });
    } catch (e) {
      sheet.render({ body: errorBlock(e, start), foot: [h('span', { class: 'sheet-foot-spacer' }), btn('Close', { onclick: () => sheet.close(null) })] });
    }
  }
  start();
  return sheet.closed.then((r) => r || null);
}

function build(sheet, { catalog, plan }) {
  const rules = catalog.limitRules;
  const edit = Boolean(plan);
  const free = plan?.id === 'free';
  const builtIn = Boolean(plan?.builtIn);
  const defaults = plan?.defaults ?? null;
  const taken = new Set(catalog.plans.map((p) => p.id));
  const starters = catalog.plans.filter((p) => p.builtIn);
  const pro = catalog.plans.find((p) => p.id === 'pro') ?? catalog.plans[0];
  const idPrefix = (pro?.productId ?? '').replace(/\.pro\.monthly$/, '') || 'com.studybuddy.studybuddy';

  const limitKeys = LIMIT_GROUPS.flatMap((g) => g.keys).filter((k) => rules[k]);
  const fromPlan = (p) => Object.fromEntries(limitKeys.map((k) => [k, typeof p.limits[k] === 'boolean' ? p.limits[k] : String(p.limits[k])]));
  const source = plan ?? pro;

  const v = {
    name: plan?.name ?? '',
    id: '',
    description: plan?.description ?? '',
    features: (plan?.features ?? []).join('\n'),
    monthly: plan ? String(plan.priceUsdMonthly) : '',
    yearly: plan ? String(plan.priceUsdYearly) : '',
    productId: plan?.productId ?? '',
    productIdYearly: plan?.productIdYearly ?? '',
    limits: fromPlan(source),
  };
  const initial = JSON.stringify(v);
  let idTouched = false;
  let showAll = false;

  // ───── controls ─────
  const fields = new Map(); // key → { input, error, touched }
  const register = (key, input, error) => {
    fields.set(key, { input, error, touched: false });
    input.addEventListener('blur', () => {
      fields.get(key).touched = true;
      paint();
    });
  };

  function field({ key, label, control, hint, wide, optional, input }) {
    const error = h('p', { class: 'hint hint-error', id: `pf-${key}-err`, hidden: true });
    const hintEl = hint ? h('p', { class: 'hint', id: `pf-${key}-hint` }, hint) : null;
    register(key, input, error);
    input.setAttribute('aria-describedby', [hintEl ? hintEl.id : null, error.id].filter(Boolean).join(' '));
    return h(
      'div',
      { class: wide ? 'field field-wide' : 'field' },
      h('div', { class: 'field-label' }, h('label', { for: input.id }, label, optional ? h('span', { class: 'optional' }, ' (optional)') : null)),
      control ?? input,
      hintEl,
      error,
    );
  }

  const text = (key, props = {}) =>
    h('input', {
      id: `pf-${key}`, class: 'input', type: 'text', autocomplete: 'off', spellcheck: 'false', ...props,
    });
  const num = (key, props = {}) =>
    h('input', { id: `pf-${key}`, class: 'input', type: 'number', inputmode: 'numeric', step: 1, autocomplete: 'off', ...props });

  // details
  const nameInput = text('name', { value: v.name, maxlength: NAME_MAX, placeholder: 'e.g. Scholar', disabled: free });
  const idInput = text('id', { value: v.id, maxlength: 20, placeholder: 'scholar', class: 'input mono-input' });
  const descCount = h('span', { class: 'counter', 'aria-hidden': 'true' }, `${v.description.length}/${DESC_MAX}`);
  const descInput = h('textarea', { id: 'pf-description', class: 'input', rows: 3, maxlength: DESC_MAX, placeholder: 'One line people will recognise, e.g. “For students with a heavy reading load”' }, v.description);

  const featuresInput = h('textarea', { id: 'pf-features', class: 'input', rows: 6, spellcheck: 'true', placeholder: '60 AI quizzes every month\nUp to 20 questions per quiz\nNo ads' }, v.features);
  const featureLines = () => v.features.split('\n').map((l) => l.trim().replace(/\s+/g, ' ')).filter(Boolean);

  // pricing
  const monthlyInput = num('monthly', { value: v.monthly, min: 0, max: MAX_PRICE.monthly, placeholder: '0' });
  const yearlyInput = num('yearly', { value: v.yearly, min: 0, max: MAX_PRICE.yearly, placeholder: '0' });
  const productInput = text('productId', { value: v.productId, placeholder: `${idPrefix}.your-plan.monthly`, class: 'input mono-input', maxlength: 120 });
  const productYInput = text('productIdYearly', { value: v.productIdYearly, placeholder: `${idPrefix}.your-plan.yearly`, class: 'input mono-input', maxlength: 120 });

  // ───── limits ─────
  const limitInputs = new Map();
  const limitEls = (key) => {
    const rule = rules[key];
    const help = LIMIT_HELP[key];
    if (rule.bool) {
      const input = h('input', { id: `pf-l-${key}`, type: 'checkbox', role: 'switch', checked: v.limits[key] === true });
      input.addEventListener('change', () => {
        v.limits[key] = input.checked;
        paint();
      });
      limitInputs.set(key, input);
      const was = defaults && defaults.limits[key] !== undefined && defaults.limits[key] !== plan.limits[key];
      return h(
        'label',
        { class: 'check switch-row limit-switch' },
        input,
        h('span', null, h('strong', null, rule.label), help ? h('small', null, help) : null, was ? h('small', { class: 'limit-default' }, `Default: ${defaults.limits[key] ? 'on' : 'off'}`) : null),
      );
    }
    const input = num(`l-${key}`, { value: v.limits[key], min: rule.range[0], max: rule.range[1] });
    input.addEventListener('input', () => {
      v.limits[key] = input.value;
      paint();
    });
    limitInputs.set(key, input);
    const error = h('p', { class: 'hint hint-error', id: `pf-l-${key}-err`, hidden: true });
    register(`l-${key}`, input, error);
    const bits = [`${fmtNum(rule.range[0])} to ${fmtNum(rule.range[1])}`];
    if (defaults && defaults.limits[key] !== undefined && defaults.limits[key] !== plan.limits[key]) bits.push(`default ${fmtNum(defaults.limits[key])}`);
    const hintEl = h('p', { class: 'hint', id: `pf-l-${key}-hint` }, help ? `${help} ` : '', bits.join(' · '));
    input.setAttribute('aria-describedby', `${hintEl.id} ${error.id}`);
    return h(
      'div',
      { class: 'limit-row' },
      h('div', { class: 'limit-text' }, h('label', { for: input.id }, rule.label), hintEl, error),
      withUnit(input, LIMIT_UNIT[key] ?? ''),
    );
  };

  const startSelect = !edit
    ? dropdown({
        id: 'pf-start',
        options: starters.map((p) => ({ value: p.id, label: p.name })),
        value: pro?.id,
        ariaLabel: 'Start from',
        block: true,
        onChange: (id) => {
          const from = starters.find((p) => p.id === id);
          if (!from) return;
          v.limits = fromPlan(from);
          syncLimitInputs();
          paint();
        },
      })
    : null;
  function syncLimitInputs() {
    for (const [key, input] of limitInputs) {
      if (input.type === 'checkbox') input.checked = v.limits[key] === true;
      else input.value = v.limits[key];
    }
  }

  // ───── validation ─────
  const whole = (text, [min, max], label) => {
    const t = String(text).trim();
    if (t === '') return `${label} is required.`;
    const n = Number(t);
    if (!Number.isInteger(n) || n < min || n > max) return `${label} must be a whole number from ${fmtNum(min)} to ${fmtNum(max)}.`;
    return null;
  };

  function validate() {
    const e = {};
    const name = v.name.trim().replace(/\s+/g, ' ');
    if (!free) {
      if (name.length < 2 || name.length > NAME_MAX) e.name = `Give the plan a name of 2 to ${NAME_MAX} characters.`;
      else if (catalog.plans.some((p) => p.id !== plan?.id && p.name.toLowerCase() === name.toLowerCase())) e.name = `Another plan is already called ${name}.`;
    }
    if (!edit) {
      if (!/^[a-z][a-z0-9]{1,19}$/.test(v.id)) e.id = 'Use 2 to 20 lowercase letters or digits, starting with a letter.';
      else if (RESERVED.has(v.id)) e.id = `“${v.id}” is reserved. Pick another id.`;
      else if (taken.has(v.id)) e.id = `A plan with the id “${v.id}” already exists.`;
    }
    if (v.description.length > DESC_MAX) e.description = `Keep the description to ${DESC_MAX} characters.`;
    const lines = featureLines();
    if (lines.length > FEATURES_MAX) e.features = `List at most ${FEATURES_MAX} features (one per line).`;
    else if (lines.some((l) => l.length > FEATURE_MAX)) e.features = `Keep each feature to ${FEATURE_MAX} characters.`;
    else if (lines.some((l) => /[<>]/.test(l))) e.features = 'Features are plain text: remove < and >.';

    if (!free) {
      const m = v.monthly.trim() === '' ? null : whole(v.monthly, [0, MAX_PRICE.monthly], 'The monthly price');
      const y = v.yearly.trim() === '' ? null : whole(v.yearly, [0, MAX_PRICE.yearly], 'The yearly price');
      if (m) e.monthly = m;
      if (y) e.yearly = y;
      const pid = (t, label) => (t.trim() && (t.trim().length < 3 || !PRODUCT_ID.test(t.trim())) ? `${label} can only hold letters, digits, dots, dashes and underscores.` : null);
      const pe = pid(v.productId, 'The monthly product id');
      const pye = pid(v.productIdYearly, 'The yearly product id');
      if (pe) e.productId = pe;
      if (pye) e.productIdYearly = pye;
      const monthly = Number(v.monthly || 0);
      const yearly = Number(v.yearly || 0);
      if (!e.monthly && !e.yearly && !pe && !pye) {
        if (yearly > 0 !== Boolean(v.productIdYearly.trim())) e.productIdYearly = yearly > 0 ? 'A yearly price needs a yearly product id.' : 'A yearly product id needs a yearly price. Set both, or neither.';
        else if (v.productIdYearly.trim() && !v.productId.trim()) e.productId = 'Add the monthly product id too: yearly alone can’t be sold.';
        else if (v.productId.trim() && monthly < 1) e.monthly = 'A plan with a product id needs a monthly price of at least $1.';
        if (v.productId.trim() && v.productId.trim() === v.productIdYearly.trim()) e.productIdYearly = 'The yearly product id must differ from the monthly one.';
      }
    }
    for (const key of limitKeys) {
      const rule = rules[key];
      if (rule.bool) continue;
      const m = whole(v.limits[key], rule.range, rule.label);
      if (m) e[`l-${key}`] = m;
    }
    return e;
  }

  // ───── layout ─────
  const errorBox = h('div', { class: 'callout callout-danger', role: 'alert', hidden: true }, icon('alert', 18), h('p'));
  const suggest = !edit && !free ? btn('Use suggested ids', { size: 'sm', variant: 'ghost', icon: 'sparkles', onclick: () => {
    v.productId = `${idPrefix}.${v.id}.monthly`;
    v.productIdYearly = Number(v.yearly || 0) > 0 ? `${idPrefix}.${v.id}.yearly` : '';
    productInput.value = v.productId;
    productYInput.value = v.productIdYearly;
    paint();
  } }) : null;

  const section = (title, lead, ...children) =>
    h('section', { class: 'plan-section', 'aria-label': title }, h('div', { class: 'plan-section-head' }, h('h3', null, title), lead ? h('p', { class: 'hint' }, lead) : null), ...children);

  const details = section(
    'Details',
    null,
    h(
      'div',
      { class: 'form-grid' },
      field({
        key: 'name',
        label: 'Name',
        input: nameInput,
        wide: edit,
        hint: free ? 'Free keeps its name: it is every account’s starting plan.' : 'Shown to people. 2 to 24 characters.',
      }),
      !edit ? field({ key: 'id', label: 'Plan id', input: idInput, hint: 'Lowercase letters and digits. Used in links and the API, and can’t be changed later.' }) : null,
      field({
        key: 'description',
        label: 'Description',
        input: descInput,
        wide: true,
        optional: true,
        hint: h('span', { class: 'hint-split' }, h('span', null, 'A short line shown with the plan.'), descCount),
      }),
      field({
        key: 'features',
        label: 'Features',
        input: featuresInput,
        wide: true,
        optional: true,
        hint: `One per line, up to ${FEATURES_MAX}. Shown as the plan’s bullet points in the app. Leave empty and the app lists the main limits instead.`,
      }),
    ),
  );

  const pricing = free
    ? section('Pricing', null, h('p', { class: 'hint' }, 'Free has no price or store product.'))
    : section(
        'Pricing and store',
        'Changing a price only affects new subscribers. People already subscribed keep what they pay.',
        h(
          'div',
          { class: 'form-grid' },
          field({ key: 'monthly', label: 'Monthly price', input: monthlyInput, control: withUnit(monthlyInput, 'USD / month'), hint: 'Whole dollars. Leave at 0 for a plan you only give out.' }),
          field({ key: 'yearly', label: 'Yearly price', input: yearlyInput, control: withUnit(yearlyInput, 'USD / year'), hint: 'Optional. Leave at 0 for no yearly option.' }),
          field({ key: 'productId', label: 'Monthly product id', input: productInput, wide: true, optional: true, hint: 'Must exist in App Store Connect. It is also the Stripe lookup key.' }),
          field({ key: 'productIdYearly', label: 'Yearly product id', input: productYInput, wide: true, optional: true, hint: 'Same rule. Needed when there is a yearly price.' }),
        ),
        suggest ? h('div', { class: 'plan-suggest' }, suggest) : null,
      );

  // ───── members: people who get this plan when it is saved ─────
  const members = []; // { id, email, name, plan }
  const access = { forever: false, date: inDays(30) };
  const canAddMembers = !free && plan?.active !== false;
  const memberList = h('ul', { class: 'member-list', 'aria-label': 'People to add' });
  const memberCount = h('span', { class: 'counter', 'aria-live': 'polite' });
  const results = h('ul', { class: 'picker-results sheet-results member-results' });
  const searchStatus = h('p', { class: 'hint', 'aria-live': 'polite' });
  let searchTimer;
  let searchSeq = 0;

  async function searchPeople(q) {
    const mine = ++searchSeq;
    results.replaceChildren();
    if (q.length < 2) {
      searchStatus.textContent = '';
      return;
    }
    searchStatus.textContent = 'Searching…';
    try {
      const d = await get('/users', { q, pageSize: 8 });
      if (mine !== searchSeq) return;
      const fresh = d.items.filter((u) => !members.some((m) => m.id === u.id));
      searchStatus.textContent = d.items.length ? '' : 'No one matches that search.';
      for (const u of d.items) {
        const added = !fresh.includes(u);
        const here = edit && u.plan === plan.id;
        results.append(
          h(
            'li',
            null,
            h(
              'button',
              { type: 'button', class: 'picker-item', disabled: added || here, onclick: () => addMember(u) },
              avatar(u.name, u.email, 32),
              h('span', null, h('strong', null, u.name || u.email.split('@')[0]), h('small', null, u.email)),
              h('span', { class: 'picker-plan' }, added ? 'Added' : here ? `On ${plan.name}` : PLAN_LABEL[u.plan] ?? u.plan),
            ),
          ),
        );
      }
    } catch (e) {
      if (mine !== searchSeq) return;
      searchStatus.textContent = e instanceof ApiError ? e.message : 'Search failed. Try again.';
    }
  }

  const memberSearch = h('input', {
    id: 'pf-members', class: 'input input-search', type: 'search', placeholder: 'Search name or email', autocomplete: 'off', spellcheck: 'false',
    disabled: !canAddMembers,
    oninput: (e) => {
      clearTimeout(searchTimer);
      const q = e.target.value.trim();
      searchTimer = setTimeout(() => searchPeople(q), 250);
    },
    onkeydown: (e) => {
      if (e.key === 'Enter') e.preventDefault(); // Enter must not submit the whole plan
    },
  });

  function addMember(u) {
    if (members.length >= MEMBERS_MAX) {
      searchStatus.textContent = `Add at most ${MEMBERS_MAX} people at a time.`;
      return;
    }
    members.push({ id: u.id, email: u.email, name: u.name, plan: u.plan });
    memberSearch.value = '';
    results.replaceChildren();
    searchStatus.textContent = '';
    memberSearch.focus();
    paintMembers();
    paint();
  }

  function removeMember(id) {
    members.splice(members.findIndex((m) => m.id === id), 1);
    paintMembers();
    paint();
    memberSearch.focus();
  }

  const accessDate = h('input', {
    id: 'pf-member-until', class: 'input', type: 'date', value: access.date, min: inDays(0), max: inDays(365 * MEMBER_YEARS_AHEAD),
    oninput: (e) => {
      access.date = e.target.value;
      access.forever = false;
      paintMembers();
      paint();
    },
  });
  const accessPresets = MEMBER_PRESETS.map((p) =>
    h('button', { type: 'button', class: 'chip-btn', onclick: () => {
      access.date = inDays(p.days);
      access.forever = false;
      paintMembers();
      paint();
    } }, p.label),
  );
  const accessForever = h('button', { type: 'button', class: 'chip-btn', 'aria-pressed': 'false', onclick: () => {
    access.forever = !access.forever;
    paintMembers();
    paint();
  } }, 'No end date');
  const accessHint = h('p', { class: 'hint', id: 'pf-member-until-hint', 'aria-live': 'polite' });
  accessDate.setAttribute('aria-describedby', accessHint.id);
  const accessField = h(
    'div',
    { class: 'field' },
    h('div', { class: 'field-label' }, h('label', { for: accessDate.id }, 'Access ends on')),
    accessDate,
    h('div', { class: 'chip-row member-chips' }, accessPresets, accessForever),
    accessHint,
  );

  function accessProblem() {
    if (!members.length || access.forever) return null;
    if (!access.date) return 'Pick the last day of access.';
    const d = endOfDay(access.date);
    if (Number.isNaN(d.getTime()) || d < new Date()) return 'Pick a date that hasn’t passed yet.';
    if (access.date > inDays(365 * MEMBER_YEARS_AHEAD)) return `Pick a date within ${MEMBER_YEARS_AHEAD} years, or choose “No end date”.`;
    return null;
  }

  function paintMembers() {
    memberList.replaceChildren(
      ...members.map((m) =>
        h(
          'li',
          { class: 'member-row' },
          avatar(m.name, m.email, 32),
          h('span', { class: 'member-text' }, h('strong', null, m.name || m.email.split('@')[0]), h('small', null, `${m.email} · now ${PLAN_LABEL[m.plan] ?? m.plan}`)),
          btn('', { variant: 'ghost', size: 'sm', icon: 'x', ariaLabel: `Remove ${m.email}`, onclick: () => removeMember(m.id) }),
        ),
      ),
    );
    memberList.hidden = !members.length;
    memberCount.textContent = members.length ? `${members.length} to add` : '';
    accessField.hidden = !members.length;
    accessDate.disabled = access.forever;
    accessForever.setAttribute('aria-pressed', String(access.forever));
    if (accessDate.value !== access.date) accessDate.value = access.date;
    const problem = accessProblem();
    accessHint.classList.toggle('hint-error', Boolean(problem));
    if (problem) accessHint.textContent = problem;
    else if (access.forever) accessHint.textContent = 'Access never expires on its own. You can end it any time from Subscriptions.';
    else {
      const iso = endOfDay(access.date).toISOString();
      accessHint.textContent = `Access ends ${fmtDate(iso)} (${relTime(iso)}). No payment, nothing renews.`;
    }
  }

  // who is on the plan now (edit only), so the admin sees the members before adding more
  const current = h('div', { class: 'member-current' });
  if (edit && !free) {
    const total = plan.subscribers?.total ?? 0;
    if (!total) current.append(h('p', { class: 'hint' }, `No one is on ${plan.name} yet.`));
    else {
      current.append(h('p', { class: 'hint' }, `Loading the ${fmtNum(total)} ${total === 1 ? 'person' : 'people'} on ${plan.name}…`));
      get('/users', { plan: plan.id, pageSize: 8, sort: 'name' })
        .then((d) => {
          const more = d.total - d.items.length;
          const children = [
            h('div', { class: 'field-label' }, h('span', null, `On ${plan.name} now `), h('span', { class: 'optional' }, `(${fmtNum(d.total)})`)),
            h(
              'ul',
              { class: 'member-list' },
              d.items.map((u) =>
                h('li', { class: 'member-row' }, avatar(u.name, u.email, 32), h('a', { class: 'member-text', href: `#/users/${u.id}`, onclick: () => sheet.close(null) }, h('strong', null, u.name || u.email.split('@')[0]), h('small', null, u.email))),
              ),
            ),
            more > 0 ? h('a', { class: 'link', href: `#/subscriptions?plan=${plan.id}`, onclick: () => sheet.close(null) }, `See all ${fmtNum(d.total)} on Subscriptions`) : null,
          ];
          current.replaceChildren(...children.filter(Boolean));
        })
        .catch(() => current.replaceChildren(h('p', { class: 'hint' }, `${fmtNum(total)} ${total === 1 ? 'person is' : 'people are'} on ${plan.name}.`)));
    }
  }

  const membersSection = free
    ? null
    : section(
        'Members',
        canAddMembers
          ? `Give ${edit ? plan.name : 'this plan'} to people when you ${edit ? 'save' : 'create it'}. No payment is taken. People paying through the App Store keep their own plan.`
          : 'This plan is disabled. Enable it to give it to more people.',
        edit ? current : null,
        canAddMembers
          ? h(
              'div',
              { class: 'field' },
              h('div', { class: 'field-label' }, h('label', { for: memberSearch.id }, 'Add people'), memberCount),
              h('label', { class: 'search sheet-search' }, icon('search', 16), memberSearch),
              searchStatus,
              results,
            )
          : null,
        canAddMembers ? memberList : null,
        canAddMembers ? accessField : null,
      );
  paintMembers();

  const limitsSection = section(
    'Limits',
    edit ? 'What people on this plan can do. Changes apply to the next request.' : 'What people on this plan can do. Start from an existing plan, then adjust.',
    !edit
      ? h('div', { class: 'field plan-start' }, h('div', { class: 'field-label' }, h('label', { for: 'pf-start' }, 'Start from')), startSelect, h('p', { class: 'hint' }, 'Fills every limit below with that plan’s values. You can still change each one.'))
      : null,
    ...LIMIT_GROUPS.map((g) => {
      const keys = g.keys.filter((k) => rules[k]);
      return h('div', { class: 'limit-group', role: 'group', 'aria-label': g.title }, h('h4', null, g.title), h('div', { class: 'limit-list' }, keys.map(limitEls)));
    }),
  );

  const body = h('form', { class: 'sheet-form settings-form plan-form', novalidate: true, onsubmit: (ev) => { ev.preventDefault(); submit(); } }, errorBox, details, pricing, membersSection, limitsSection);

  const saveLabel = h('span', null, edit ? 'Save changes' : 'Create plan');
  const save = h('button', { class: 'btn btn-primary', type: 'button', onclick: () => submit() }, saveLabel);
  const cancel = btn('Cancel', { onclick: () => sheet.close(null) });

  // ───── live updates ─────
  const bind = (input, key, after) =>
    input.addEventListener('input', () => {
      v[key] = input.value;
      after?.();
      paint();
    });
  bind(nameInput, 'name', () => {
    if (!edit && !idTouched) {
      v.id = slug(v.name);
      idInput.value = v.id;
    }
  });
  idInput.addEventListener('input', () => {
    idTouched = true;
    const clean = idInput.value.toLowerCase().replace(/[^a-z0-9]/g, '');
    if (clean !== idInput.value) idInput.value = clean;
    v.id = clean;
    paint();
  });
  bind(descInput, 'description', () => {
    descCount.textContent = `${v.description.length}/${DESC_MAX}`;
    descCount.classList.toggle('counter-warn', v.description.length > DESC_MAX - 16);
  });
  bind(featuresInput, 'features');
  bind(monthlyInput, 'monthly');
  bind(yearlyInput, 'yearly');
  bind(productInput, 'productId');
  bind(productYInput, 'productIdYearly');

  function payload() {
    const limits = {};
    for (const key of limitKeys) limits[key] = rules[key].bool ? v.limits[key] === true : Number(v.limits[key]);
    const body = { description: v.description.trim(), features: featureLines(), limits };
    if (!free) body.name = v.name.trim().replace(/\s+/g, ' ');
    if (!edit) body.id = v.id;
    if (!free) {
      body.priceUsdMonthly = Number(v.monthly || 0);
      body.priceUsdYearly = Number(v.yearly || 0);
      body.productId = v.productId.trim();
      body.productIdYearly = v.productIdYearly.trim();
    }
    return body;
  }

  let errors = {};
  function paint() {
    errors = validate();
    for (const [key, f] of fields) {
      const message = errors[key];
      const visible = Boolean(message) && (f.touched || showAll);
      f.error.textContent = visible ? message : '';
      f.error.hidden = !visible;
      f.input.toggleAttribute('aria-invalid', visible);
      if (visible) f.input.setAttribute('aria-invalid', 'true');
      else f.input.removeAttribute('aria-invalid');
    }
    descCount.textContent = `${v.description.length}/${DESC_MAX}`;
    suggest && (suggest.disabled = !/^[a-z][a-z0-9]{1,19}$/.test(v.id));
    if (!errorBox.dataset.sticky) errorBox.hidden = true;
    save.disabled = edit && JSON.stringify(v) === initial && !members.length;
    saveLabel.textContent = edit ? (JSON.stringify(v) === initial && members.length ? `Add ${members.length === 1 ? '1 person' : `${members.length} people`}` : 'Save changes') : 'Create plan';
  }

  // Puts every picked person on the saved plan, one request each (the same call as "Change plan"),
  // so one refusal (an App Store payer, a deleted account) never blocks the others.
  async function addMembers(planId) {
    const body = { plan: planId, note: edit ? `Added from the ${plan.name} plan` : 'Added when the plan was created' };
    if (access.forever) body.forever = true;
    else body.until = endOfDay(access.date).toISOString();
    const failed = [];
    for (const m of members) {
      try {
        await post(`/users/${m.id}/subscription/set`, body);
      } catch (e) {
        failed.push(`${m.email}: ${e instanceof ApiError ? e.message : 'couldn’t be added'}`);
      }
    }
    return failed;
  }

  async function submit() {
    showAll = true;
    paint();
    const firstBad = [...fields].find(([key]) => errors[key]);
    if (firstBad) {
      firstBad[1].input.focus();
      firstBad[1].input.scrollIntoView({ block: 'center' });
      return;
    }
    if (accessProblem()) {
      accessDate.focus();
      accessDate.scrollIntoView({ block: 'center' });
      return;
    }
    sheet.busy = true;
    save.disabled = true;
    cancel.disabled = true;
    save.prepend(h('span', { class: 'spinner spinner-sm', 'aria-hidden': 'true' }));
    errorBox.hidden = true;
    delete errorBox.dataset.sticky;
    try {
      const planChanged = !edit || JSON.stringify(v) !== initial;
      const saved = !edit ? await post('/plans', payload()) : planChanged ? await put(`/plans/${plan.id}`, payload()) : plan;
      invalidate();
      const failed = members.length ? await addMembers(saved.id) : [];
      const added = members.length - failed.length;
      sheet.busy = false;
      const what = planChanged ? (edit ? `${saved.name} saved` : `${saved.name} created`) : saved.name;
      const who = added ? `${added === 1 ? '1 person' : `${added} people`} added` : '';
      toast(who ? `${what} · ${who}` : `${what}`);
      if (failed.length) toast(`${failed.length === 1 ? '1 person wasn’t' : `${failed.length} people weren’t`} added. ${failed.join(' · ')}`, 'error');
      sheet.close(saved);
    } catch (err) {
      sheet.busy = false;
      save.querySelector('.spinner')?.remove();
      cancel.disabled = false;
      save.disabled = false;
      errorBox.querySelector('p').textContent = err instanceof ApiError ? err.message : 'Something went wrong. Try again.';
      errorBox.hidden = false;
      errorBox.dataset.sticky = '1';
      errorBox.scrollIntoView({ block: 'nearest' });
    }
  }

  sheet.render({
    head: h(
      'div',
      { class: 'sheet-user plan-sheet-head' },
      h('span', { class: 'plan-mark', 'aria-hidden': 'true' }, icon('layers', 20)),
      h(
        'div',
        { class: 'sheet-user-text' },
        h('strong', null, edit ? plan.name : 'A new paid plan'),
        h('span', null, edit ? `Plan id ${plan.id}${free ? ' · built-in' : ''}` : 'Pick a name, set the price and choose what people get.'),
      ),
    ),
    body,
    foot: [h('span', { class: 'sheet-foot-spacer' }), cancel, save],
  });
  paint();
  (edit && free ? descInput : nameInput).focus();
}
