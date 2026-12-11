import { h } from '../dom.js';
import { fmtDate, fmtNum, plural, relTime } from '../format.js';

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

/** A titled list; `more` is an optional [label, href] link to the full page. */
function list(title, items, more) {
  return h(
    'div',
    { class: 'learning-list' },
    h('div', { class: 'learning-list-head' }, h('h4', null, title), more ? h('a', { class: 'learning-more', href: more[1] }, more[0]) : null),
    h('ul', { class: 'learning-rows' }, items),
  );
}

const row = (title, sub, end) => h('li', null, h('span', null, h('strong', null, title), h('small', null, sub)), end);

const MODE = { none: 'Not solved yet', ai: 'AI answers', manual: 'Solved by student' };

/** Role-specific block for one account: how a student is doing, or what a teacher runs. `userId` adds links to the full lists. */
export function learningView(l, userId) {
  if (!l) return null;
  const link = (label, path) => (userId ? [label, `#${path}${path.includes('?') ? '&' : '?'}${path.startsWith('/classes') ? 'teacher' : 'owner'}=${userId}`] : null);
  if (l.kind === 'teacher') {
    return h(
      'div',
      { class: 'stack' },
      tiles([['Classes', l.classes.length], ['Exams', l.exams], ['Results published', l.published], ['Question papers', l.papers ?? 0], ['Bank questions', l.bank ?? 0], ['Lesson plans', l.lessons]]),
      l.classes.length
        ? list(
            'Classes',
            l.classes.map((c) => row(c.name, [c.subject, c.section].filter(Boolean).join(' · ') || 'No subject', h('span', { class: 'learning-end' }, plural(c.students, 'student')))),
            link('Open in Classes', '/classes'),
          )
        : empty('No classes created yet.'),
      l.recentPapers?.length
        ? list(
            'Recent question papers',
            l.recentPapers.map((p) => row(p.title || 'Untitled paper', [p.subject, plural(p.questions, 'question'), relTime(p.at)].filter(Boolean).join(' · '), h('span', { class: 'learning-end muted' }, p.status === 'final' ? 'Final' : 'Draft'))),
            link(`All ${plural(l.papers, 'paper')}`, '/questions?kind=papers'),
          )
        : null,
    );
  }
  return h(
    'div',
    { class: 'stack' },
    tiles([
      ['Tests taken', l.attempts],
      ['Average score', l.avgPercent == null ? null : `${l.avgPercent}%`],
      ['Best score', l.bestPercent == null ? null : `${l.bestPercent}%`],
      ['Question sets', l.questionSets ?? 0],
      ['Study sessions', l.studySessions ?? 0],
      ['Classes joined', l.classes.length],
    ]),
    l.subjects.length ? h('p', { class: 'hint' }, `Studies ${l.subjects.join(', ')}.`) : null,
    l.recent.length
      ? list(
          'Recent tests',
          l.recent.map((a) => row(a.title, `${a.type === 'test' ? 'Mock test' : 'Practice'} · ${plural(a.questions, 'question')} · ${relTime(a.at)}`, h('span', { class: 'learning-end' }, scoreCell(a.percent)))),
        )
      : empty('No tests taken yet.'),
    l.recentSets?.length
      ? list(
          'Recent question sets',
          l.recentSets.map((s) =>
            row(
              s.title || 'Untitled set',
              [s.subject, plural(s.questions, 'question'), MODE[s.mode] ?? s.mode, relTime(s.submittedAt ?? s.at)].filter(Boolean).join(' · '),
              h('span', { class: 'learning-end' }, scoreCell(s.percent)),
            ),
          ),
          link(`All ${plural(l.questionSets, 'set')}`, '/questions?kind=sets'),
        )
      : null,
    l.classes.length
      ? list('Classes joined', l.classes.map((c) => row(c.name, `${c.teacher} · joined ${fmtDate(c.joinedAt)}`, h('span', { class: 'learning-end muted' }, c.subject || ''))))
      : null,
  );
}

export const learningTitle = (l) => (l?.kind === 'teacher' ? 'Teaching' : 'Learning progress');
