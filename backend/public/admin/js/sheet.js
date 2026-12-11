import { btn } from './components.js';
import { h } from './dom.js';
import { closePopovers, dropdownOpen } from './dropdown.js';

const FOCUSABLE = 'a[href],button:not([disabled]),input:not([disabled]),select:not([disabled]),textarea:not([disabled]),[tabindex]:not([tabindex="-1"])';

/**
 * A modal panel that slides in from the right (full width on phones), with a fixed header and footer
 * around a scrolling body. Focus stays inside, Escape and a click on the backdrop close it.
 *
 *   const sheet = openSheet({ label: 'Manage subscription' });   // wide: true for long forms
 *   sheet.render({ head, body, foot });   // any of the three; call again to swap content
 *   sheet.busy = true;                    // blocks closing while a request is running
 *   sheet.close(result);                  // sheet.closed resolves with `result`
 */
export function openSheet({ label, wide = false }) {
  const previous = document.activeElement;
  const head = h('header', { class: 'sheet-head' });
  const body = h('div', { class: 'sheet-body' });
  const foot = h('footer', { class: 'sheet-foot', hidden: true });
  const closeBtn = btn('', { variant: 'ghost', icon: 'x', ariaLabel: 'Close', onclick: () => api.close(false) });
  const panel = h('aside', { class: `sheet${wide ? ' sheet-wide' : ''}`, role: 'dialog', 'aria-modal': 'true', 'aria-label': label }, h('div', { class: 'sheet-top' }, h('h2', { class: 'sheet-title' }, label), closeBtn), head, body, foot);
  const backdrop = h('div', { class: 'sheet-backdrop' }, panel);

  let resolve;
  let done = false;
  const api = {
    busy: false,
    closed: new Promise((r) => {
      resolve = r;
    }),
    render({ head: headContent, body: bodyContent, foot: footContent } = {}) {
      if (headContent !== undefined) {
        head.replaceChildren(...[headContent].flat().filter(Boolean));
        head.hidden = !head.childElementCount;
      }
      if (bodyContent !== undefined) {
        body.replaceChildren(...[bodyContent].flat().filter(Boolean));
        body.scrollTop = 0;
      }
      if (footContent !== undefined) {
        foot.replaceChildren(...[footContent].flat().filter(Boolean));
        foot.hidden = !foot.childElementCount;
      }
    },
    focus() {
      (body.querySelector('input:not([disabled]), textarea, .sheet-choice input:checked') ?? closeBtn).focus();
    },
    close(result = false) {
      if (done || api.busy) return;
      done = true;
      closePopovers(); // a menu left open over the sheet must not outlive it
      document.removeEventListener('keydown', onKey, true);
      window.removeEventListener('hashchange', onRoute);
      document.body.classList.remove('has-dialog');
      backdrop.classList.add('is-closing');
      setTimeout(() => backdrop.remove(), 160);
      previous?.focus?.();
      resolve(result);
    },
  };

  function onKey(e) {
    if (e.key === 'Escape') {
      if (dropdownOpen() || document.querySelector('.backdrop')) return; // a dialog or menu on top closes first
      e.stopPropagation();
      api.close(false);
    } else if (e.key === 'Tab' && !document.querySelector('.backdrop')) {
      const items = [...panel.querySelectorAll(FOCUSABLE)].filter((el) => !el.closest('[hidden]'));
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
  // Moving to another page (a link inside the sheet, the sidebar, Back) closes it; a busy sheet is let go too.
  function onRoute() {
    api.busy = false;
    api.close(false);
  }
  backdrop.addEventListener('mousedown', (e) => {
    if (e.target === backdrop) api.close(false);
  });

  document.addEventListener('keydown', onKey, true);
  window.addEventListener('hashchange', onRoute);
  document.body.classList.add('has-dialog');
  document.body.append(backdrop);
  closeBtn.focus();
  return api;
}
