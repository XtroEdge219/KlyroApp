import { badge } from './components.js';
import { h, icon, svg } from './dom.js';
import { fmtNum } from './format.js';

const W = 120;
const H = 40;

/** Tiny trend line with a soft area under it. `points` is a list of numbers; colour comes from `--spark`. */
export function sparkline(points, label) {
  const n = points.length;
  const max = Math.max(1, ...points);
  const x = (i) => (n > 1 ? (i / (n - 1)) * W : W / 2);
  const y = (v) => H - 3 - (v / max) * (H - 8);
  const line = points.map((v, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(v).toFixed(1)}`).join('');
  const root = svg('svg', { class: 'spark', viewBox: `0 0 ${W} ${H}`, preserveAspectRatio: 'none', role: 'img', 'aria-label': label });
  root.append(svg('path', { class: 'spark-area', d: `${line}L${W},${H}L0,${H}Z` }));
  root.append(svg('path', { class: 'spark-line', d: line, 'vector-effect': 'non-scaling-stroke' }));
  return root;
}

/** Change between two totals as a badge, or null when there is nothing to compare with. */
export function deltaBadge(now, before, title) {
  if (!before) return null;
  const pct = ((now - before) / before) * 100;
  const text = `${Math.abs(pct) < 10 ? Math.abs(pct).toFixed(1) : Math.round(Math.abs(pct))}%`;
  const el =
    pct === 0
      ? badge('No change', 'neutral')
      : badge(`${pct > 0 ? '+' : '−'}${text}`, pct > 0 ? 'success' : 'warn', pct > 0 ? 'trend' : undefined);
  el.title = title;
  return el;
}

/**
 * Headline number with a sparkline.
 * { label, value, delta?: node, subs: string[], points: number[], pointsLabel, color?: 'var(--series-1)' }
 */
export function metricCard({ label, value, delta, subs = [], points, pointsLabel, color = 'var(--series-1)' }) {
  const spark = sparkline(points, pointsLabel);
  spark.style.setProperty('--spark', color);
  return h(
    'div',
    { class: 'stat metric' },
    h('div', { class: 'stat-top' }, h('span', { class: 'stat-label' }, label), delta ?? null),
    h('div', { class: 'metric-main' }, h('span', { class: 'stat-value' }, value), spark),
    h('div', { class: 'metric-subs' }, subs.map((s) => h('span', { class: 'stat-sub' }, s))),
  );
}

/** One horizontal bar split into labelled segments, plus a legend with the numbers. items: [{ label, value, color }] */
export function breakdownBar(items, { empty }) {
  const total = items.reduce((sum, i) => sum + i.value, 0);
  const segments = items.filter((i) => i.value > 0);
  const bar = h(
    'div',
    { class: 'breakdown-bar', role: 'img', 'aria-label': total ? items.map((i) => `${i.label}: ${i.value}`).join(', ') : empty },
    segments.map((i) => {
      const seg = h('span', { class: 'breakdown-seg', title: `${i.label}: ${fmtNum(i.value)}` }, h('span', null, fmtNum(i.value)));
      seg.style.flexGrow = String(i.value);
      seg.style.background = i.color;
      return seg;
    }),
  );
  const list = h(
    'ul',
    { class: 'breakdown-list' },
    items.map((i) => {
      const key = h('span', { class: 'legend-key' });
      key.style.background = i.color;
      return h(
        'li',
        { class: i.value ? '' : 'is-zero' },
        key,
        h('span', { class: 'breakdown-label' }, i.label),
        total && i.value ? h('span', { class: 'breakdown-pct' }, `${Math.round((i.value / total) * 100)}%`) : null,
        h('strong', { class: 'breakdown-value' }, fmtNum(i.value)),
      );
    }),
  );
  return h('div', { class: 'breakdown' }, total ? bar : h('div', { class: 'breakdown-empty' }, icon('inbox', 20), h('span', null, empty)), list);
}
