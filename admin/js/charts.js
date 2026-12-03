import { pager, segmented } from './components.js';
import { h, svg, clear } from './dom.js';
import { fmtDay, fmtNum } from './format.js';

const HEIGHT = 224;
const TABLE_PAGE_SIZE = 10;
const M = { l: 36, r: 8, t: 12, b: 26 };
const GAP = 2; // surface gap between stacked segments

function niceStep(raw) {
  const pow = 10 ** Math.floor(Math.log10(Math.max(raw, 1)));
  for (const m of [1, 2, 5, 10]) if (m * pow >= raw) return m * pow;
  return 10 * pow;
}

/** Bar with only its top corners rounded (data end), flat on the baseline/stack. */
function barPath(x, y, w, height, r) {
  const rr = Math.min(r, w / 2, height);
  return `M${x},${y + height}V${y + rr}Q${x},${y} ${x + rr},${y}H${x + w - rr}Q${x + w},${y} ${x + w},${y + rr}V${y + height}Z`;
}

/**
 * Daily bar chart (single or stacked series) with a hover/keyboard readout and a table view.
 * days: [{ day: 'YYYY-MM-DD', <series.key>: number }]; series: [{ key, label, color: 'var(--…)' }]
 */
export function timeChart({ days, series, ariaLabel, totalLabel = 'Total' }) {
  const stacked = series.length > 1;
  const totals = days.map((d) => series.reduce((sum, s) => sum + (d[s.key] ?? 0), 0));
  const sums = Object.fromEntries(series.map((s) => [s.key, days.reduce((a, d) => a + (d[s.key] ?? 0), 0)]));

  const plot = h('div', { class: 'chart-plot', tabindex: '0', role: 'group', 'aria-label': `${ariaLabel}. Use the arrow keys to read each day.` });
  const tip = h('div', { class: 'chart-tip', hidden: true, role: 'status' });
  const tableView = h('div', { class: 'chart-table', hidden: true });
  const legend = stacked
    ? h(
        'ul',
        { class: 'legend' },
        series.map((s) => h('li', null, h('span', { class: 'legend-key', style: { background: s.color } }), h('span', { class: 'legend-label' }, s.label), h('span', { class: 'legend-total' }, fmtNum(sums[s.key])))),
      )
    : null;

  let svgEl = null;
  let active = -1;
  let geometry = null;

  function showTip(i) {
    active = i;
    const { band, width } = geometry;
    const day = days[i];
    clear(tip);
    tip.append(h('div', { class: 'tip-date' }, fmtDay(day.day)));
    for (const s of series) {
      tip.append(h('div', { class: 'tip-row' }, h('span', { class: 'tip-key', style: { background: s.color } }), h('strong', null, fmtNum(day[s.key] ?? 0)), h('span', { class: 'tip-label' }, s.label)));
    }
    if (stacked) tip.append(h('div', { class: 'tip-row tip-total' }, h('span', { class: 'tip-key tip-key-none' }), h('strong', null, fmtNum(totals[i])), h('span', { class: 'tip-label' }, totalLabel)));
    tip.hidden = false;
    const cx = M.l + band * i + band / 2;
    const tw = tip.offsetWidth;
    const left = Math.max(4, Math.min(width - tw - 4, cx - tw / 2));
    tip.style.left = `${left}px`;
    tip.style.top = `${M.t}px`;
    const hl = svgEl.querySelector('.hl');
    hl.setAttribute('x', M.l + band * i);
    hl.setAttribute('width', band);
    hl.style.display = '';
  }

  function hideTip() {
    active = -1;
    tip.hidden = true;
    const hl = svgEl?.querySelector('.hl');
    if (hl) hl.style.display = 'none';
  }

  function draw() {
    const width = Math.max(240, plot.clientWidth);
    const innerW = width - M.l - M.r;
    const innerH = HEIGHT - M.t - M.b;
    const n = days.length;
    const band = innerW / n;
    const barW = Math.max(3, Math.min(22, band * 0.66));
    const maxTotal = Math.max(1, ...totals);
    const step = niceStep(maxTotal / 4);
    const top = step * 4;
    const y = (v) => M.t + innerH - (v / top) * innerH;
    geometry = { band, width };

    const root = svg('svg', { width, height: HEIGHT, viewBox: `0 0 ${width} ${HEIGHT}`, role: 'img', 'aria-label': ariaLabel, class: 'chart-svg' });
    for (let t = 0; t <= 4; t++) {
      const v = t * step;
      const yy = Math.round(y(v)) + 0.5;
      root.append(svg('line', { x1: M.l, x2: width - M.r, y1: yy, y2: yy, class: t === 0 ? 'axis' : 'grid' }));
      const label = svg('text', { x: M.l - 8, y: yy + 4, 'text-anchor': 'end', class: 'tick' });
      label.textContent = fmtNum(v);
      root.append(label);
    }
    root.append(svg('rect', { class: 'hl', x: 0, y: M.t, width: band, height: innerH, style: 'display:none' }));

    const every = Math.max(1, Math.ceil(64 / band));
    days.forEach((d, i) => {
      const cx = M.l + band * i + band / 2;
      let acc = 0;
      let topSeg = -1;
      series.forEach((s, si) => {
        if ((d[s.key] ?? 0) > 0) topSeg = si;
      });
      series.forEach((s, si) => {
        const v = d[s.key] ?? 0;
        if (v <= 0) return;
        const y0 = y(acc);
        acc += v;
        const y1 = y(acc);
        const gap = si > 0 && acc - v > 0 ? GAP : 0;
        const segH = Math.max(1, y0 - y1 - gap);
        const x = cx - barW / 2;
        const el = si === topSeg
          ? svg('path', { d: barPath(x, y1, barW, segH, 3) })
          : svg('rect', { x, y: y1, width: barW, height: segH });
        el.style.fill = s.color;
        root.append(el);
      });
      if ((n - 1 - i) % every === 0) {
        const label = svg('text', { x: cx, y: HEIGHT - 6, 'text-anchor': 'middle', class: 'tick' });
        label.textContent = fmtDay(d.day);
        root.append(label);
      }
    });

    const overlay = svg('rect', { x: M.l, y: M.t, width: innerW, height: innerH, fill: 'transparent' });
    const indexAt = (e) => {
      const rect = root.getBoundingClientRect();
      return Math.max(0, Math.min(n - 1, Math.floor((e.clientX - rect.left - M.l) / band)));
    };
    overlay.addEventListener('pointermove', (e) => showTip(indexAt(e)));
    overlay.addEventListener('pointerleave', () => {
      if (document.activeElement !== plot) hideTip();
    });
    root.append(overlay);

    svgEl = root;
    const keep = active;
    plot.querySelector('svg')?.remove();
    plot.prepend(root);
    if (keep >= 0) showTip(Math.min(keep, n - 1));
    else hideTip();
  }

  plot.addEventListener('keydown', (e) => {
    if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight' && e.key !== 'Home' && e.key !== 'End') return;
    e.preventDefault();
    const n = days.length;
    let i = active < 0 ? n - 1 : active;
    if (e.key === 'ArrowLeft') i = Math.max(0, i - 1);
    else if (e.key === 'ArrowRight') i = Math.min(n - 1, i + 1);
    else i = e.key === 'Home' ? 0 : n - 1;
    showTip(i);
  });
  plot.addEventListener('focus', () => {
    if (plot.matches(':focus-visible')) showTip(days.length - 1);
  });
  plot.addEventListener('blur', hideTip);
  plot.append(tip);

  // Table view: every number reachable without the pointer, newest day first, 10 days per page.
  const rows = [...days].reverse().map((d, ri) => ({ d, total: totals[days.length - 1 - ri] }));
  const tbody = h('tbody');
  const pagerSlot = h('div');
  const drawTable = (page) => {
    const pages = Math.max(1, Math.ceil(rows.length / TABLE_PAGE_SIZE));
    const p = Math.min(Math.max(1, page), pages);
    const slice = rows.slice((p - 1) * TABLE_PAGE_SIZE, p * TABLE_PAGE_SIZE);
    tbody.replaceChildren(...slice.map(({ d, total }) => h('tr', null, h('th', { scope: 'row' }, fmtDay(d.day)), series.map((s) => h('td', { class: 'num' }, fmtNum(d[s.key] ?? 0))), stacked ? h('td', { class: 'num' }, fmtNum(total)) : null)));
    pagerSlot.replaceChildren(...(pages > 1 ? [pager({ page: p, pages, total: rows.length, pageSize: TABLE_PAGE_SIZE }, drawTable, 'days')] : []));
  };
  drawTable(1);
  tableView.append(
    h(
      'div',
      { class: 'chart-table' },
      h(
        'div',
        { class: 'table-wrap' },
        h(
          'table',
          { class: 'table table-compact' },
          h('thead', null, h('tr', null, h('th', { scope: 'col' }, 'Day'), series.map((s) => h('th', { scope: 'col', class: 'num' }, s.label)), stacked ? h('th', { scope: 'col', class: 'num' }, totalLabel) : null)),
          tbody,
        ),
      ),
      pagerSlot,
    ),
  );

  const toggle = segmented({
    label: 'Chart or table',
    value: 'chart',
    options: [
      { value: 'chart', label: 'Chart' },
      { value: 'table', label: 'Table' },
    ],
    onChange: (v) => {
      plot.hidden = v !== 'chart';
      tableView.hidden = v === 'chart';
      if (v === 'chart') draw();
    },
  });

  const root = h('div', { class: 'chart' }, h('div', { class: 'chart-toolbar' }, legend ?? h('span', { class: 'chart-total' }, h('strong', null, fmtNum(sums[series[0].key])), ' in the last ', String(days.length), ' days'), toggle), plot, tableView);

  if (typeof ResizeObserver !== 'undefined') {
    let last = 0;
    new ResizeObserver(() => {
      const w = plot.clientWidth;
      if (w && w !== last && !plot.hidden) {
        last = w;
        draw();
      }
    }).observe(plot);
  } else {
    requestAnimationFrame(draw);
  }
  return root;
}
