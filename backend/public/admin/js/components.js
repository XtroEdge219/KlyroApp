import { ApiError } from './api.js';
import { h, icon, clear } from './dom.js';
import { closePopovers, dropdown, dropdownOpen } from './dropdown.js';
import { fmtNum, initials } from './format.js';

// ───────── Buttons, badges, small pieces ─────────

/** btn('Save', { variant: 'primary' | 'secondary' | 'ghost' | 'danger', icon: 'check', size: 'sm', onclick }) */
export function btn(label, { variant = 'secondary', icon: iconName, size, onclick, type = 'button', disabled, title, href, ariaLabel } = {}) {
  const cls = `btn btn-${variant}${size === 'sm' ? ' btn-sm' : ''}${label ? '' : ' btn-icon'}`;
  const content = [iconName ? icon(iconName, size === 'sm' ? 16 : 18) : null, label ? h('span', null, label) : null];
  if (href) return h('a', { class: cls, href, title, 'aria-label': ariaLabel }, content);
  return h('button', { class: cls, type, onclick, disabled, title, 'aria-label': ariaLabel }, content);
}

/** badge('Suspended', 'danger', 'ban') — variants: neutral, success, warn, danger, info, brand */
export const badge = (label, variant = 'neutral', iconName) =>
  h('span', { class: `badge badge-${variant}` }, iconName ? icon(iconName, 13) : null, label);

export const link = (href, ...children) => h('a', { class: 'link', href }, children);

export function avatar(name, email, size = 36) {
  return h('span', { class: 'avatar', style: { width: `${size}px`, height: `${size}px`, fontSize: `${Math.round(size * 0.38)}px` }, 'aria-hidden': 'true' }, initials(name, email));
}

export const mono = (text) => h('code', { class: 'mono' }, text);

export function copyButton(text, label = 'Copy') {
  return h(
    'button',
    {
      class: 'btn btn-ghost btn-sm btn-icon',
      type: 'button',
      title: label,
      'aria-label': label,
      onclick: async () => {
        try {
          await navigator.clipboard.writeText(text);
          toast('Copied to clipboard');
        } catch {
          toast('Copy isn’t available in this browser.', 'error');
        }
      },
    },
    icon('copy', 15),
  );
}

export function meter(value, max, { label } = {}) {
  const ratio = max > 0 ? Math.min(1, value / max) : 0;
  const state = ratio >= 1 ? 'full' : ratio >= 0.8 ? 'high' : 'ok';
  return h(
    'div',
    { class: `meter meter-${state}`, role: 'meter', 'aria-valuemin': 0, 'aria-valuemax': max, 'aria-valuenow': value, 'aria-label': label },
    h('span', { style: { width: `${Math.round(ratio * 100)}%` } }),
  );
}

/** Label/value pairs: kv([['Role', 'Student'], ['ID', node]]) */
export function kv(rows) {
  return h(
    'dl',
    { class: 'kv' },
    rows
      .filter(Boolean)
      .map(([k, v]) => h('div', { class: 'kv-row' }, h('dt', null, k), h('dd', null, v ?? '—'))),
  );
}

// Collapsed state is remembered per card id while the page is open, so it survives re-renders (range change, filters).
const collapsedCards = new Set();

/** card({ title, subtitle, actions, className, collapsible: 'unique-id' }, ...children). A collapsible card gets a chevron button that hides the body. */
export function card({ title, subtitle, actions, className = '', collapsible } = {}, ...children) {
  const body = h('div', { class: 'card-body' }, children);
  const root = h('section', { class: `card ${className}`.trim() });
  let toggle = null;
  if (collapsible && title) {
    const paint = () => {
      const closed = collapsedCards.has(collapsible);
      body.hidden = closed;
      root.classList.toggle('is-collapsed', closed);
      toggle.setAttribute('aria-expanded', String(!closed));
      toggle.title = `${closed ? 'Show' : 'Hide'} ${title}`;
      toggle.setAttribute('aria-label', toggle.title);
    };
    toggle = h('button', { type: 'button', class: 'card-toggle' }, icon('chevronDown', 16));
    toggle.addEventListener('click', () => {
      if (collapsedCards.has(collapsible)) collapsedCards.delete(collapsible);
      else collapsedCards.add(collapsible);
      paint();
    });
    paint();
  }
  if (title || actions) {
    root.append(
      h(
        'header',
        { class: 'card-head' },
        h('div', { class: 'card-titles' }, title ? h('h2', { class: 'card-title' }, title) : null, subtitle ? h('p', { class: 'card-sub' }, subtitle) : null),
        actions || toggle ? h('div', { class: 'card-actions' }, actions ?? null, toggle) : null,
      ),
    );
  }
  root.append(body);
  return root;
}

export function statCard({ label, value, sub, href }) {
  const body = [h('span', { class: 'stat-label' }, label), h('span', { class: 'stat-value' }, value), sub ? h('span', { class: 'stat-sub' }, sub) : null];
  return href ? h('a', { class: 'stat stat-link', href }, body) : h('div', { class: 'stat' }, body);
}

export function pageHeader({ title, subtitle, actions, back }) {
  return h(
    'header',
    { class: 'page-head' },
    back ? h('a', { class: 'back-link', href: back.href }, icon('back', 16), back.label) : null,
    h(
      'div',
      { class: 'page-head-row' },
      h('div', { class: 'page-titles' }, h('h1', { class: 'page-title' }, title), subtitle ? h('p', { class: 'page-sub' }, subtitle) : null),
      actions ? h('div', { class: 'page-actions' }, actions) : null,
    ),
  );
}

// ───────── States ─────────

export const loadingBlock = (label = 'Loading…') =>
  h('div', { class: 'state state-loading', role: 'status' }, h('span', { class: 'spinner', 'aria-hidden': 'true' }), h('span', null, label));

const bar = (w, cls = '') => h('span', { class: `skel skel-line ${cls}`.trim(), style: { width: w } });

/**
 * Placeholder shaped like the content that is coming, so the page does not jump when it arrives.
 * kind: 'rows' (list or table), 'stats' (headline tiles), 'chart', 'form'.
 */
export function skeletonBlock(kind = 'rows', label = 'Loading…') {
  const root = h('div', { class: `skeleton skeleton-${kind}`, role: 'status', 'aria-busy': 'true' }, h('span', { class: 'sr-only' }, label));
  if (kind === 'stats') {
    root.classList.add('stat-grid');
    for (let i = 0; i < 4; i++) root.append(h('div', { class: 'stat skel-card', 'aria-hidden': 'true' }, bar('45%'), bar('30%', 'skel-lg')));
  } else if (kind === 'chart') {
    const heights = [38, 62, 48, 80, 55, 70, 44, 90, 58, 66, 50, 74];
    root.append(h('div', { class: 'skel-bars', 'aria-hidden': 'true' }, heights.map((p) => h('span', { class: 'skel skel-bar', style: { height: `${p}%` } }))));
  } else if (kind === 'form') {
    for (let i = 0; i < 4; i++) root.append(h('div', { class: 'skel-field', 'aria-hidden': 'true' }, bar('22%'), h('span', { class: 'skel skel-input' })));
  } else {
    for (let i = 0; i < 6; i++) {
      root.append(
        h('div', { class: 'skel-row', 'aria-hidden': 'true' }, h('span', { class: 'skel skel-avatar' }), h('span', { class: 'skel-stack' }, bar('34%'), bar('52%', 'skel-sm')), bar('8%', 'skel-end'), bar('6%', 'skel-end')),
      );
    }
  }
  // stagger the entrance of the placeholder items
  [...root.children].filter((c) => !c.classList.contains('sr-only')).forEach((c, i) => c.style.setProperty('--i', String(i)));
  // Tiles are small and sit next to a list that already shows one, so only lists/charts/forms get the centred loader.
  if (kind !== 'stats') root.append(centerLoader(label));
  return root;
}

/** Logo in a spinning ring, title, caption and a sliding bar, centred over a loading area (mirrors the boot screen). Screen reader text lives on the parent. */
export const centerLoader = (label = 'Loading…') =>
  h(
    'div',
    { class: 'center-loader', 'aria-hidden': 'true' },
    h(
      'div',
      { class: 'center-loader-card' },
      h('span', { class: 'center-loader-mark' }, h('span', { class: 'center-loader-ring' }), h('img', { src: '/admin/logo.png', alt: '', width: 28, height: 28 })),
      h('span', { class: 'center-loader-copy' }, h('strong', null, label.replace(/(…|\.\.\.)$/, '')), h('span', null, 'Fetching the latest data')),
      h('span', { class: 'center-loader-bar' }),
    ),
  );

export function emptyState({ iconName = 'inbox', title, text, action }) {
  return h('div', { class: 'state state-empty' }, h('span', { class: 'state-icon' }, icon(iconName, 22)), h('strong', null, title), text ? h('p', null, text) : null, action ?? null);
}

export function errorBlock(error, onRetry) {
  return h(
    'div',
    { class: 'state state-error', role: 'alert' },
    h('span', { class: 'state-icon' }, icon('alert', 22)),
    h('strong', null, 'Couldn’t load this'),
    h('p', null, error instanceof ApiError ? error.message : 'Something went wrong. Try again.'),
    onRetry ? btn('Try again', { icon: 'refresh', onclick: onRetry }) : null,
  );
}

// ───────── Toasts ─────────

export function toast(message, kind = 'success') {
  const host = document.getElementById('toasts');
  const el = h('div', { class: `toast toast-${kind}`, role: kind === 'error' ? 'alert' : 'status' }, icon(kind === 'error' ? 'circleX' : 'circleCheck', 18), h('span', null, message));
  host.append(el);
  const remove = () => {
    el.classList.add('toast-out');
    setTimeout(() => el.remove(), 180);
  };
  setTimeout(remove, kind === 'error' ? 7000 : 3800);
  el.addEventListener('click', remove);
}

/** Runs [fn], toasting its error. Resolves to the result, or undefined on failure. */
export async function attempt(fn, successMessage) {
  try {
    const result = await fn();
    if (successMessage) toast(successMessage);
    return result ?? true;
  } catch (e) {
    toast(e instanceof ApiError ? e.message : 'Something went wrong. Try again.', 'error');
    return undefined;
  }
}

// ───────── Dialog ─────────

const FOCUSABLE = 'a[href],button:not([disabled]),input:not([disabled]),select:not([disabled]),textarea:not([disabled]),[tabindex]:not([tabindex="-1"])';

/**
 * Modal form. Resolves true once [onSubmit] succeeds, false if dismissed.
 * fields: [{ name, label, type, hint, required, value, options, min, max, maxlength, placeholder, rows }]
 */
export function formDialog({ title, description, fields = [], submitLabel = 'Confirm', danger = false, onSubmit, children }) {
  return new Promise((resolve) => {
    const previous = document.activeElement;
    const errorBox = h('p', { class: 'form-error', role: 'alert', hidden: true });
    const inputs = {};
    const idBase = `dlg-${Math.random().toString(36).slice(2, 8)}`;

    const fieldEls = fields.map((f, i) => {
      const id = `${idBase}-${i}`;
      let control;
      if (f.type === 'select') {
        control = dropdown({ id, name: f.name, options: f.options, value: f.value, ariaLabel: f.label, block: true });
      } else if (f.type === 'textarea') {
        control = h('textarea', { id, class: 'input', name: f.name, rows: f.rows ?? 3, maxlength: f.maxlength, placeholder: f.placeholder, required: f.required }, f.value ?? '');
      } else {
        control = h('input', {
          id, class: 'input', name: f.name, type: f.type ?? 'text', value: f.value ?? '', min: f.min, max: f.max,
          maxlength: f.maxlength, placeholder: f.placeholder, required: f.required, autocomplete: f.autocomplete ?? 'off', inputmode: f.type === 'number' ? 'numeric' : undefined,
        });
      }
      inputs[f.name] = control;
      return h('div', { class: 'field' }, h('label', { for: id }, f.label, f.required ? null : h('span', { class: 'optional' }, ' (optional)')), control, f.hint ? h('p', { class: 'hint' }, f.hint) : null);
    });

    const cancel = btn('Cancel', { variant: 'secondary', onclick: () => close(false) });
    const submit = h('button', { class: `btn ${danger ? 'btn-danger' : 'btn-primary'}`, type: 'submit' }, h('span', null, submitLabel));
    const form = h(
      'form',
      { class: 'dialog-form', novalidate: false },
      description ? h('p', { class: 'dialog-text' }, description) : null,
      children ?? null,
      fieldEls,
      errorBox,
      h('div', { class: 'dialog-actions' }, cancel, submit),
    );
    const titleId = `${idBase}-title`;
    const dialog = h('div', { class: 'dialog', role: 'dialog', 'aria-modal': 'true', 'aria-labelledby': titleId }, h('div', { class: 'dialog-head' }, h('h2', { id: titleId }, title), btn('', { variant: 'ghost', icon: 'x', ariaLabel: 'Close', onclick: () => close(false) })), form);
    const backdrop = h('div', { class: 'backdrop' }, dialog);
    let busy = false;

    function close(result) {
      if (busy) return;
      closePopovers(); // a menu left open over the form must not outlive it
      document.removeEventListener('keydown', onKey, true);
      backdrop.remove();
      document.body.classList.remove('has-dialog');
      previous?.focus?.();
      resolve(result);
    }
    function onKey(e) {
      if (e.key === 'Escape') {
        if (dropdownOpen()) return; // the open menu closes first
        e.stopPropagation();
        close(false);
      } else if (e.key === 'Tab') {
        const items = [...dialog.querySelectorAll(FOCUSABLE)];
        if (!items.length) return;
        const first = items[0];
        const last = items[items.length - 1];
        if (e.shiftKey && document.activeElement === first) {
          e.preventDefault();
          last.focus();
        } else if (!e.shiftKey && document.activeElement === last) {
          e.preventDefault();
          first.focus();
        }
      }
    }
    backdrop.addEventListener('mousedown', (e) => {
      if (e.target === backdrop) close(false);
    });
    form.addEventListener('submit', async (e) => {
      e.preventDefault();
      if (busy) return;
      const values = {};
      for (const f of fields) values[f.name] = inputs[f.name].value;
      busy = true;
      submit.disabled = true;
      cancel.disabled = true;
      submit.prepend(h('span', { class: 'spinner spinner-sm', 'aria-hidden': 'true' }));
      errorBox.hidden = true;
      try {
        await onSubmit(values);
        busy = false;
        close(true);
      } catch (err) {
        busy = false;
        submit.disabled = false;
        cancel.disabled = false;
        submit.querySelector('.spinner')?.remove();
        errorBox.textContent = err instanceof ApiError ? err.message : 'Something went wrong. Try again.';
        errorBox.hidden = false;
      }
    });

    document.addEventListener('keydown', onKey, true);
    document.body.classList.add('has-dialog');
    document.body.append(backdrop);
    (dialog.querySelector('input, textarea, .dd') ?? submit).focus();
  });
}

/** Simple yes/no. Resolves true after [onConfirm] succeeds. */
export const confirmDialog = ({ title, message, confirmLabel = 'Confirm', danger = false, onConfirm }) =>
  formDialog({ title, description: message, submitLabel: confirmLabel, danger, onSubmit: onConfirm });

// ───────── Controls ─────────

export const select = (options, value, onChange, ariaLabel, { prefix, filter = !prefix } = {}) => dropdown({ options, value, onChange, ariaLabel, filter, prefix });

export function searchBox({ placeholder = 'Search', value = '', onInput, ariaLabel }) {
  let timer;
  const input = h('input', {
    class: 'input input-search', type: 'search', placeholder, value, 'aria-label': ariaLabel ?? placeholder, autocomplete: 'off', spellcheck: 'false',
    oninput: (e) => {
      clearTimeout(timer);
      timer = setTimeout(() => onInput(e.target.value.trim()), 250);
    },
  });
  return h('label', { class: 'search' }, icon('search', 16), input);
}

/** Segmented control: options [{ value, label }]. */
export function segmented({ options, value, onChange, label }) {
  const root = h('div', { class: 'segmented', role: 'group', 'aria-label': label });
  const buttons = new Map();
  for (const o of options) {
    const b = h('button', { type: 'button', class: 'seg', 'aria-pressed': String(o.value === value), onclick: () => { set(o.value); onChange(o.value); } }, o.label);
    buttons.set(o.value, b);
    root.append(b);
  }
  function set(v) {
    for (const [val, b] of buttons) b.setAttribute('aria-pressed', String(val === v));
  }
  root.set = set;
  return root;
}

/** 1 … 4 5 [6] 7 8 … 70 — the first and last page, and two either side of the current one. */
export function pageWindow(page, pages) {
  const shown = new Set([1, pages]);
  for (let p = page - 2; p <= page + 2; p++) if (p >= 1 && p <= pages) shown.add(p);
  const out = [];
  let last = 0;
  for (const p of [...shown].sort((a, b) => a - b)) {
    if (p - last === 2) out.push(last + 1);
    else if (p - last > 2) out.push('…');
    out.push(p);
    last = p;
  }
  return out;
}

/**
 * Page footer for every list: "Showing 1–10 of 42 events" plus Previous / 1 2 3 … 9 / Next.
 * Lists page at 10 rows (the server default); the controls only appear once there is a second page.
 */
export function pager(data, go, noun = 'results') {
  const { page, pages, total, pageSize } = data;
  if (total === 0) return null;
  const from = (page - 1) * pageSize + 1;
  const to = Math.min(total, page * pageSize);
  const goTo = (p) => {
    // keep the top of the table in view so a new page doesn't leave you at the footer
    const card = nav.closest('.card');
    if (card && card.getBoundingClientRect().top < 0) card.scrollIntoView({ block: 'start' });
    go(p);
  };
  const nav = h(
    'nav',
    { class: 'pager', 'aria-label': 'Pagination' },
    h('span', { class: 'pager-info' }, `Showing ${fmtNum(from)}–${fmtNum(to)} of ${fmtNum(total)} ${total === 1 ? noun.replace(/s$/, '') : noun}`),
    pages > 1
      ? h(
          'div',
          { class: 'pager-buttons pager-numbers' },
          btn('Previous', { size: 'sm', icon: 'left', disabled: page <= 1, onclick: () => goTo(page - 1) }),
          h(
            'div',
            { class: 'pager-list' },
            pageWindow(page, pages).map((p) =>
              p === '…'
                ? h('span', { class: 'pager-gap', 'aria-hidden': 'true' }, '…')
                : h('button', { type: 'button', class: 'pager-num', 'aria-label': `Page ${p}`, 'aria-current': p === page ? 'page' : null, onclick: () => p !== page && goTo(p) }, fmtNum(p)),
            ),
          ),
          h('span', { class: 'pager-page' }, `Page ${page} of ${pages}`),
          btn('Next', { size: 'sm', disabled: page >= pages, onclick: () => goTo(page + 1) }),
        )
      : null,
  );
  return nav;
}

export const numberedPager = pager;

/**
 * columns: [{ label, render(row) → Node|string, align?: 'right', className? }]
 * rowHref(row) makes the whole row open that hash route; onRowClick(row) runs instead for other row actions.
 * A column may set `header` (a node) to show in the <th> instead of its text label.
 */
export function dataTable({ columns, rows, rowHref, onRowClick, caption }) {
  const head = h('tr', null, columns.map((c) => h('th', { scope: 'col', class: `${c.align === 'right' ? 'num ' : ''}${c.className ?? ''}`.trim() }, c.header ?? c.label)));
  const body = rows.map((row) => {
    const tr = h(
      'tr',
      { class: rowHref || onRowClick ? 'row-link' : null },
      columns.map((c) => h('td', { 'data-label': c.label, class: `${c.align === 'right' ? 'num ' : ''}${c.className ?? ''}`.trim() }, c.render(row))),
    );
    if (rowHref) {
      tr.addEventListener('click', (e) => {
        if (e.target.closest('a, button, input, select, label')) return;
        location.hash = rowHref(row);
      });
    }
    if (onRowClick) {
      tr.addEventListener('click', (e) => {
        if (e.target.closest('a, button, input, select, label')) return;
        onRowClick(row);
      });
    }
    return tr;
  });
  return h('div', { class: 'table-wrap' }, h('table', { class: 'table table-cards' }, caption ? h('caption', { class: 'sr-only' }, caption) : null, h('thead', null, head), h('tbody', null, body)));
}

/**
 * Holds a list page's loading/error/empty/data states. `load()` returns data (or throws);
 * `view(data)` returns a Node. `skeleton` picks the loading placeholder (see skeletonBlock). Keeps the previous content (dimmed) while refetching.
 */
export function asyncRegion({ load, view, emptyWhen, empty, skeleton = 'rows', label = 'Loading…' }) {
  const root = h('div', { class: 'region', 'aria-live': 'polite' });
  let seq = 0;
  let disposed = false;
  let busyLoader = null;
  const settle = () => {
    root.classList.remove('region-busy');
    busyLoader = null;
  };
  async function refresh() {
    const mine = ++seq;
    const fromSkeleton = () => Boolean(root.querySelector(':scope > .skeleton, :scope > .state-loading'));
    if (!root.firstChild) root.append(skeletonBlock(skeleton, label));
    else if (!busyLoader && !fromSkeleton()) {
      // refetch: keep the old content dimmed underneath, with the same loader on top
      root.classList.add('region-busy');
      if (skeleton !== 'stats') root.append((busyLoader = centerLoader(label)));
    }
    try {
      const data = await load();
      if (mine !== seq || disposed) return;
      const reveal = fromSkeleton(); // only the first paint fades in, not every refetch
      clear(root);
      settle();
      const node = emptyWhen?.(data) ? empty(data) : view(data);
      if (reveal) node.classList?.add('reveal');
      root.append(node);
    } catch (e) {
      if (mine !== seq || disposed) return;
      if (!(e instanceof ApiError)) console.error(e); // a rendering bug, not a server answer
      clear(root);
      settle();
      root.append(errorBlock(e, refresh));
    }
  }
  root.refresh = refresh;
  root.dispose = () => {
    disposed = true;
  };
  return root;
}
