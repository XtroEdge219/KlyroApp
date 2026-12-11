import { dropdown } from '../dropdown.js';
import { del, get, put, post } from '../api.js';
import { asyncRegion, attempt, badge, btn, card, confirmDialog, pageHeader, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { customAiCard } from './customAi.js';
import { fmtDateTime, fmtMs, fmtNum, fmtTokens, relTime } from '../format.js';

const SOURCE_BADGE = {
  panel: () => badge('Set here', 'brand'),
  env: () => badge('Server default', 'neutral'),
};

const TIPS = {
  gemini: 'Pick a model that accepts images if students scan photos (gemini-2.5-flash does).',
  openai: 'gpt-4o-mini and gpt-4o read images; most other models do not.',
  openrouter: 'Use the exact model id from openrouter.ai/models.',
  groq: 'Most Groq models are text-only, so scanning photos will fail.',
  xtroedge: 'Model: ultra, pro or swift (newest of that tier), or an exact id such as xtroedge-pro-5-5. Max creativity is ignored: these models set their own.',
  custom: 'Any server that speaks the OpenAI chat-completions API.',
};

// What a provider error code means for an admin, in plain words.
const ERROR_HELP = {
  http_400: 'The provider rejected the request. Check the model name.',
  http_401: 'The provider rejected the API key.',
  http_403: 'The key is not allowed to use this model.',
  http_404: 'The model or base URL was not found.',
  http_429: 'The provider is rate-limiting this key.',
  timeout: 'The provider took longer than the timeout.',
};

const creativityLabel = (v) => (v <= 0.2 ? 'Precise' : v <= 0.6 ? 'Balanced' : 'Creative');

export default function settingsPage() {
  // The form fills this with Reset / Test / Save once it has loaded.
  const actions = h('div', { class: 'btn-row settings-head-actions' });
  const region = asyncRegion({ label: 'Loading AI settings…', load: () => get('/settings/ai'), skeleton: 'form', view: (s) => form(s, () => region.refresh(), actions) });
  region.refresh();
  const customAi = customAiCard();
  const el = h(
    'div',
    { class: 'stack-lg' },
    pageHeader({ title: 'AI settings', subtitle: 'Which AI service, model and limits the app uses. Changes apply to the next request.', actions }),
    region,
    customAi,
  );
  // Ctrl/Cmd+S saves, like any settings screen.
  const onKey = (e) => {
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 's') {
      e.preventDefault();
      el.querySelector('#ai-settings-form')?.requestSubmit();
    }
  };
  document.addEventListener('keydown', onKey);
  el.destroy = () => {
    document.removeEventListener('keydown', onKey);
    region.dispose();
    customAi.destroy();
  };
  return el;
}

/** An input with a fixed unit segment on its right, e.g. 30 | seconds. */
function withUnit(input, unit) {
  return h('div', { class: 'input-unit' }, input, h('span', { class: 'unit', 'aria-hidden': 'true' }, unit));
}

/** A control with a small icon inside its left edge. */
function withIcon(name, control) {
  return h('div', { class: 'input-lead' }, icon(name, 16), control);
}

/** A number input with − / + buttons inside the box and a unit segment on the right. */
function withStepper(input, unit) {
  const step = (dir) => {
    if (dir > 0) input.stepUp();
    else input.stepDown();
    input.dispatchEvent(new Event('input', { bubbles: true }));
    input.focus();
  };
  const button = (dir, name, label) => {
    const b = h('button', { type: 'button', class: `step-btn step-${dir > 0 ? 'up' : 'down'}`, 'aria-label': label, tabindex: '-1' }, icon(name, 14));
    b.addEventListener('click', () => step(dir));
    return b;
  };
  return h('div', { class: 'input-unit input-stepper' }, button(-1, 'minus', 'Decrease'), input, button(1, 'plus', 'Increase'), h('span', { class: 'unit', 'aria-hidden': 'true' }, unit));
}

/** Small pill button that fills a field with a ready-made value or phrase. */
function chipButton(label, title, onclick) {
  const b = h('button', { type: 'button', class: 'chip-btn', title }, label);
  b.addEventListener('click', onclick);
  return b;
}

function field({ id, label, source, hint, control, wide, tools }) {
  return h(
    'div',
    { class: wide ? 'field field-wide' : 'field' },
    h('div', { class: 'field-label' }, h('label', { for: id }, label), tools || source ? h('div', { class: 'field-tools' }, tools ?? null, source ? SOURCE_BADGE[source]?.() : null) : null),
    control,
    hint ? h('p', { class: 'hint' }, hint) : null,
  );
}

function form(s, reload, actions) {
  const lim = s.limits;
  const src = s.sources;
  const preset = (id) => s.presets.find((p) => p.id === id);

  const presetSel = dropdown({ id: 'ai-preset', options: s.presets.map((p) => ({ value: p.id, label: p.label })), value: s.preset, block: true });
  const baseUrl = h('input', { id: 'ai-url', class: 'input', type: 'url', value: s.baseUrl, placeholder: 'https://api.example.com/v1', autocomplete: 'off', spellcheck: 'false' });
  const model = h('input', { id: 'ai-model', class: 'input', type: 'text', value: s.model, placeholder: 'e.g. gemini-2.5-flash', autocomplete: 'off', spellcheck: 'false', maxlength: 120 });
  const apiKey = h('input', { id: 'ai-key', class: 'input', type: 'password', value: '', placeholder: s.keySet ? `Saved key ${s.keyHint}. Type to replace.` : 'Paste the API key', autocomplete: 'new-password', spellcheck: 'false' });
  const keyLock = h('span', { class: 'key-lock', title: 'The key is encrypted before it is stored and is never shown again' }, icon('lock', 12), 'Encrypted');
  const keyToggle = h('button', { class: 'input-affix-btn', type: 'button', 'aria-label': 'Show API key', 'aria-pressed': 'false', title: 'Show or hide the key you are typing' }, icon('eye', 16));
  keyToggle.addEventListener('click', () => {
    const show = apiKey.type === 'password';
    apiKey.type = show ? 'text' : 'password';
    keyToggle.setAttribute('aria-pressed', String(show));
    keyToggle.setAttribute('aria-label', show ? 'Hide API key' : 'Show API key');
    keyToggle.replaceChildren(icon(show ? 'eyeOff' : 'eye', 16));
  });
  const clearKey = h('input', { id: 'ai-clear', type: 'checkbox', role: 'switch' });
  const enabled = h('input', { id: 'ai-enabled', type: 'checkbox', checked: s.enabled, role: 'switch' });
  const perMinute = h('input', { id: 'ai-rpm', class: 'input', type: 'number', min: lim.perMinute[0], max: lim.perMinute[1], value: s.perMinute, inputmode: 'numeric' });
  const maxTokens = h('input', { id: 'ai-max', class: 'input', type: 'number', min: lim.maxOutputTokens[0], max: lim.maxOutputTokens[1], value: s.maxOutputTokens, inputmode: 'numeric' });
  const timeout = h('input', { id: 'ai-timeout', class: 'input', type: 'number', min: lim.timeoutSeconds[0], max: lim.timeoutSeconds[1], value: s.timeoutSeconds, inputmode: 'numeric' });

  const creativity = h('input', { id: 'ai-temp', class: 'range', type: 'range', min: lim.maxTemperature[0], max: lim.maxTemperature[1], step: 0.05 });
  creativity.value = String(s.maxTemperature);
  const creativityOut = h('output', { class: 'range-value', for: 'ai-temp' });
  const paintCreativity = () => {
    const v = Number(creativity.value);
    creativityOut.textContent = `${v.toFixed(2)} · ${creativityLabel(v)}`;
    creativity.style.setProperty('--fill', `${((v - Number(creativity.min)) / (Number(creativity.max) - Number(creativity.min))) * 100}%`);
  };

  const instructions = h('textarea', { id: 'ai-instr', class: 'input', rows: 6, maxlength: lim.instructions, spellcheck: 'true', placeholder: 'e.g. Explain step by step in simple English. End with one short question that checks the student understood.' });
  instructions.value = s.instructions;
  const offMessage = h('input', { id: 'ai-off', class: 'input', type: 'text', maxlength: lim.offMessage, value: s.offMessage, placeholder: 'e.g. AI is down for maintenance until 6 pm. Please try again later.', autocomplete: 'off' });
  const counter = (input, max) => {
    const el = h('span', { class: 'counter', 'aria-live': 'off' });
    const paint = () => {
      el.textContent = `${input.value.length} / ${max}`;
      el.classList.toggle('counter-warn', input.value.length >= max * 0.9);
    };
    input.addEventListener('input', paint);
    paint();
    return el;
  };

  const setNumber = (input, v) => {
    input.value = String(v);
    input.dispatchEvent(new Event('input', { bubbles: true }));
  };
  const TOKEN_STEPS = [1000, 4000, 8000];
  const tokenChips = h(
    'div',
    { class: 'chip-row', role: 'group', 'aria-label': 'Quick answer lengths' },
    TOKEN_STEPS.map((n) => chipButton(`${n / 1000}k`, `${fmtNum(n)} tokens`, () => setNumber(maxTokens, n))),
  );
  const paintTokenChips = () => {
    tokenChips.querySelectorAll('.chip-btn').forEach((b, i) => b.setAttribute('aria-pressed', String(Number(maxTokens.value) === TOKEN_STEPS[i])));
  };
  maxTokens.addEventListener('input', paintTokenChips);
  paintTokenChips();

  // Ready-made tutor styles: click adds the sentence, click again removes it.
  const STYLES = [
    ['Step-by-step', 'Explain step by step in simple English.'],
    ['Socratic', 'Ask guiding questions instead of giving the answer straight away.'],
    ['Concise', 'Keep answers short and to the point.'],
  ];
  const styleChips = h('div', { class: 'chip-row', role: 'group', 'aria-label': 'Tutor styles' });
  const paintStyles = () => {
    styleChips.replaceChildren(
      ...STYLES.map(([name, text]) => {
        const on = instructions.value.includes(text);
        const b = chipButton(`${on ? '✓' : '+'} ${name}`, on ? 'Remove from the instructions' : `Add: ${text}`, () => {
          const next = on
            ? instructions.value.replace(text, '').replace(/ {2,}/g, ' ').trim()
            : [instructions.value.trim(), text].filter(Boolean).join(' ');
          if (next.length > lim.instructions) return toast('That would pass the length limit');
          instructions.value = next;
          instructions.dispatchEvent(new Event('input', { bubbles: true }));
          instructions.focus();
        });
        b.setAttribute('aria-pressed', String(on));
        return b;
      }),
    );
  };
  instructions.addEventListener('input', paintStyles);
  paintStyles();

  const presetHint = h('p', { class: 'hint' });
  const paintHint = () => {
    const p = preset(presetSel.value);
    presetHint.textContent = [...new Set([p?.hint, TIPS[presetSel.value]].filter(Boolean))].join(' ');
  };
  presetSel.addEventListener('change', () => {
    const p = preset(presetSel.value);
    if (p && p.id !== 'custom') {
      baseUrl.value = p.baseUrl;
      model.value = p.model;
    } else {
      baseUrl.focus();
    }
    paintHint();
    sync();
  });
  baseUrl.addEventListener('input', () => {
    const match = s.presets.find((p) => p.baseUrl && p.baseUrl === baseUrl.value.trim().replace(/\/+$/, ''));
    presetSel.value = match?.id ?? 'custom';
    paintHint();
  });
  apiKey.addEventListener('input', () => {
    if (apiKey.value) clearKey.checked = false;
  });
  creativity.addEventListener('input', paintCreativity);
  paintHint();
  paintCreativity();

  const result = h('div', { class: 'test-result', hidden: true, role: 'status' });
  const showResult = (ok, text) => {
    result.hidden = false;
    result.className = `test-result ${ok ? 'test-ok' : 'test-fail'}`;
    result.replaceChildren(icon(ok ? 'circleCheck' : 'circleX', 18), h('p', null, text));
  };

  const readForm = () => {
    const body = {
      enabled: enabled.checked,
      baseUrl: baseUrl.value.trim(),
      model: model.value.trim(),
      perMinute: Number(perMinute.value),
      maxOutputTokens: Number(maxTokens.value),
      timeoutSeconds: Number(timeout.value),
      maxTemperature: Number(creativity.value),
      instructions: instructions.value.trim(),
      offMessage: offMessage.value.trim(),
    };
    if (apiKey.value.trim()) body.apiKey = apiKey.value.trim();
    else if (clearKey.checked) body.clearKey = true;
    return body;
  };

  const testBtn = btn('Test connection', { icon: 'activity', onclick: onTest });
  const testLabel = testBtn.querySelector('span');
  const saveBtn = h('button', { class: 'btn btn-primary', type: 'submit', form: 'ai-settings-form', disabled: true }, icon('check', 18), h('span', null, 'Save changes'));
  const saveLabel = saveBtn.querySelector('span');
  const discardBtn = btn('Discard', { variant: 'ghost', onclick: () => reload() });
  discardBtn.hidden = true;
  const pending = badge('Unsaved changes', 'warn');
  pending.hidden = true;
  const resetBtn = btn('Reset defaults', {
    icon: 'refresh',
    title: 'Forget what is saved here and go back to the server’s .env values',
    onclick: () =>
      confirmDialog({ title: 'Reset AI settings?', message: 'Forgets everything saved here, including the API key, tutor instructions and off message, and goes back to the values in the server’s .env file.', confirmLabel: 'Reset', danger: true, onConfirm: () => del('/settings/ai') }).then((ok) => {
        if (ok) {
          toast('Back to server defaults');
          reload();
        }
      }),
  });

  // Save stays disabled until something differs from what was loaded.
  const initial = readForm();
  const baseline = JSON.stringify(initial);
  // Only what was edited is sent, so untouched fields keep following the server's .env.
  const changes = () => Object.fromEntries(Object.entries(readForm()).filter(([k, v]) => initial[k] !== v));
  function sync() {
    const dirty = JSON.stringify(readForm()) !== baseline;
    saveBtn.disabled = !dirty;
    pending.hidden = !dirty;
    discardBtn.hidden = !dirty;
  }

  async function onTest() {
    testBtn.disabled = true;
    testLabel.textContent = 'Testing…';
    result.hidden = true;
    const body = { baseUrl: baseUrl.value.trim(), model: model.value.trim() };
    if (apiKey.value.trim()) body.apiKey = apiKey.value.trim();
    const r = await attempt(() => post('/settings/ai/test', body));
    testBtn.disabled = false;
    testLabel.textContent = 'Test connection';
    if (!r) return;
    showResult(r.ok, r.ok ? `${r.message || 'Connected'} · ${r.provider} · ${r.model} · ${fmtMs(r.latencyMs)}` : r.message || 'The test failed.');
    result.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
  }

  const providerCard = card(
    { title: 'Provider & model', subtitle: 'Where the app sends AI requests.' },
    h(
      'div',
      { class: 'form-grid' },
      field({ id: 'ai-preset', label: 'Provider', control: withIcon('cloud', presetSel) }),
      field({ id: 'ai-model', label: 'Model', source: src.model, control: model, hint: 'The exact model id the provider expects.' }),
      h('div', { class: 'field-wide' }, presetHint),
      field({ id: 'ai-url', label: 'API base URL', source: src.baseUrl, control: withIcon('link', baseUrl), wide: true, hint: 'Must be https. The app calls {base URL}/chat/completions ({base URL}/messages for XtroEdge AI).' }),
      field({
        id: 'ai-key',
        label: 'API key',
        source: s.keySet ? src.apiKey : undefined,
        control: h('div', { class: 'input-affix input-affix-key input-lead' }, icon('key', 16), apiKey, keyToggle, keyLock),
        wide: true,
        hint: s.keySet ? 'Stored encrypted and never shown again. Leave empty to keep it.' : 'Stored encrypted and never shown again.',
      }),
      s.keySet && src.apiKey === 'panel' ? h('label', { class: 'check field-wide key-reset' }, clearKey, h('span', null, 'Remove saved key & revert to server’s .env key')) : null,
    ),
  );

  const limitsCard = card(
    { title: 'Availability & limits', subtitle: 'Who can use AI, how fast and how long.' },
    h(
      'div',
      { class: 'form-grid' },
      h('label', { class: 'check field-wide switch-row' }, enabled, h('span', null, h('strong', null, 'AI is on'), h('small', null, 'Turn it off to stop all quiz generation, chat and photo scans for everyone.')), src.enabled === 'panel' ? SOURCE_BADGE.panel() : null),
      field({ id: 'ai-rpm', label: 'Requests per minute', source: src.perMinute, control: withStepper(perMinute, 'requests / min'), hint: `${lim.perMinute[0]} to ${lim.perMinute[1]}. Counted per user.` }),
      field({ id: 'ai-max', label: 'Max answer length (tokens)', source: src.maxOutputTokens, tools: tokenChips, control: withUnit(maxTokens, 'tokens'), hint: `${lim.maxOutputTokens[0]} to ${lim.maxOutputTokens[1]}. Longer answers cost more.` }),
      field({ id: 'ai-timeout', label: 'Timeout (seconds)', source: src.timeoutSeconds, control: withUnit(timeout, 'seconds'), hint: `${lim.timeoutSeconds[0]} to ${lim.timeoutSeconds[1]}. How long to wait for the provider.` }),
      field({
        id: 'ai-temp',
        label: 'Max creativity',
        source: src.maxTemperature,
        control: h(
          'div',
          { class: 'range-field' },
          h('div', { class: 'range-row' }, creativity, creativityOut),
          h('div', { class: 'range-scale', 'aria-hidden': 'true' }, [lim.maxTemperature[0], (lim.maxTemperature[0] + lim.maxTemperature[1]) / 2, lim.maxTemperature[1]].map((v) => h('span', null, v.toFixed(1)))),
        ),
        hint: 'Caps how freely the model answers. Lower is more factual and repeatable.',
      }),
    ),
  );

  const behaviourCard = card(
    { title: 'Study chat behaviour', subtitle: 'How the AI talks to students, and what they see when it is off.' },
    h(
      'div',
      { class: 'form-grid' },
      field({
        id: 'ai-instr',
        label: 'Tutor instructions',
        source: src.instructions,
        tools: styleChips,
        control: instructions,
        wide: true,
        hint: h('span', { class: 'hint-split' }, h('span', null, 'Added to every study-chat request. Quiz generation and photo scans are not affected.'), counter(instructions, lim.instructions)),
      }),
      field({
        id: 'ai-off',
        label: 'Message when AI is off',
        source: src.offMessage,
        control: offMessage,
        wide: true,
        hint: h('span', { class: 'hint-split' }, h('span', null, 'Shown to students instead of the default text while AI is switched off.'), counter(offMessage, lim.offMessage)),
      }),
    ),
  );

  const healthRegion = asyncRegion({ label: 'Loading provider health…', load: () => get('/settings/ai/health'), view: (d) => health(d, onTest) });
  healthRegion.refresh();
  const healthCard = card(
    { title: 'Last 24 hours', subtitle: 'Real calls the app made to the provider.', actions: btn('', { size: 'sm', icon: 'refresh', ariaLabel: 'Refresh health', title: 'Refresh', onclick: () => healthRegion.refresh() }) },
    healthRegion,
  );

  actions.replaceChildren(pending, discardBtn, resetBtn, testBtn, saveBtn);

  const formEl = h(
    'form',
    { id: 'ai-settings-form', class: 'settings-form stack-lg', novalidate: true },
    status(s),
    result,
    h('div', { class: 'settings-row' }, providerCard, limitsCard),
    h('div', { class: 'settings-row' }, behaviourCard, healthCard),
    s.updatedAt ? h('p', { class: 'hint' }, `Last saved ${fmtDateTime(s.updatedAt)}${s.updatedBy ? ` by ${s.updatedBy}` : ''}.`) : null,
  );

  formEl.addEventListener('input', sync);
  formEl.addEventListener('change', sync);
  formEl.addEventListener('submit', async (e) => {
    e.preventDefault();
    if (saveBtn.disabled) return;
    saveBtn.disabled = true;
    saveLabel.textContent = 'Saving…';
    const saved = await attempt(() => put('/settings/ai', changes()), 'AI settings saved');
    saveLabel.textContent = 'Save changes';
    if (saved) reload();
    else sync();
  });
  return formEl;
}

function health(d, runTest) {
  if (!d.calls) {
    return h(
      'div',
      { class: 'state state-compact' },
      icon('activity', 22),
      h('p', null, 'No AI calls in the last 24 hours. Use “Test connection” to check the provider.'),
      btn('Run test call', { onclick: runTest }),
    );
  }
  const rate = Math.round(d.errorRate * 100);
  const verdict = d.errorRate >= 0.2 ? badge('Needs attention', 'danger', 'alert') : d.errorRate > 0 ? badge('Mostly healthy', 'warn') : badge('Healthy', 'success', 'circleCheck');
  const stats = [
    ['Calls', fmtNum(d.calls)],
    ['Errors', `${fmtNum(d.errors)} (${rate}%)`],
    ['Avg response', fmtMs(d.avgLatencyMs)],
    ['Tokens used', fmtTokens(d.tokens)],
  ];
  return h(
    'div',
    { class: 'stack' },
    h('div', null, verdict),
    h('div', { class: 'mini-stats mini-stats-2' }, stats.map(([k, v]) => h('div', { class: 'mini-stat' }, h('strong', null, v), h('span', null, k)))),
    h('ul', { class: 'health-lines' },
      h('li', null, icon('circleCheck', 16), h('span', null, `Last answered ${relTime(d.lastOkAt)}. Slowest 5% take ${fmtMs(d.p95LatencyMs)} or more.`)),
      d.lastErrorAt
        ? h('li', { class: 'health-bad' }, icon('alert', 16), h('span', null, `Last error ${relTime(d.lastErrorAt)}: ${ERROR_HELP[d.lastErrorCode] ?? d.lastErrorCode ?? 'unknown'}`))
        : null,
    ),
  );
}

function status(s) {
  const callout = (variant, iconName, lead, rest, pill) =>
    h('div', { class: `callout callout-${variant}`, role: 'status' }, icon(iconName, 18), h('p', null, h('strong', null, lead), rest), pill ? h('span', { class: 'callout-pill' }, pill) : null);
  if (s.keyUnreadable) {
    return callout('warn', 'alert', 'The saved key can’t be read. ', 'The server’s secret changed since it was saved, so it was ignored. Paste the key again and save.', 'Key unreadable');
  }
  if (!s.enabled) {
    return callout('warn', 'ban', 'AI is switched off. ', s.offMessage ? `Students see: “${s.offMessage}”` : 'Nothing can be generated until you turn it back on.', 'Off');
  }
  if (!s.ready) {
    const missing = !s.keySet ? 'Missing API key' : !s.model ? 'Missing model' : !s.baseUrl ? 'Missing base URL' : 'Not ready';
    return callout('warn', 'alert', 'AI isn’t ready. ', 'It needs an API key, a model and a base URL. Fill them in below, then save.', missing);
  }
  return callout('ok', 'circleCheck', 'AI is on. ', `The app is using ${s.provider}, model ${s.model}.`, 'Ready');
}
