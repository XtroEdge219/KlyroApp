import { btn } from './components.js';
import { h, icon } from './dom.js';
import { addDays, datePicker, today } from './datepicker.js';
import { dropdown, dropdownOpen } from './dropdown.js';
import { fmtDate } from './format.js';

const dayLabel = (day) => fmtDate(`${day}T12:00:00`);

let uid = 0;
const FOCUSABLE = 'a[href],button:not([disabled]),input:not([disabled]),select:not([disabled]),textarea:not([disabled]),[tabindex]:not([tabindex="-1"])';

/** One-click ranges for a from/to date pair; `from` is computed when the dialog syncs, so it follows today. */
const RANGE_PRESETS = [
  { label: 'Last 7 days', from: () => addDays(today(), -6) },
  { label: 'Last 30 days', from: () => addDays(today(), -29) },
  { label: 'Last 90 days', from: () => addDays(today(), -89) },
  { label: 'This year', from: () => `${today().slice(0, 4)}-01-01` },
];

/**
 * "Filters" button that opens a centred dialog, grouped into sections: the choice filters, each date range
 * (with one-click presets) and the sort order.
 * fields: [{ key, label, wide?, options: [{ value, label }] }] — the first option of each is the "any" choice.
 * A field with type: 'date' is a date picker instead (empty = any); pairMin / pairMax name the field it must not precede / follow.
 * A pair shows as one "Joined" range (the from-field's label without " from", or its `rangeLabel`).
 * The field with key 'sort' gets its own "Sort by" section.
 * values(): current { key: value }; onChange({ key: value, … }) is called on every pick (a preset sets both ends).
 * Call sync() after the values changed from outside; destroy() when the page goes away.
 */
export function filterMenu({ fields, values, onChange, onClear }) {
  const base = `flt-${++uid}`;
  const dds = {};
  const hints = {};
  const boxes = {};
  const presetBtns = [];
  const isDate = (f) => f.type === 'date';
  const anyValue = (f) => (isDate(f) ? '' : f.options[0].value);
  const count = h('span', { class: 'filter-count' });
  const trigger = h(
    'button',
    { type: 'button', class: 'btn btn-secondary filter-trigger', 'aria-haspopup': 'dialog', 'aria-expanded': 'false' },
    icon('sliders', 18),
    h('span', null, 'Filters'),
    count,
  );
  const titleId = `${base}-title`;
  const descId = `${base}-desc`;

  // One labelled control; `shortLabel` is what a range shows above each end ("From", "To").
  function control(f, shortLabel) {
    const id = `${base}-${f.key}`;
    if (isDate(f)) {
      hints[f.key] = h('p', { class: 'filter-hint', id: `${id}-hint`, hidden: true });
      dds[f.key] = datePicker({ id, value: values()[f.key], max: today(), ariaLabel: f.label, block: true, placeholder: 'Any date', onChange: (v) => onChange({ [f.key]: v }) });
      dds[f.key].setAttribute('aria-describedby', hints[f.key].id);
    } else {
      dds[f.key] = dropdown({ id, options: f.options, value: values()[f.key], ariaLabel: f.label, block: true, onChange: (v) => onChange({ [f.key]: v }) });
    }
    boxes[f.key] = h(
      'div',
      { class: f.wide ? 'filter-field filter-field-wide' : 'filter-field' },
      h('label', { class: 'filter-label', for: id }, shortLabel ?? f.label, h('span', { class: 'filter-dot', 'aria-hidden': 'true' })),
      dds[f.key],
      hints[f.key],
    );
    return boxes[f.key];
  }

  const section = (title, ...children) =>
    h('section', { class: 'filter-section', 'aria-label': title }, h('h3', { class: 'filter-section-title' }, title), ...children);

  const sortField = fields.find((f) => f.key === 'sort');
  const ranges = fields.filter((f) => isDate(f) && f.pairMax).map((from) => ({ from, to: fields.find((f) => f.key === from.pairMax) }));
  const inRange = new Set(ranges.flatMap((r) => [r.from.key, r.to?.key]));
  const choices = fields.filter((f) => f !== sortField && !inRange.has(f.key));

  const sections = [];
  if (choices.length) sections.push(section('Show', h('div', { class: 'filter-grid' }, choices.map((f) => control(f)))));
  for (const r of ranges) {
    const title = r.from.rangeLabel ?? r.from.label.replace(/\s+from$/i, '');
    const presets = h(
      'div',
      { class: 'filter-presets', role: 'group', 'aria-label': `Quick ${title.toLowerCase()} ranges` },
      RANGE_PRESETS.map((p) => {
        const b = h('button', { type: 'button', class: 'filter-preset', 'aria-pressed': 'false' }, p.label);
        b.addEventListener('click', () => {
          const on = b.getAttribute('aria-pressed') === 'true';
          onChange({ [r.from.key]: on ? '' : p.from(), ...(r.to ? { [r.to.key]: '' } : {}) });
        });
        presetBtns.push({ b, p, r });
        return b;
      }),
    );
    sections.push(
      section(
        title,
        h(
          'div',
          { class: 'filter-range' },
          control(r.from, 'From'),
          h('span', { class: 'filter-range-arrow', 'aria-hidden': 'true' }, icon('arrowRight', 16)),
          r.to ? control(r.to, 'To') : null,
        ),
        presets,
      ),
    );
  }
  if (sortField) sections.push(section('Sort by', h('div', { class: 'filter-grid' }, control({ ...sortField, wide: true }, 'Order'))));

  const clearBtn = btn('Clear all', { variant: 'ghost', icon: 'undo', onclick: () => onClear() });
  const summary = h('span', { class: 'filter-summary', 'aria-live': 'polite' });
  const panel = h(
    'div',
    { class: 'dialog filter-dialog', id: `${base}-panel`, role: 'dialog', 'aria-modal': 'true', 'aria-labelledby': titleId, 'aria-describedby': descId },
    h(
      'div',
      { class: 'filter-head' },
      h('span', { class: 'filter-head-icon', 'aria-hidden': 'true' }, icon('sliders', 18)),
      h('div', { class: 'filter-head-text' }, h('h2', { id: titleId }, 'Filters'), h('p', { id: descId }, 'Results update as you pick.')),
      btn('', { variant: 'ghost', icon: 'x', ariaLabel: 'Close filters', onclick: () => close(true) }),
    ),
    h('div', { class: 'filter-body' }, sections),
    h('div', { class: 'filter-foot' }, clearBtn, h('div', { class: 'filter-foot-end' }, summary, btn('Done', { variant: 'primary', icon: 'check', onclick: () => close(true) }))),
  );
  // The panel is a modal in the middle of the screen. It is only in the page while open.
  const backdrop = h('div', { class: 'backdrop' }, panel);
  const el = h('div', { class: 'filter-menu' }, trigger);

  const isOpen = () => backdrop.isConnected;
  function open() {
    if (isOpen()) return;
    document.body.append(backdrop);
    document.body.classList.add('has-dialog');
    trigger.setAttribute('aria-expanded', 'true');
    document.addEventListener('keydown', onKey, true);
    dds[fields[0].key]?.focus();
  }
  function close(refocus = false) {
    if (!isOpen()) return;
    backdrop.remove();
    document.body.classList.remove('has-dialog');
    trigger.setAttribute('aria-expanded', 'false');
    document.removeEventListener('keydown', onKey, true);
    if (refocus) trigger.focus();
  }
  function onKey(e) {
    if (e.key === 'Escape') {
      if (dropdownOpen()) return; // the open menu closes first
      e.stopPropagation();
      close(true);
    } else if (e.key === 'Tab') {
      // keep focus inside the dialog
      const items = [...panel.querySelectorAll(FOCUSABLE)];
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
    if (e.target === backdrop) close(true);
  });
  trigger.addEventListener('click', open);

  function sync() {
    const v = values();
    let n = 0;
    for (const f of fields) {
      dds[f.key].value = v[f.key] || '';
      if (isDate(f)) {
        // nobody joined in the future, and a range can't end before it starts
        const t = today();
        const earliest = f.pairMin ? v[f.pairMin] || '' : '';
        const pairMax = f.pairMax ? v[f.pairMax] || '' : '';
        const latest = pairMax && pairMax < t ? pairMax : t;
        dds[f.key].min = earliest;
        dds[f.key].max = latest;
        const hint = earliest ? `On or after ${dayLabel(earliest)}` : pairMax ? `On or before ${dayLabel(latest)}` : '';
        hints[f.key].textContent = hint;
        hints[f.key].hidden = !hint;
      }
      const set = (v[f.key] || '') !== anyValue(f);
      boxes[f.key].classList.toggle('is-set', set);
      if (set) n++;
    }
    for (const { b, p, r } of presetBtns) {
      const on = (v[r.from.key] || '') === p.from() && !(r.to && v[r.to.key]);
      b.setAttribute('aria-pressed', String(on));
    }
    clearBtn.disabled = !n;
    summary.textContent = n ? `${n} ${n === 1 ? 'filter' : 'filters'} on` : 'Showing everything';
    count.textContent = n ? String(n) : '';
    count.hidden = !n;
    trigger.classList.toggle('is-set', n > 0);
    trigger.setAttribute('aria-label', n ? `Filters, ${n} applied` : 'Filters');
  }
  sync();

  return { el, sync, destroy: () => close() };
}

/** Row of removable chips ("Plan: Pro ×"), one per field that is not on its "any" option. */
export function filterChips({ fields, values, onRemove }) {
  const el = h('div', { class: 'chip-row', 'aria-label': 'Applied filters' });
  function sync() {
    const v = values();
    el.replaceChildren(
      ...fields
        .filter((f) => (v[f.key] || '') !== (f.type === 'date' ? '' : f.options[0].value))
        .map((f) => {
          const label = f.type === 'date' ? fmtDate(`${v[f.key]}T12:00:00`) : (f.options.find((o) => o.value === v[f.key])?.label ?? v[f.key]);
          return h(
            'button',
            { type: 'button', class: 'chip', title: `Remove ${f.label} filter`, onclick: () => onRemove(f.key) },
            h('span', { class: 'chip-key' }, `${f.label}:`),
            label,
            icon('x', 14),
          );
        }),
    );
    el.hidden = !el.childElementCount;
  }
  sync();
  return { el, sync };
}
