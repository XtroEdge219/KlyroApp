import { h } from '../dom.js';
import { fmtDate, fmtNum, relTime } from '../format.js';

const tiles = (pairs) =>
  h('div', { class: 'mini-stats' }, pairs.map(([k, v]) => h('div', { class: 'mini-stat' }, h('strong', null, v == null ? '–' : typeof v === 'number' ? fmtNum(v) : v), h('span', null, k))));

export const dash = () => h('span', { class: 'muted' }, '–');

/** A percentage with a small bar, or a dash when there is nothing to average. */
export function scoreCell(percent) {
  if (percent == null) return dash();
  const tone = percent >= 70 ? 'good' : percent >= 40 ? 'mid' : 'low';
  return h(
    'span',
    { class: `score-cell score-${tone}`, title: `${percent}% of answers correct on average` },
    h('span', { class: 'score-bar' }, h('span', { style: `width:${Math.max(0, Math.min(100, percent))}%` })),
    h('span', { class: 'num-cell' }, `${percent}%`),
  );
}

const empty = (text) => h('p', { class: 'muted' }, text);

function list(title, items) {
  return h('div', { class: 'learning-list' }, h('h4', null, title), h('ul', { class: 'learning-rows' }, items));
}

/** Role-specific block for one account: how a student is doing, or what a teacher runs. */
export function learningView(l) {
  if (!l) return null;
  if (l.kind === 'teacher') {
    return h(
      'div',
      { class: 'stack' },
      tiles([['Classes', l.classes.length], ['Exams', l.exams], ['Published', l.published], ['Lesson plans', l.lessons]]),
      l.classes.length
        ? list(
            'Classes',
            l.classes.map((c) =>
              h('li', null, h('span', null, h('strong', null, c.name), h('small', null, [c.subject, c.section].filter(Boolean).join(' · ') || 'No subject')), h('span', { class: 'learning-end' }, `${fmtNum(c.students)} ${c.students === 1 ? 'student' : 'students'}`)),
            ),
          )
        : empty('No classes created yet.'),
    );
  }
  return h(
    'div',
    { class: 'stack' },
    tiles([['Tests taken', l.attempts], ['Average score', l.avgPercent == null ? null : `${l.avgPercent}%`], ['Best score', l.bestPercent == null ? null : `${l.bestPercent}%`]]),
    l.subjects.length ? h('p', { class: 'hint' }, `Studies ${l.subjects.join(', ')}.`) : null,
    l.recent.length
      ? list(
          'Recent tests',
          l.recent.map((a) =>
            h('li', null, h('span', null, h('strong', null, a.title), h('small', null, `${a.type === 'test' ? 'Mock test' : 'Practice'} · ${fmtNum(a.questions)} questions · ${relTime(a.at)}`)), h('span', { class: 'learning-end' }, scoreCell(a.percent))),
          ),
        )
      : empty('No tests taken yet.'),
    l.classes.length
      ? list('Classes joined', l.classes.map((c) => h('li', null, h('span', null, h('strong', null, c.name), h('small', null, `${c.teacher} · joined ${fmtDate(c.joinedAt)}`)), h('span', { class: 'learning-end muted' }, c.subject || '')))) 
      : null,
  );
}

export const learningTitle = (l) => (l?.kind === 'teacher' ? 'Teaching' : 'Learning progress');
