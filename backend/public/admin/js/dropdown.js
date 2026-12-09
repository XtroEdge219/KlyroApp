import { h, icon } from './dom.js';

let uid = 0;
let openMenu = null; // only one menu is open at a time

/**
 * Themed dropdown that replaces the browser's <select> (whose popup cannot be styled).
 * The returned element is the trigger button. It keeps a `value` property and fires a `change`
 * event, so it can be used wherever a <select> was: label `for`, `.value`, `addEventListener('change')`.
 *
 * options: [{ value, label, hint? }]. `filter` marks the trigger when something other than the
 * first option (the "All …" choice) is picked.
 */
export function dropdown({ options, value, onChange, ariaLabel, id, name, filter = false, block = false, prefix }) {
  const base = `dd-${++uid}`;
  let current = options.some((o) => o.value === value) ? value : options[0]?.value;
  let active = -1;
  let menu = null;
  let typed = '';
  let typedTimer;

  const labelEl = h('span', { class: 'dd-label' });
  const trigger = h(
    'button',
    {
      type: 'button', id, name, class: `dd${filter ? ' dd-filter' : ''}${block ? ' dd-block' : ''}`, 'aria-haspopup': 'listbox', 'aria-expanded': 'false',
      'aria-label': ariaLabel,
    },
    labelEl,
    icon('chevronDown', 16),
  );

  const labelOf = (v) => options.find((o) => o.value === v)?.label ?? '';
  function paint() {
    const set = filter && current !== options[0]?.value;
    // an active filter names itself ("Plan: Pro") so the bare value is never ambiguous
    const lead = prefix ?? (set ? `${ariaLabel}:` : null);
    labelEl.replaceChildren(...(lead ? [h('span', { class: 'dd-prefix' }, lead)] : []), labelOf(current));
    trigger.toggleAttribute('data-set', set);
  }
  Object.defineProperty(trigger, 'value', {
    get: () => current,
    set: (v) => {
      if (options.some((o) => o.value === v)) current = v;
      paint();
    },
  });
  paint();

  const optionEls = () => (menu ? [...menu.querySelectorAll('.dd-option')] : []);

  function highlight(i, scroll = true) {
    const els = optionEls();
    if (!els.length) return;
    active = (i + els.length) % els.length;
    els.forEach((el, n) => el.classList.toggle('is-active', n === active));
    trigger.setAttribute('aria-activedescendant', els[active].id);
    if (scroll) els[active].scrollIntoView({ block: 'nearest' });
  }

  let shown = { top: 0, left: 0 };
  function place() {
    if (!menu) return;
    const r = trigger.getBoundingClientRect();
    shown = { top: r.top, left: r.left };
    const gap = 4;
    const room = (px) => Math.max(120, px - 12);
    const below = window.innerHeight - r.bottom - gap;
    const above = r.top - gap;
    const needed = Math.min(menu.scrollHeight, 320);
    const up = below < needed && above > below;
    menu.style.minWidth = `${r.width}px`;
    menu.style.maxHeight = `${Math.min(320, room(up ? above : below))}px`;
    const w = menu.offsetWidth;
    menu.style.left = `${Math.max(8, Math.min(r.left, window.innerWidth - w - 8))}px`;
    if (up) {
      menu.style.top = '';
      menu.style.bottom = `${window.innerHeight - r.top + gap}px`;
      menu.dataset.side = 'up';
    } else {
      menu.style.bottom = '';
      menu.style.top = `${r.bottom + gap}px`;
      menu.dataset.side = 'down';
    }
  }

  function open() {
    if (menu || trigger.disabled) return;
    openMenu?.close();
    menu = h(
      'div',
      { class: 'dd-menu', role: 'listbox', id: `${base}-list`, 'aria-label': ariaLabel, onmousedown: (e) => e.preventDefault() }, // focus stays on the trigger
      options.map((o, i) =>
        h(
          'div',
          {
            class: 'dd-option', role: 'option', id: `${base}-${i}`, 'aria-selected': String(o.value === current),
            onclick: () => pick(o.value),
            onmousemove: () => active !== i && highlight(i, false),
          },
          h('span', { class: 'dd-option-text' }, h('span', null, o.label), o.hint ? h('small', null, o.hint) : null),
          icon('check', 16),
        ),
      ),
    );
    document.body.append(menu);
    trigger.setAttribute('aria-expanded', 'true');
    trigger.setAttribute('aria-controls', menu.id);
    place();
    highlight(Math.max(0, options.findIndex((o) => o.value === current)));
    document.addEventListener('mousedown', onOutside, true);
    window.addEventListener('resize', place);
    window.addEventListener('scroll', onScroll, true);
    openMenu = { close, alive: () => trigger.isConnected };
  }

  function close() {
    if (!menu) return;
    menu.remove();
    menu = null;
    active = -1;
    trigger.setAttribute('aria-expanded', 'false');
    trigger.removeAttribute('aria-controls');
    trigger.removeAttribute('aria-activedescendant');
    document.removeEventListener('mousedown', onOutside, true);
    window.removeEventListener('resize', place);
    window.removeEventListener('scroll', onScroll, true);
    if (openMenu?.close === close) openMenu = null;
  }

  function onOutside(e) {
    if (menu && (!trigger.isConnected || (!menu.contains(e.target) && !trigger.contains(e.target)))) close();
  }
  // If a scroll carried the trigger away from the menu, close; scrolling the list itself or an unrelated area is fine.
  function onScroll(e) {
    if (!menu || menu.contains(e.target)) return;
    const r = trigger.getBoundingClientRect();
    const moved = Math.abs(r.top - shown.top) > 1 || Math.abs(r.left - shown.left) > 1;
    if (moved) close();
  }

  function pick(v) {
    const changed = v !== current;
    current = v;
    paint();
    close();
    trigger.focus();
    if (changed) {
      trigger.dispatchEvent(new Event('change', { bubbles: true }));
      onChange?.(v);
    }
  }

  trigger.addEventListener('click', () => (menu ? close() : open()));
  trigger.addEventListener('blur', () => menu && close());
  trigger.addEventListener('keydown', (e) => {
    const k = e.key;
    if (!menu) {
      if (k === 'ArrowDown' || k === 'ArrowUp') {
        e.preventDefault();
        open();
      }
      return;
    }
    if (k === 'Escape') {
      e.preventDefault();
      e.stopPropagation();
      close();
    } else if (k === 'ArrowDown') {
      e.preventDefault();
      highlight(active + 1);
    } else if (k === 'ArrowUp') {
      e.preventDefault();
      highlight(active - 1);
    } else if (k === 'Home') {
      e.preventDefault();
      highlight(0);
    } else if (k === 'End') {
      e.preventDefault();
      highlight(options.length - 1);
    } else if (k === 'Enter' || k === ' ') {
      e.preventDefault();
      if (active >= 0) pick(options[active].value);
    } else if (k === 'Tab') {
      close();
    } else if (k.length === 1 && !e.ctrlKey && !e.metaKey && !e.altKey) {
      // type-ahead
      clearTimeout(typedTimer);
      typed += k.toLowerCase();
      typedTimer = setTimeout(() => (typed = ''), 600);
      const hit = options.findIndex((o) => o.label.toLowerCase().startsWith(typed));
      if (hit >= 0) highlight(hit);
    }
  });

  return trigger;
}

/** Lets another popover (the date picker) take part in the one-open-at-a-time rule. close() is called when another one opens. */
export function claimPopover(close, alive) {
  if (openMenu?.close !== close) openMenu?.close();
  openMenu = { close, alive };
}
export function releasePopover(close) {
  if (openMenu?.close === close) openMenu = null;
}

/**
 * True while a dropdown menu is open (dialogs use it so Escape closes the menu first). A menu whose trigger left the page
 * (its dialog or page was replaced while it was open) is closed here instead of counting; otherwise it would swallow every
 * later Escape and leave a clickable list floating over the next screen.
 */
export function dropdownOpen() {
  if (openMenu?.alive && !openMenu.alive()) openMenu.close();
  return openMenu !== null;
}

/** Closes whatever dropdown or popover is open. Dialogs and sheets call it as they close, so no menu outlives its form. */
export function closePopovers() {
  openMenu?.close();
  openMenu = null;
}
