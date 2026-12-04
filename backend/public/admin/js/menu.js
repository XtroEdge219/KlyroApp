import { h, icon } from './dom.js';

let openMenu = null; // only one action menu is open at a time

/**
 * "⋯" button that opens a small action menu (the menu itself lives in <body>, like the dropdowns).
 * items: [{ label, icon?, onSelect, danger?, disabled?, hint? } | 'separator']
 * A disabled item with a `hint` stays reachable by keyboard and hover so the reason can be read; it just does nothing.
 */
export function actionMenu({ label, items }) {
  let menu = null;
  let active = -1;
  const trigger = h('button', { type: 'button', class: 'btn btn-ghost btn-sm btn-icon', 'aria-haspopup': 'menu', 'aria-expanded': 'false', 'aria-label': label, title: label }, icon('more', 18));

  const entries = () => (menu ? [...menu.querySelectorAll('.menu-item:not([disabled])')] : []);
  function highlight(i) {
    const els = entries();
    if (!els.length) return;
    active = (i + els.length) % els.length;
    els.forEach((el, n) => el.classList.toggle('is-active', n === active));
  }

  function place() {
    const r = trigger.getBoundingClientRect();
    const gap = 4;
    const w = menu.offsetWidth;
    const hgt = menu.offsetHeight;
    const up = window.innerHeight - r.bottom - gap < hgt && r.top > window.innerHeight - r.bottom;
    menu.style.left = `${Math.max(8, Math.min(r.right - w, window.innerWidth - w - 8))}px`;
    menu.style.top = `${up ? Math.max(8, r.top - gap - hgt) : r.bottom + gap}px`;
    menu.dataset.side = up ? 'up' : 'down';
  }

  function open() {
    if (menu) return;
    openMenu?.close();
    menu = h(
      'div',
      { class: 'dd-menu action-menu', role: 'menu', 'aria-label': label, onmousedown: (e) => e.preventDefault() },
      items.map((it) =>
        it === 'separator'
          ? h('div', { class: 'menu-sep', role: 'separator' })
          : h(
              'button',
              {
                type: 'button', role: 'menuitem', class: `menu-item${it.danger ? ' is-danger' : ''}${it.hint ? ' has-hint' : ''}`, disabled: it.disabled && !it.hint,
                'aria-disabled': it.disabled && it.hint ? 'true' : null, title: it.hint,
                onclick: () => {
                  if (it.disabled) return;
                  close();
                  trigger.focus();
                  it.onSelect();
                },
                onmousemove: (e) => {
                  const i = entries().indexOf(e.currentTarget);
                  if (i >= 0 && i !== active) highlight(i);
                },
              },
              it.icon ? icon(it.icon, 16) : null,
              it.hint ? h('span', { class: 'menu-text' }, h('span', null, it.label), h('small', null, it.hint)) : h('span', null, it.label),
            ),
      ),
    );
    document.body.append(menu);
    trigger.setAttribute('aria-expanded', 'true');
    place();
    highlight(0);
    document.addEventListener('mousedown', onOutside, true);
    document.addEventListener('keydown', onEscape, true);
    window.addEventListener('resize', close);
    window.addEventListener('scroll', onScroll, true);
    openMenu = { close };
  }

  function close() {
    if (!menu) return;
    menu.remove();
    menu = null;
    active = -1;
    trigger.setAttribute('aria-expanded', 'false');
    document.removeEventListener('mousedown', onOutside, true);
    document.removeEventListener('keydown', onEscape, true);
    window.removeEventListener('resize', close);
    window.removeEventListener('scroll', onScroll, true);
    if (openMenu?.close === close) openMenu = null;
  }
  const onOutside = (e) => {
    if (menu && !menu.contains(e.target) && !trigger.contains(e.target)) close();
  };
  const onEscape = (e) => {
    if (e.key !== 'Escape' || !menu) return;
    e.stopPropagation();
    close();
    trigger.focus();
  };
  const onScroll = (e) => {
    if (menu && !menu.contains(e.target)) close();
  };

  trigger.addEventListener('click', () => (menu ? close() : open()));
  trigger.addEventListener('blur', () => menu && close());
  trigger.addEventListener('keydown', (e) => {
    if (!menu) {
      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        e.preventDefault();
        open();
      }
      return;
    }
    if (e.key === 'Escape') {
      e.preventDefault();
      e.stopPropagation();
      close();
    } else if (e.key === 'ArrowDown') {
      e.preventDefault();
      highlight(active + 1);
    } else if (e.key === 'ArrowUp') {
      e.preventDefault();
      highlight(active - 1);
    } else if (e.key === 'Enter' || e.key === ' ') {
      e.preventDefault();
      entries()[active]?.click();
    } else if (e.key === 'Tab') {
      close();
    }
  });
  return trigger;
}

