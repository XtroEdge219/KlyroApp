import { h, icon } from './dom.js';
import { claimPopover, releasePopover } from './dropdown.js';

let uid = 0;

const DAY_RE = /^\d{4}-\d{2}-\d{2}$/;
const pad = (n) => String(n).padStart(2, '0');
const WEEKDAYS = ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'];
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const shown = new Intl.DateTimeFormat('en-GB', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' });
const spoken = new Intl.DateTimeFormat('en-GB', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' });

const toDay = (y, m, d) => `${String(y).padStart(4, '0')}-${pad(m + 1)}-${pad(d)}`;
const parts = (s) => ({ y: Number(s.slice(0, 4)), m: Number(s.slice(5, 7)) - 1, d: Number(s.slice(8, 10)) });
const utc = (s) => new Date(`${s}T00:00:00Z`);
const iso = (d) => d.toISOString().slice(0, 10);
const daysIn = (y, m) => new Date(Date.UTC(y, m + 1, 0)).getUTCDate();

/** True for a YYYY-MM-DD string that is a real calendar date (2026-02-31 is not). */
export function isDay(v) {
  if (typeof v !== 'string' || !DAY_RE.test(v)) return false;
  const d = utc(v);
  return !Number.isNaN(d.getTime()) && iso(d) === v;
}

/** Today in the admin's own calendar, as YYYY-MM-DD. */
export function today() {
  const n = new Date();
  return toDay(n.getFullYear(), n.getMonth(), n.getDate());
}

/** Moves a day by whole days. */
export function addDays(s, n) {
  const d = utc(s);
  d.setUTCDate(d.getUTCDate() + n);
  return iso(d);
}

/** Moves a day by whole months, keeping the day of month where it exists (31 Jan + 1 month gives 28 or 29 Feb). */
function addMonths(s, n) {
  const { y, m, d } = parts(s);
  const first = new Date(Date.UTC(y, m + n, 1));
  const fy = first.getUTCFullYear();
  const fm = first.getUTCMonth();
  return toDay(fy, fm, Math.min(d, daysIn(fy, fm)));
}

/** Mon = 0 … Sun = 6 */
const weekday = (s) => (utc(s).getUTCDay() + 6) % 7;

/**
 * Themed date picker that replaces <input type="date"> (whose calendar popup cannot be styled).
 * The returned element is the trigger button. Like dropdown() it keeps a `value` property ('' or YYYY-MM-DD),
 * `min` / `max` (days outside them cannot be picked) and fires a `change` event.
 * Focus stays on the trigger while the calendar is open and the keyboard drives it:
 * arrows ±1 day / ±1 week, Home/End week start/end, PageUp/PageDown ±1 month (Shift: year), Enter picks, Escape closes.
 */
export function datePicker({ id, value = '', min = '', max = '', onChange, ariaLabel, placeholder = 'Select date', block = false }) {
  const base = `dp-${++uid}`;
  let current = isDay(value) ? value : '';
  let lo = isDay(min) ? min : '';
  let hi = isDay(max) ? max : '';
  let pop = null;
  let cursor = '';
  let mode = 'days'; // 'days' | 'months'
  let viewYear = 0;
  let viewMonth = 0;

  const labelEl = h('span', { class: 'dd-label' });
  const trigger = h(
    'button',
    { type: 'button', id, class: `dd dp${block ? ' dd-block' : ''}`, 'aria-haspopup': 'dialog', 'aria-expanded': 'false', 'aria-label': ariaLabel },
    icon('calendar', 16),
    labelEl,
  );

  const outOfRange = (s) => Boolean((lo && s < lo) || (hi && s > hi));
  const clamp = (s) => (lo && s < lo ? lo : hi && s > hi ? hi : s);

  function paint() {
    labelEl.replaceChildren(current ? shown.format(utc(current)) : h('span', { class: 'dp-placeholder' }, placeholder));
    trigger.toggleAttribute('data-set', Boolean(current));
    trigger.setAttribute('aria-label', current ? `${ariaLabel}: ${spoken.format(utc(current))}` : `${ariaLabel}: not set`);
  }
  Object.defineProperty(trigger, 'value', {
    get: () => current,
    set: (v) => {
      current = isDay(v) ? v : '';
      paint();
      render();
    },
  });
  Object.defineProperty(trigger, 'min', {
    get: () => lo,
    set: (v) => {
      lo = isDay(v) ? v : '';
      render();
    },
  });
  Object.defineProperty(trigger, 'max', {
    get: () => hi,
    set: (v) => {
      hi = isDay(v) ? v : '';
      render();
    },
  });
  paint();

  // ── calendar ──
  const navBtn = (label, name, onclick, disabled) =>
    h('button', { type: 'button', class: 'dp-nav', 'aria-label': label, tabindex: '-1', disabled, onclick }, icon(name, 16));

  function dayCell(s, inMonth) {
    const disabled = outOfRange(s);
    return h(
      'div',
      { role: 'gridcell', 'aria-selected': String(s === current) },
      h(
        'button',
        {
          type: 'button', id: `${base}-${s}`, tabindex: '-1', disabled, 'aria-label': spoken.format(utc(s)),
          class: `dp-day${inMonth ? '' : ' is-out'}${s === current ? ' is-selected' : ''}${s === today() ? ' is-today' : ''}${s === cursor ? ' is-cursor' : ''}`,
          title: disabled ? (hi && s > hi ? 'After the latest allowed date' : 'Before the earliest allowed date') : undefined,
          onclick: () => pick(s),
        },
        String(parts(s).d),
      ),
    );
  }

  function daysView() {
    const first = toDay(viewYear, viewMonth, 1);
    const start = addDays(first, -weekday(first));
    const rows = [];
    for (let r = 0; r < 6; r++) {
      const cells = [];
      for (let c = 0; c < 7; c++) {
        const s = addDays(start, r * 7 + c);
        cells.push(dayCell(s, parts(s).m === viewMonth));
      }
      rows.push(h('div', { class: 'dp-row', role: 'row' }, cells));
    }
    const prevEnd = addDays(first, -1);
    const nextFirst = addDays(toDay(viewYear, viewMonth, daysIn(viewYear, viewMonth)), 1);
    const go = (s) => {
      viewYear = parts(s).y;
      viewMonth = parts(s).m;
      render();
    };
    return [
      h(
        'div',
        { class: 'dp-head' },
        navBtn('Previous month', 'left', () => go(prevEnd), Boolean(lo) && prevEnd < lo),
        h(
          'button',
          { type: 'button', class: 'dp-title', tabindex: '-1', title: 'Pick month and year', onclick: () => { mode = 'months'; render(); } },
          `${MONTHS[viewMonth]} ${viewYear}`,
          icon('chevronDown', 14),
        ),
        navBtn('Next month', 'right', () => go(nextFirst), Boolean(hi) && nextFirst > hi),
      ),
      h(
        'div',
        { class: 'dp-grid', role: 'grid', 'aria-label': `${MONTHS[viewMonth]} ${viewYear}` },
        h('div', { class: 'dp-row dp-weekdays', role: 'row' }, WEEKDAYS.map((w) => h('div', { role: 'columnheader', class: 'dp-wd' }, w))),
        rows,
      ),
    ];
  }

  function monthsView() {
    return [
      h(
        'div',
        { class: 'dp-head' },
        navBtn('Previous year', 'left', () => { viewYear -= 1; render(); }, Boolean(lo) && toDay(viewYear - 1, 11, 31) < lo),
        h('button', { type: 'button', class: 'dp-title', tabindex: '-1', title: 'Back to days', onclick: () => { mode = 'days'; render(); } }, String(viewYear)),
        navBtn('Next year', 'right', () => { viewYear += 1; render(); }, Boolean(hi) && toDay(viewYear + 1, 0, 1) > hi),
      ),
      h(
        'div',
        { class: 'dp-months' },
        MONTHS.map((name, m) => {
          const disabled = Boolean(lo && toDay(viewYear, m, daysIn(viewYear, m)) < lo) || Boolean(hi && toDay(viewYear, m, 1) > hi);
          const selected = Boolean(current) && parts(current).y === viewYear && parts(current).m === m;
          return h(
            'button',
            {
              type: 'button', tabindex: '-1', disabled, 'aria-label': `${name} ${viewYear}`, class: `dp-month${selected ? ' is-selected' : ''}`,
              onclick: () => {
                cursor = clamp(toDay(viewYear, m, Math.min(parts(cursor).d, daysIn(viewYear, m))));
                viewYear = parts(cursor).y;
                viewMonth = parts(cursor).m;
                mode = 'days';
                render();
              },
            },
            name.slice(0, 3),
          );
        }),
      ),
    ];
  }

  function render() {
    if (!pop) return;
    const t = today();
    pop.replaceChildren(
      ...(mode === 'days' ? daysView() : monthsView()),
      h(
        'div',
        { class: 'dp-foot' },
        h('button', { type: 'button', class: 'dp-link', tabindex: '-1', disabled: !current, onclick: () => pick('') }, 'Clear'),
        h('button', { type: 'button', class: 'dp-link', tabindex: '-1', disabled: outOfRange(t), onclick: () => pick(t) }, 'Today'),
      ),
    );
    const cell = pop.querySelector('.dp-day.is-cursor');
    if (cell) trigger.setAttribute('aria-activedescendant', cell.id);
    else trigger.removeAttribute('aria-activedescendant');
    place();
  }

  function place() {
    if (!pop) return;
    const r = trigger.getBoundingClientRect();
    const gap = 4;
    const below = window.innerHeight - r.bottom - gap;
    const above = r.top - gap;
    const up = below < pop.offsetHeight && above > below;
    const w = pop.offsetWidth;
    pop.style.left = `${Math.max(8, Math.min(r.left, window.innerWidth - w - 8))}px`;
    if (up) {
      pop.style.top = '';
      pop.style.bottom = `${window.innerHeight - r.top + gap}px`;
      pop.dataset.side = 'up';
    } else {
      pop.style.bottom = '';
      pop.style.top = `${r.bottom + gap}px`;
      pop.dataset.side = 'down';
    }
  }

  function moveCursor(next) {
    cursor = clamp(next);
    viewYear = parts(cursor).y;
    viewMonth = parts(cursor).m;
    mode = 'days';
    render();
  }

  function open() {
    if (pop || trigger.disabled) return;
    claimPopover(close, () => trigger.isConnected);
    cursor = clamp(current || today());
    viewYear = parts(cursor).y;
    viewMonth = parts(cursor).m;
    mode = 'days';
    // focus stays on the trigger, so mousedown inside the calendar must not move it
    pop = h('div', { class: 'dp-pop', role: 'dialog', 'aria-label': `Choose ${ariaLabel}`, onmousedown: (e) => e.preventDefault() });
    document.body.append(pop);
    trigger.setAttribute('aria-expanded', 'true');
    render();
    document.addEventListener('mousedown', onOutside, true);
    window.addEventListener('resize', place);
    window.addEventListener('scroll', onScroll, true);
  }

  function close() {
    if (!pop) return;
    pop.remove();
    pop = null;
    trigger.setAttribute('aria-expanded', 'false');
    trigger.removeAttribute('aria-activedescendant');
    document.removeEventListener('mousedown', onOutside, true);
    window.removeEventListener('resize', place);
    window.removeEventListener('scroll', onScroll, true);
    releasePopover(close);
  }

  function onOutside(e) {
    if (pop && !pop.contains(e.target) && !trigger.contains(e.target)) close();
  }
  function onScroll(e) {
    if (pop && !pop.contains(e.target)) place();
  }

  function pick(s) {
    if (s && (!isDay(s) || outOfRange(s))) return; // the one door a bad day could come through
    const changed = s !== current;
    current = s;
    paint();
    close();
    trigger.focus();
    if (changed) {
      trigger.dispatchEvent(new Event('change', { bubbles: true }));
      onChange?.(s);
    }
  }

  trigger.addEventListener('click', () => (pop ? close() : open()));
  trigger.addEventListener('blur', () => pop && close());
  trigger.addEventListener('keydown', (e) => {
    const k = e.key;
    if (!pop) {
      if (k === 'ArrowDown' || k === 'ArrowUp') {
        e.preventDefault();
        open();
      } else if ((k === 'Backspace' || k === 'Delete') && current) {
        e.preventDefault();
        pick('');
      }
      return;
    }
    const step = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -7, ArrowDown: 7 }[k];
    if (k === 'Escape') {
      e.preventDefault();
      e.stopPropagation();
      if (mode === 'months') {
        mode = 'days';
        render();
      } else close();
    } else if (k === 'Tab') {
      close();
    } else if (mode === 'days') {
      if (step) {
        e.preventDefault();
        moveCursor(addDays(cursor, step));
      } else if (k === 'Home' || k === 'End') {
        e.preventDefault();
        const w = weekday(cursor);
        moveCursor(addDays(cursor, k === 'Home' ? -w : 6 - w));
      } else if (k === 'PageUp' || k === 'PageDown') {
        e.preventDefault();
        moveCursor(addMonths(cursor, (k === 'PageUp' ? -1 : 1) * (e.shiftKey ? 12 : 1)));
      } else if (k === 'Enter' || k === ' ') {
        e.preventDefault();
        pick(cursor);
      }
    }
  });

  return trigger;
}
