import { btn } from './components.js';
import { h, icon } from './dom.js';
import { datePicker, today } from './datepicker.js';
import { dropdown, dropdownOpen } from './dropdown.js';
import { fmtDate } from './format.js';

const dayLabel = (day) => fmtDate(`${day}T12:00:00`);

let uid = 0;
const FOCUSABLE = 'a[href],button:not([disabled]),input:not([disabled]),select:not([disabled]),textarea:not([disabled]),[tabindex]:not([tabindex="-1"])';

/**
 * "Filters" button that opens a centred dialog with one labelled dropdown per field.
 * fields: [{ key, label, wide?, options: [{ value, label }] }] — the first option of each is the "any" choice.
 * A field with type: 'date' is a date picker instead (empty = any); pairMin / pairMax name the field it must not precede / follow.
 * values(): current { key: value }; onChange({ key: value }) is called on every pick.
 * Call sync() after the values changed from outside; destroy() when the page goes away.
 */
export function filterMenu({ fields, values, onChange, onClear }) {
  const base = `flt-${++uid}`;
  const dds = {};
  const hints = {};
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
  const panel = h(
    'div',
    { class: 'dialog filter-dialog', id: `${base}-panel`, role: 'dialog', 'aria-modal': 'true', 'aria-labelledby': titleId },
    h('div', { class: 'dialog-head' }, h('h2', { id: titleId }, 'Filters'), btn('', { variant: 'ghost', icon: 'x', ariaLabel: 'Close filters', onclick: () => close(true) })),
    h(
      'div',
      { class: 'filter-body' },
      h(
        'div',
        { class: 'filter-grid' },
        fields.map((f) => {
          const id = `${base}-${f.key}`;
          if (isDate(f)) {
            hints[f.key] = h('p', { class: 'filter-hint', id: `${id}-hint`, hidden: true });
            dds[f.key] = datePicker({ id, value: values()[f.key], max: today(), ariaLabel: f.label, block: true, placeholder: 'Any date', onChange: (v) => onChange({ [f.key]: v }) });
            dds[f.key].setAttribute('aria-describedby', hints[f.key].id);
          } else {
            dds[f.key] = dropdown({ id, options: f.options, value: values()[f.key], ariaLabel: f.label, block: true, onChange: (v) => onChange({ [f.key]: v }) });
          }
          return h('div', { class: f.wide ? 'filter-field filter-field-wide' : 'filter-field' }, h('label', { class: 'filter-label', for: id }, f.label), dds[f.key], hints[f.key]);
        }),
      ),
      h('div', { class: 'filter-foot' }, btn('Clear all', { variant: 'ghost', onclick: () => onClear() }), btn('Done', { variant: 'primary', onclick: () => close(true) })),
    ),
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
      if ((v[f.key] || '') !== anyValue(f)) n++;
    }
    count.textContent = n ? String(n) : '';
    count.hidden = !n;
    trigger.classList.toggle('is-set', n > 0);
    trigger.setAttribute('aria-label', n ? `Filters, ${n} applied` : 'Filters');
  }
  sync();

  return { el, sync, destroy: () => close() };
}

/** Row of removable chips ("Plan: Max ×"), one per field that is not on its "any" option. */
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
