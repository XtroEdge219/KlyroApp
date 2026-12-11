import { del, download, get } from '../api.js';
import { asyncRegion, avatar, badge, btn, card, dataTable, emptyState, formDialog, kv, pageHeader, pager, searchBox, segmented, statCard, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { fmtDateTime, fmtNum, plural, relTime } from '../format.js';
import { replaceQuery } from '../router.js';
import { openSheet } from '../sheet.js';

// Library: what people added to their study library (files, notes, links, scanned pages), for support and
// moderation. Opening an item shows its stored text and scanned pages; removing it is audited.

const KIND_TABS = [
  { value: '', label: 'All' },
  { value: 'pdf', label: 'PDFs' },
  { value: 'image', label: 'Pictures & scans' },
  { value: 'note', label: 'Notes' },
  { value: 'link', label: 'Links' },
];
const KIND = { pdf: ['PDF', 'fileText'], image: ['Picture', 'image'], note: ['Note', 'pencil'], link: ['Link', 'link'] };

const fmtBytes = (n) => (n >= 1048576 ? `${(n / 1048576).toFixed(1)} MB` : n >= 1024 ? `${Math.round(n / 1024)} KB` : `${fmtNum(n)} B`);

function ownerCell(o) {
  const name = o.name || o.email.split('@')[0];
  return h('a', { class: 'user-cell', href: `#/users/${o.id}` }, avatar(o.name, o.email, 28), h('span', { class: 'user-cell-text' }, h('strong', null, name), h('span', null, o.email)));
}

function itemCell(d) {
  const [, iconName] = KIND[d.kind] ?? ['', 'fileText'];
  return h('span', { class: 'user-cell' }, h('span', { class: 'row-icon' }, icon(iconName, 16)), h('span', { class: 'cell-2' }, h('strong', { class: 'cell-wrap' }, d.title || 'Untitled'), h('small', null, d.subject || 'No subject')));
}

const sizeText = (d) => [d.pages ? plural(d.pages, 'page') : '', d.chars ? `${fmtNum(d.chars)} characters` : 'No text'].filter(Boolean).join(' · ');

/** A scanned page as a data: URL (the panel's CSP allows data: images, not blob:). */
async function scanImage(path) {
  const { blob } = await download(path);
  return new Promise((resolve, reject) => {
    const r = new FileReader();
    r.onload = () => resolve(r.result);
    r.onerror = () => reject(new Error('Couldn’t read the picture.'));
    r.readAsDataURL(blob);
  });
}

export default function libraryPage({ query }) {
  const state = {
    kind: KIND_TABS.some((t) => t.value === query.kind) ? query.kind : '',
    q: query.q ?? '',
    owner: query.owner ?? '',
    page: Number(query.page) || 1,
  };
  let ownerLabel = '';

  const stats = asyncRegion({
    skeleton: 'stats',
    load: () => get('/library/summary'),
    view: (s) =>
      h(
        'div',
        { class: 'stat-grid' },
        statCard({ label: 'Library items', value: fmtNum(s.total), sub: `Kept by ${plural(s.owners, 'person', 'people')}` }),
        statCard({ label: 'Files', value: fmtNum(s.pdf + s.image), sub: `${plural(s.pdf, 'PDF')} · ${plural(s.image, 'picture')}`, href: '#/library?kind=pdf' }),
        statCard({ label: 'Scanned pages', value: fmtNum(s.scanPages), sub: `${fmtBytes(s.scanBytes)} stored`, href: '#/library?kind=image' }),
        statCard({ label: 'Added this week', value: fmtNum(s.newWeek), sub: `${fmtNum(s.withText)} items have readable text` }),
      ),
  });

  const region = asyncRegion({
    label: 'Loading library…',
    load: async () => {
      const d = await get('/library', { kind: state.kind, q: state.q, owner: state.owner, page: state.page });
      if (state.owner && d.items[0] && !ownerLabel) {
        ownerLabel = d.items[0].owner.email;
        paintChip();
      }
      return d;
    },
    emptyWhen: (d) => d.total === 0,
    empty: () =>
      state.q || state.owner || state.kind
        ? emptyState({ iconName: 'search', title: 'Nothing matches', text: 'Try another search or type.' })
        : emptyState({ iconName: 'book', title: 'No library items yet', text: 'Files, notes, links and scans people add in the app show up here.' }),
    view: (d) =>
      h(
        'div',
        null,
        dataTable({
          caption: 'Library items',
          rows: d.items,
          onRowClick: (row) => openItem(row),
          columns: [
            { label: 'Item', render: itemCell },
            { label: 'Owner', render: (row) => ownerCell(row.owner) },
            { label: 'Type', render: (row) => badge(KIND[row.kind]?.[0] ?? row.kind, 'neutral') },
            { label: 'Content', render: (row) => h('span', { class: 'cell-2' }, h('span', null, sizeText(row)), row.scans ? h('small', null, plural(row.scans, 'scanned page')) : null) },
            { label: 'Added', render: (row) => h('span', { title: fmtDateTime(row.at) }, relTime(row.at)) },
          ],
        }),
        pager(d, (page) => change({ page }), 'items'),
      ),
  });

  function openItem(row) {
    const sheet = openSheet({ label: 'Library item', wide: true });
    const path = `/library/${row.ownerId}/${encodeURIComponent(row.id)}`;
    sheet.render({ body: h('p', { class: 'sheet-loading' }, h('span', { class: 'spinner spinner-sm' }), 'Loading…') });

    function remove(d) {
      formDialog({
        title: 'Remove this library item?',
        description: `“${d.title || 'Untitled'}”${d.scans.length ? ` and its ${plural(d.scans.length, 'scanned page')} disappear` : ' disappears'} from their account. A copy already on their phone stays until the app next syncs.`,
        fields: [{ name: 'reason', label: 'Reason', type: 'textarea', maxlength: 300, rows: 2, hint: 'Kept in the audit log. The owner isn’t notified.' }],
        submitLabel: 'Remove',
        danger: true,
        onSubmit: ({ reason }) => del(path, { reason: reason.trim() }),
      }).then((ok) => {
        if (!ok) return;
        toast('Removed from their library');
        sheet.close(true);
      });
    }

    function scanTile(d, s) {
      const frame = h('button', { class: 'scan-tile', type: 'button', 'aria-label': `Show page ${s.page}` }, icon('image', 22), h('span', null, `Page ${s.page}`), h('small', null, fmtBytes(s.bytes)));
      frame.addEventListener('click', async () => {
        if (frame.dataset.loaded) return;
        frame.disabled = true;
        frame.replaceChildren(h('span', { class: 'spinner spinner-sm' }));
        try {
          const src = await scanImage(`${path}/scans/${s.page}`);
          const img = h('img', { src, alt: `Scanned page ${s.page} of ${d.title || 'this item'}`, loading: 'lazy' });
          const fig = h('figure', { class: 'scan-figure' }, img, h('figcaption', null, `Page ${s.page} · ${fmtBytes(s.bytes)}`));
          frame.replaceWith(fig);
        } catch (e) {
          frame.disabled = false;
          frame.replaceChildren(icon('alert', 18), h('span', null, 'Try again'), h('small', null, e.message));
        }
      });
      return frame;
    }

    function paint(d) {
      const [kindLabel] = KIND[d.kind] ?? [d.kind];
      sheet.render({
        head: h('div', { class: 'fb-head' }, h('p', { class: 'err-title' }, d.title || 'Untitled'), ownerCell(d.owner)),
        body: h(
          'div',
          { class: 'stack-lg' },
          kv([
            ['Type', kindLabel],
            ['Subject', d.subject || '—'],
            ['Pages', d.pages ? fmtNum(d.pages) : '—'],
            ['Stored text', d.chars ? `${fmtNum(d.chars)} characters` : 'None'],
            ['Added', fmtDateTime(d.at)],
          ]),
          d.topics.length ? h('div', { class: 'badge-row' }, d.topics.slice(0, 20).map((t) => badge(t, 'neutral'))) : null,
          d.summary ? h('section', { class: 'sheet-section' }, h('h3', { class: 'sheet-label' }, 'Summary'), h('p', { class: 'doc-text' }, d.summary)) : null,
          d.scans.length
            ? h(
                'section',
                { class: 'sheet-section' },
                h('div', { class: 'sheet-label-row' }, h('h3', { class: 'sheet-label' }, `Scanned pages (${fmtNum(d.scans.length)})`), h('span', { class: 'sheet-label-note' }, 'Tap a page to load it')),
                h('div', { class: 'scan-grid' }, d.scans.map((s) => scanTile(d, s))),
              )
            : null,
          h(
            'section',
            { class: 'sheet-section' },
            h('div', { class: 'sheet-label-row' }, h('h3', { class: 'sheet-label' }, 'Stored text'), d.chars > d.excerpt.length ? h('span', { class: 'sheet-label-note' }, `First ${fmtNum(d.excerpt.length)} of ${fmtNum(d.chars)} characters`) : null),
            d.excerpt ? h('div', { class: 'doc-text doc-excerpt' }, d.excerpt) : h('p', { class: 'muted' }, 'No text was stored for this item. Chat and flashcards fall back to its topic.'),
          ),
        ),
        foot: [btn('Remove', { variant: 'ghost', icon: 'trash', onclick: () => remove(d) }), h('span', { class: 'sheet-foot-spacer' }), btn('Close', { onclick: () => sheet.close(false) })],
      });
    }

    get(path)
      .then((r) => paint(r.item))
      .catch((e) => sheet.render({ body: h('p', { class: 'callout callout-danger' }, icon('alert', 18), h('span', null, e.message)) }));
    sheet.closed.then((r) => {
      if (!r) return;
      stats.refresh();
      region.refresh();
    });
  }

  function change(p) {
    Object.assign(state, p);
    if (!('page' in p)) state.page = 1;
    replaceQuery('/library', { ...state, page: state.page > 1 ? state.page : '' });
    region.refresh();
  }

  const tabs = segmented({ label: 'Type', options: KIND_TABS, value: state.kind, onChange: (v) => change({ kind: v }) });
  const search = searchBox({ placeholder: 'Search titles, subjects, names or email', value: state.q, onInput: (q) => change({ q }) });
  const chipSlot = h('span', { class: 'page-filter-slot' });
  function paintChip() {
    chipSlot.replaceChildren(
      state.owner
        ? h(
            'span',
            { class: 'chip' },
            h('span', { class: 'chip-key' }, 'Owner'),
            h('span', null, ownerLabel || 'One account'),
            h('button', { class: 'chip-x', type: 'button', 'aria-label': 'Show everyone', onclick: () => { ownerLabel = ''; change({ owner: '' }); paintChip(); } }, icon('x', 14)),
          )
        : '',
    );
  }
  paintChip();

  stats.refresh();
  region.refresh();
  const head = pageHeader({ title: 'Library', subtitle: 'Files, notes, links and scanned pages people keep in their study library.', actions: h('div', { class: 'page-filters' }, chipSlot, search) });
  head.append(h('div', { class: 'page-tabs' }, tabs));
  const el = h('div', null, head, h('div', { class: 'stack-lg' }, stats, card({ className: 'card-flush' }, region)));
  el.destroy = () => {
    stats.dispose();
    region.dispose();
  };
  return el;
}
