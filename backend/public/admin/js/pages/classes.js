import { del, get, post } from '../api.js';
import { asyncRegion, avatar, badge, btn, card, confirmDialog, copyButton, dataTable, emptyState, kv, mono, pageHeader, pager, searchBox, statCard, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { fmtDate, fmtDateTime, fmtNum, plural, relTime } from '../format.js';
import { replaceQuery } from '../router.js';
import { openSheet } from '../sheet.js';

// Classes: every teacher's classes, the students who joined with the class code, the tests handed out and the
// results. Support can issue a new join code (the old one stops working, members stay) or take a student out.

const fmtCode = (code) => (code && code.length === 8 ? `${code.slice(0, 4)}-${code.slice(4)}` : code || '—');
const fmtDuration = (s) => (s == null ? '—' : s >= 3600 ? `${Math.floor(s / 3600)} h ${Math.round((s % 3600) / 60)} min` : s >= 60 ? `${Math.round(s / 60)} min` : `${s} s`);

function personCell(p, size = 28) {
  const name = p.name || p.email.split('@')[0];
  return h('a', { class: 'user-cell', href: `#/users/${p.id}` }, avatar(p.name, p.email, size), h('span', { class: 'user-cell-text' }, h('strong', null, name), h('span', null, p.email)));
}

const percentBadge = (p) => (p == null ? h('span', { class: 'muted' }, '—') : badge(`${p}%`, p >= 75 ? 'success' : p >= 50 ? 'warn' : 'danger'));

export default function classesPage({ query }) {
  const state = { q: query.q ?? '', teacher: query.teacher ?? '', page: Number(query.page) || 1 };
  let teacherLabel = '';

  const stats = asyncRegion({
    skeleton: 'stats',
    load: () => get('/classes/summary'),
    view: (s) =>
      h(
        'div',
        { class: 'stat-grid' },
        statCard({ label: 'Classes', value: fmtNum(s.classes), sub: `By ${plural(s.teachers, 'teacher')}` }),
        statCard({ label: 'Students in classes', value: fmtNum(s.students), sub: `${plural(s.enrolments, 'enrolment')} with a join code` }),
        statCard({ label: 'Tests handed out', value: fmtNum(s.assigned), sub: `${plural(s.submissions, 'submission')} in total` }),
        statCard({ label: 'Average score', value: s.avgPercent == null ? '—' : `${s.avgPercent}%`, sub: `${plural(s.submissionsWeek, 'submission')} in the last 7 days` }),
      ),
  });

  const region = asyncRegion({
    label: 'Loading classes…',
    load: async () => {
      const d = await get('/classes', { q: state.q, teacher: state.teacher, page: state.page });
      if (state.teacher && d.items[0] && !teacherLabel) {
        teacherLabel = d.items[0].teacher.email;
        paintChip();
      }
      return d;
    },
    emptyWhen: (d) => d.total === 0,
    empty: () =>
      state.q || state.teacher
        ? emptyState({ iconName: 'search', title: 'No classes match', text: 'Search by class, subject, teacher or join code.' })
        : emptyState({ iconName: 'school', title: 'No classes yet', text: 'Classes teachers create in the app show up here, with who joined and how they did.' }),
    view: (d) =>
      h(
        'div',
        null,
        dataTable({
          caption: 'Classes',
          rows: d.items,
          onRowClick: (c) => openClass(c),
          columns: [
            { label: 'Class', render: (c) => h('span', { class: 'cell-2' }, h('strong', null, c.name || 'Untitled class'), h('small', null, [c.subject, c.section].filter(Boolean).join(' · ') || '—')) },
            { label: 'Teacher', render: (c) => personCell(c.teacher) },
            { label: 'Join code', render: (c) => mono(fmtCode(c.joinCode)) },
            { label: 'Students', align: 'right', render: (c) => h('span', { class: 'cell-2' }, h('strong', null, fmtNum(c.members)), c.roster ? h('small', null, `${fmtNum(c.roster)} on the list`) : null) },
            { label: 'Tests', align: 'right', render: (c) => h('span', { class: 'cell-2' }, h('strong', null, fmtNum(c.exams)), h('small', null, `${fmtNum(c.assigned)} handed out`)) },
            { label: 'Submissions', align: 'right', render: (c) => fmtNum(c.submissions) },
            { label: 'Created', render: (c) => h('span', { title: fmtDateTime(c.createdAt) }, relTime(c.createdAt)) },
          ],
        }),
        pager(d, (page) => change({ page }), 'classes'),
      ),
  });

  function openClass(row) {
    let changed = false;
    const sheet = openSheet({ label: 'Class', wide: true });
    sheet.render({ body: h('p', { class: 'sheet-loading' }, h('span', { class: 'spinner spinner-sm' }), 'Loading class…') });
    const path = `/classes/${row.teacherId}/${encodeURIComponent(row.id)}`;

    async function load() {
      try {
        paint(await get(path));
      } catch (e) {
        sheet.render({ body: h('p', { class: 'callout callout-danger' }, icon('alert', 18), h('span', null, e.message)) });
      }
    }

    function newCode(c) {
      confirmDialog({
        title: 'Make a new join code?',
        message: `The code ${fmtCode(c.joinCode)} stops working at once. Students already in the class stay; the teacher sees the new code in the app.`,
        confirmLabel: 'Make new code',
        onConfirm: () => post(`${path}/join-code`),
      }).then((ok) => {
        if (!ok) return;
        changed = true;
        toast('New join code made');
        load();
      });
    }

    function removeMember(c, m) {
      confirmDialog({
        title: `Take ${m.name || m.email} out of ${c.name}?`,
        message: 'They stop seeing this class and its tests. Their past results stay with the teacher. They can join again with the code.',
        confirmLabel: 'Remove from class',
        danger: true,
        onConfirm: () => del(`${path}/members/${m.id}`),
      }).then((ok) => {
        if (!ok) return;
        changed = true;
        toast('Removed from the class');
        load();
      });
    }

    function paint({ class: c, members, exams, submissions, roster }) {
      sheet.render({
        head: h(
          'div',
          { class: 'fb-head' },
          h('p', { class: 'err-title' }, c.name || 'Untitled class'),
          personCell(c.teacher, 32),
        ),
        body: h(
          'div',
          { class: 'stack-lg' },
          h(
            'div',
            { class: 'cls-code' },
            h('div', { class: 'cls-code-text' }, h('span', { class: 'muted' }, 'Join code'), h('strong', { class: 'mono' }, fmtCode(c.joinCode))),
            c.joinCode ? copyButton(fmtCode(c.joinCode), 'Copy join code') : null,
            h('span', { class: 'sheet-foot-spacer' }),
            btn('New code', { size: 'sm', icon: 'refresh', onclick: () => newCode(c) }),
          ),
          kv([
            ['Subject', c.subject || '—'],
            ['Section', c.section || '—'],
            c.room ? ['Room', c.room] : null,
            c.schedule ? ['Schedule', c.schedule] : null,
            ['Created', fmtDateTime(c.createdAt)],
          ]),
          section(
            `Students who joined (${fmtNum(members.length)})`,
            members.length
              ? h(
                  'ul',
                  { class: 'rows cls-members' },
                  members.map((m) =>
                    h(
                      'li',
                      { class: 'row-item' },
                      personCell(m, 32),
                      h('span', { class: 'cls-meta' }, `${plural(m.submitted, 'test')} done · joined ${fmtDate(m.joinedAt)}`),
                      btn('', { variant: 'ghost', size: 'sm', icon: 'minus', ariaLabel: `Remove ${m.name || m.email} from the class`, onclick: () => removeMember(c, m) }),
                    ),
                  ),
                )
              : h('p', { class: 'muted' }, 'No one has joined with the code yet.'),
          ),
          section(
            `Tests (${fmtNum(exams.length)})`,
            exams.length
              ? dataTable({
                  caption: 'Tests in this class',
                  rows: exams,
                  columns: [
                    { label: 'Test', render: (e) => h('span', { class: 'cell-2' }, h('strong', null, e.title || 'Untitled test'), h('small', null, [plural(e.questions, 'question'), e.durationMinutes ? `${e.durationMinutes} min` : '', e.dueAt ? `due ${fmtDate(e.dueAt)}` : ''].filter(Boolean).join(' · '))) },
                    { label: 'Status', render: (e) => (e.assigned ? badge('Handed out', 'success') : badge(e.status === 'draft' ? 'Draft' : 'Not handed out', 'neutral')) },
                    { label: 'Done', align: 'right', render: (e) => fmtNum(e.submissions) },
                    { label: 'Average', align: 'right', render: (e) => percentBadge(e.avgPercent) },
                  ],
                })
              : h('p', { class: 'muted' }, 'No tests in this class yet.'),
          ),
          submissions.length
            ? section(
                `Latest results (${fmtNum(submissions.length)})`,
                dataTable({
                  caption: 'Latest test results',
                  rows: submissions.slice(0, 50),
                  columns: [
                    { label: 'Student', render: (s) => personCell(s.student) },
                    { label: 'Test', render: (s) => h('span', { class: 'cell-2' }, h('span', { class: 'cell-wrap' }, s.examTitle || 'Untitled test'), h('small', { title: fmtDateTime(s.at) }, relTime(s.at))) },
                    {
                      label: 'Score',
                      align: 'right',
                      render: (s) =>
                        h('span', { class: 'cell-2' }, percentBadge(s.percent), h('small', null, [`${fmtNum(s.score)} / ${fmtNum(s.total)}`, s.durationSeconds > 0 ? fmtDuration(s.durationSeconds) : ''].filter(Boolean).join(' · '))),
                    },
                  ],
                }),
              )
            : null,
          roster.length
            ? section(
                `Teacher’s own list (${fmtNum(roster.length)})`,
                h('p', { class: 'hint' }, 'Names the teacher typed into the class in the app. These aren’t accounts.'),
                h('ul', { class: 'cls-roster' }, roster.map((s) => h('li', null, h('span', null, s.name || 'Unnamed'), s.average == null ? null : h('span', { class: 'muted' }, `${Math.round(s.average)}% average`)))),
              )
            : null,
        ),
        foot: [h('span', { class: 'sheet-foot-spacer' }), btn('Close', { onclick: () => sheet.close(changed) })],
      });
    }

    load();
    sheet.closed.then((r) => {
      if (!(r || changed)) return;
      stats.refresh();
      region.refresh();
    });
  }

  const section = (title, ...children) => h('section', { class: 'sheet-section' }, h('h3', { class: 'sheet-label' }, title), ...children);

  function change(p) {
    Object.assign(state, p);
    if (!('page' in p)) state.page = 1;
    replaceQuery('/classes', { ...state, page: state.page > 1 ? state.page : '' });
    region.refresh();
  }

  const search = searchBox({ placeholder: 'Search class, subject, teacher or join code', value: state.q, onInput: (q) => change({ q }) });
  const chipSlot = h('span', { class: 'page-filter-slot' });
  function paintChip() {
    chipSlot.replaceChildren(
      state.teacher
        ? h(
            'span',
            { class: 'chip' },
            h('span', { class: 'chip-key' }, 'Teacher'),
            h('span', null, teacherLabel || 'One teacher'),
            h('button', { class: 'chip-x', type: 'button', 'aria-label': 'Show every teacher', onclick: () => { teacherLabel = ''; change({ teacher: '' }); paintChip(); } }, icon('x', 14)),
          )
        : '',
    );
  }
  paintChip();

  stats.refresh();
  region.refresh();
  const head = pageHeader({
    title: 'Classes',
    subtitle: 'Teachers’ classes, who joined with the class code, tests handed out and results.',
    actions: h('div', { class: 'page-filters' }, chipSlot, search),
  });
  const el = h('div', null, head, h('div', { class: 'stack-lg' }, stats, card({ className: 'card-flush' }, region)));
  el.destroy = () => {
    stats.dispose();
    region.dispose();
  };
  return el;
}
