import { del, get } from '../api.js';
import { asyncRegion, avatar, badge, btn, card, dataTable, emptyState, formDialog, kv, pageHeader, pager, searchBox, segmented, statCard, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { dropdown } from '../dropdown.js';
import { fmtDateTime, fmtNum, plural, relTime } from '../format.js';
import { replaceQuery } from '../router.js';
import { openSheet } from '../sheet.js';

// Questions: teachers' question papers and question bank, students' question sets (made from their own pages).
// Read-only for support; an item can be removed from its owner's account (audited).

const KINDS = [
  { value: 'papers', label: 'Question papers' },
  { value: 'sets', label: 'Question sets' },
  { value: 'bank', label: 'Question bank' },
];
const NOUN = { papers: ['paper', 'papers'], sets: ['set', 'sets'], bank: ['question', 'questions'] };
const DELETE_TEXT = {
  papers: ['Remove this question paper?', 'It disappears from the teacher’s account. Printed or shared copies aren’t affected.'],
  sets: ['Remove this question set?', 'It disappears from the student’s account, with their answers and marks.'],
  bank: ['Remove this bank question?', 'It disappears from the teacher’s question bank. Papers that already use it keep their copy.'],
};

// Extra filters per tab: [query key, aria label, options]
const FILTERS = {
  papers: [['status', 'Status', [['', 'Any status'], ['draft', 'Drafts'], ['final', 'Final']]]],
  sets: [
    ['mode', 'Solved', [['', 'Any progress'], ['none', 'Not solved'], ['ai', 'AI answers'], ['manual', 'Solved by student']]],
    ['submitted', 'Submitted', [['', 'Submitted or not'], ['yes', 'Submitted'], ['no', 'Not submitted']]],
  ],
  bank: [
    ['type', 'Type', [['', 'Any type'], ['mcq', 'MCQ'], ['short', 'Short answer'], ['long', 'Long answer']]],
    ['difficulty', 'Difficulty', [['', 'Any difficulty'], ['1', 'Easy'], ['2', 'Medium'], ['3', 'Hard']]],
    ['origin', 'Made by', [['', 'AI or teacher'], ['ai', 'AI'], ['manual', 'Teacher']]],
  ],
};
const FILTER_KEYS = ['status', 'mode', 'submitted', 'type', 'difficulty', 'origin'];

const TYPE = { mcq: 'MCQ', short: 'Short', long: 'Long' };
const DIFFICULTY = { 1: ['Easy', 'success'], 2: ['Medium', 'warn'], 3: ['Hard', 'danger'] };
const MODE = { none: ['Not solved', 'neutral'], ai: ['AI answers', 'info'], manual: ['Solved by student', 'brand'] };
const letter = (i) => String.fromCharCode(65 + i);

const typeSummary = (t) =>
  [t.mcq && `${fmtNum(t.mcq)} MCQ`, t.short && `${fmtNum(t.short)} short`, t.long && `${fmtNum(t.long)} long`].filter(Boolean).join(' · ') || 'No questions';

function ownerCell(o) {
  const name = o.name || o.email.split('@')[0];
  return h('a', { class: 'user-cell', href: `#/users/${o.id}` }, avatar(o.name, o.email, 28), h('span', { class: 'user-cell-text' }, h('strong', null, name), h('span', null, o.email)));
}

const titleCell = (title, sub) => h('span', { class: 'cell-2' }, h('strong', { class: 'cell-wrap' }, title || 'Untitled'), sub ? h('small', null, sub) : null);
const timeCell = (at) => h('span', { title: fmtDateTime(at) }, relTime(at));

const COLUMNS = {
  papers: [
    { label: 'Paper', render: (p) => titleCell(p.title, [p.subject, p.grade, p.chapter].filter(Boolean).join(' · ')) },
    { label: 'Teacher', render: (p) => ownerCell(p.owner) },
    { label: 'Questions', render: (p) => h('span', { class: 'cell-2' }, h('span', null, `${plural(p.questions, 'question')} · ${plural(p.marks, 'mark')}`), h('small', null, typeSummary(p.types))) },
    { label: 'Status', render: (p) => (p.status === 'final' ? badge('Final', 'success') : badge('Draft', 'neutral')) },
    { label: 'Created', render: (p) => timeCell(p.at) },
  ],
  sets: [
    { label: 'Set', render: (s) => titleCell(s.title, [s.subject, s.sources.length ? `from ${s.sources.slice(0, 2).join(', ')}${s.sources.length > 2 ? ` +${s.sources.length - 2}` : ''}` : ''].filter(Boolean).join(' · ')) },
    { label: 'Student', render: (s) => ownerCell(s.owner) },
    { label: 'Questions', render: (s) => h('span', { class: 'cell-2' }, h('span', null, plural(s.questions, 'question')), h('small', null, typeSummary(s.types))) },
    { label: 'Progress', render: (s) => badge(...(MODE[s.mode] ?? [s.mode, 'neutral'])) },
    { label: 'Result', render: (s) => (s.submittedAt ? h('span', { class: 'cell-2' }, h('strong', null, s.percent == null ? 'Submitted' : `${s.percent}%`), h('small', null, relTime(s.submittedAt))) : h('span', { class: 'muted' }, 'Not submitted')) },
    { label: 'Created', render: (s) => timeCell(s.at) },
  ],
  bank: [
    { label: 'Question', render: (q) => h('span', { class: 'cell-2' }, h('span', { class: 'fb-snippet' }, q.text), h('small', null, [q.subject, q.chapter, q.topic].filter(Boolean).join(' · '))) },
    { label: 'Teacher', render: (q) => ownerCell(q.owner) },
    { label: 'Type', render: (q) => badge(TYPE[q.type] ?? q.type, 'neutral') },
    { label: 'Difficulty', render: (q) => badge(...(DIFFICULTY[q.difficulty] ?? ['—', 'neutral'])) },
    { label: 'Made by', render: (q) => (q.origin === 'ai' ? badge('AI', 'info', 'sparkles') : badge('Teacher', 'neutral')) },
    { label: 'Added', render: (q) => timeCell(q.at) },
  ],
};

/** One question as the owner sees it: options with the right one marked, the model answer and, for sets, what the student wrote. */
function questionView(q, i, { answer, mark } = {}) {
  const chosen = Number.isInteger(answer?.choice) ? answer.choice : null;
  const options = Array.isArray(q.options) ? q.options : [];
  return h(
    'li',
    { class: 'q-item' },
    h(
      'div',
      { class: 'q-item-head' },
      h('span', { class: 'q-num' }, `Q${i + 1}`),
      badge(TYPE[q.type] ?? q.type ?? 'Question', 'neutral'),
      DIFFICULTY[q.difficulty] ? badge(DIFFICULTY[q.difficulty][0], DIFFICULTY[q.difficulty][1]) : null,
      q.fromAi ? badge('AI', 'info', 'sparkles') : null,
      h('span', { class: 'q-marks' }, mark ? `${fmtNum(mark.marks)} / ${fmtNum(mark.max)} marks` : plural(q.marks ?? 1, 'mark')),
    ),
    h('p', { class: 'q-text' }, q.text),
    q.type === 'mcq' && options.length
      ? h(
          'ol',
          { class: 'q-options' },
          options.map((o, n) =>
            h(
              'li',
              { class: `q-option${n === q.correct ? ' is-correct' : ''}${n === chosen && n !== q.correct ? ' is-wrong' : ''}` },
              h('span', { class: 'q-letter' }, letter(n)),
              h('span', { class: 'q-option-text' }, o),
              n === q.correct ? h('span', { class: 'q-tag' }, icon('check', 14), n === chosen ? 'Correct · student’s pick' : 'Correct') : null,
              n === chosen && n !== q.correct ? h('span', { class: 'q-tag' }, icon('x', 14), 'Student’s pick') : null,
            ),
          ),
        )
      : null,
    q.answer ? h('div', { class: 'q-answer' }, h('span', { class: 'q-answer-label' }, 'Model answer'), h('p', null, q.answer)) : null,
    q.explanation ? h('div', { class: 'q-answer' }, h('span', { class: 'q-answer-label' }, 'Explanation'), h('p', null, q.explanation)) : null,
    answer?.text ? h('div', { class: 'q-answer q-answer-student' }, h('span', { class: 'q-answer-label' }, 'Student’s answer'), h('p', null, answer.text)) : null,
    mark?.feedback ? h('div', { class: 'q-answer' }, h('span', { class: 'q-answer-label' }, 'Feedback'), h('p', null, mark.feedback)) : null,
  );
}

export default function questionsPage({ query }) {
  const state = {
    kind: KINDS.some((k) => k.value === query.kind) ? query.kind : 'papers',
    q: query.q ?? '',
    subject: query.subject ?? '',
    owner: query.owner ?? '',
    page: Number(query.page) || 1,
  };
  for (const k of FILTER_KEYS) state[k] = query[k] ?? '';
  let subjects = [];
  let ownerLabel = '';

  const stats = asyncRegion({
    skeleton: 'stats',
    load: () => get('/questions/summary'),
    view: (s) =>
      h(
        'div',
        { class: 'stat-grid' },
        statCard({ label: 'Question papers', value: fmtNum(s.papers), sub: `${fmtNum(s.papersFinal)} final · ${plural(s.paperTeachers, 'teacher')}`, href: '#/questions' }),
        statCard({ label: 'Question sets', value: fmtNum(s.sets), sub: `${fmtNum(s.setsSubmitted)} submitted · ${plural(s.setStudents, 'student')}`, href: '#/questions?kind=sets' }),
        statCard({ label: 'Bank questions', value: fmtNum(s.bank), sub: `${fmtNum(s.bankAi)} by AI · ${plural(s.bankTeachers, 'teacher')}`, href: '#/questions?kind=bank' }),
        statCard({ label: 'New this week', value: fmtNum(s.newWeek), sub: 'Papers and sets made in 7 days' }),
      ),
  });

  const region = asyncRegion({
    label: 'Loading questions…',
    load: async () => {
      const filters = Object.fromEntries(FILTERS[state.kind].map(([key]) => [key, state[key]]));
      const d = await get(`/questions/${state.kind}`, { q: state.q, subject: state.subject, owner: state.owner, page: state.page, ...filters });
      if (d.subjects.join('|') !== subjects.join('|')) {
        subjects = d.subjects;
        paintFilters();
      }
      if (state.owner && d.items[0] && !ownerLabel) {
        ownerLabel = d.items[0].owner.email;
        paintFilters();
      }
      return d;
    },
    emptyWhen: (d) => d.total === 0,
    empty: () => {
      const filtered = state.q || state.subject || state.owner || FILTERS[state.kind].some(([key]) => state[key]);
      if (filtered) return emptyState({ iconName: 'search', title: 'Nothing matches', text: 'Try another search or clear a filter.' });
      return {
        papers: emptyState({ iconName: 'fileText', title: 'No question papers yet', text: 'Papers teachers make in the app (Papers tab) show up here.' }),
        sets: emptyState({ iconName: 'listChecks', title: 'No question sets yet', text: 'Sets students make from their own pages show up here.' }),
        bank: emptyState({ iconName: 'book', title: 'The question bank is empty', text: 'Questions teachers save to their bank show up here.' }),
      }[state.kind];
    },
    view: (d) =>
      h(
        'div',
        null,
        dataTable({ caption: KINDS.find((k) => k.value === state.kind).label, rows: d.items, onRowClick: (row) => openItem(state.kind, row), columns: COLUMNS[state.kind] }),
        pager(d, (page) => change({ page }), NOUN[state.kind][1]),
      ),
  });

  function openItem(kind, row) {
    const sheet = openSheet({ label: { papers: 'Question paper', sets: 'Question set', bank: 'Bank question' }[kind], wide: true });
    sheet.render({ body: h('p', { class: 'sheet-loading' }, h('span', { class: 'spinner spinner-sm' }), 'Loading…') });

    function remove(item) {
      const [title, message] = DELETE_TEXT[kind];
      formDialog({
        title,
        description: message,
        fields: [{ name: 'reason', label: 'Reason', type: 'textarea', maxlength: 300, rows: 2, hint: 'Kept in the audit log. The owner isn’t notified.' }],
        submitLabel: 'Remove',
        danger: true,
        onSubmit: ({ reason }) => del(`/questions/${kind}/${item.owner.id}/${encodeURIComponent(item.id)}`, { reason: reason.trim() }),
      }).then((ok) => {
        if (!ok) return;
        toast('Removed from their account');
        sheet.close(true);
      });
    }

    function paint(item) {
      const answers = item.answers ?? {};
      const evaluation = item.evaluation ?? {};
      const list = kind === 'bank' ? [item] : (item.items ?? []);
      const facts =
        kind === 'papers'
          ? [
              ['Subject', item.subject || '—'],
              ['Class / grade', item.grade || '—'],
              ['Chapter', item.chapter || '—'],
              ['School', item.schoolName || '—'],
              ['Time allowed', item.durationMinutes ? `${fmtNum(item.durationMinutes)} minutes` : '—'],
              ['Questions', `${plural(item.questions, 'question')} · ${plural(item.marks, 'mark')} (${typeSummary(item.types)})`],
              ['Created', fmtDateTime(item.at)],
            ]
          : kind === 'sets'
            ? [
                ['Subject', item.subject || '—'],
                ['Made from', item.sources.length ? item.sources.join(', ') : '—'],
                ['Source text', item.sourceLength ? `${fmtNum(item.sourceLength)} characters` : '—'],
                ['Questions', `${plural(item.questions, 'question')} (${typeSummary(item.types)})`],
                ['Progress', MODE[item.mode]?.[0] ?? item.mode],
                ['Result', item.submittedAt ? `${item.percent == null ? 'Submitted' : `${item.percent}%`} · ${fmtDateTime(item.submittedAt)}` : 'Not submitted'],
                ['Created', fmtDateTime(item.at)],
              ]
            : [
                ['Subject', item.subject || '—'],
                ['Chapter', item.chapter || '—'],
                ['Topic', item.topic || '—'],
                ['Made by', item.origin === 'ai' ? 'AI' : 'Teacher'],
                ['Added', fmtDateTime(item.at)],
              ];
      sheet.render({
        head: h(
          'div',
          { class: 'fb-head' },
          ownerCell(item.owner),
          kind === 'bank' ? null : h('p', { class: 'err-title' }, item.title || 'Untitled'),
          h(
            'div',
            { class: 'badge-row' },
            kind === 'papers' ? (item.status === 'final' ? badge('Final', 'success') : badge('Draft', 'neutral')) : null,
            kind === 'sets' ? badge(...(MODE[item.mode] ?? [item.mode, 'neutral'])) : null,
            kind === 'sets' && item.submittedAt ? badge(item.percent == null ? 'Submitted' : `${item.percent}%`, 'success') : null,
          ),
        ),
        body: h(
          'div',
          { class: 'stack' },
          kv(facts),
          item.instructions ? h('div', { class: 'fb-message' }, h('p', { class: 'q-answer-label' }, 'Instructions'), h('p', { class: 'fb-message-text' }, item.instructions)) : null,
          list.length
            ? h('ol', { class: 'q-list', 'aria-label': 'Questions' }, list.map((q, i) => questionView(q, i, kind === 'sets' ? { answer: answers[q.id], mark: evaluation[q.id] } : {})))
            : h('p', { class: 'muted' }, 'No questions in it yet.'),
          item.sourceExcerpt
            ? h('details', { class: 'err-stack' }, h('summary', null, `Source text (first ${fmtNum(item.sourceExcerpt.length)} characters)`), h('p', { class: 'doc-text' }, item.sourceExcerpt))
            : null,
        ),
        foot: [
          btn('Remove', { variant: 'ghost', icon: 'trash', onclick: () => remove(item) }),
          h('span', { class: 'sheet-foot-spacer' }),
          btn('Close', { onclick: () => sheet.close(false) }),
        ],
      });
    }

    if (kind === 'bank') paint(row);
    else
      get(`/questions/${kind}/${row.owner.id}/${encodeURIComponent(row.id)}`)
        .then((d) => paint(d.item))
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
    const q = { ...state, kind: state.kind === 'papers' ? '' : state.kind, page: state.page > 1 ? state.page : '' };
    replaceQuery('/questions', q);
    region.refresh();
  }

  const tabs = segmented({
    label: 'Show',
    options: KINDS,
    value: state.kind,
    onChange: (v) => {
      subjects = [];
      for (const k of FILTER_KEYS) state[k] = '';
      state.subject = '';
      change({ kind: v });
      paintFilters();
    },
  });
  const search = searchBox({ placeholder: 'Search titles, subjects, names or email', value: state.q, onInput: (q) => change({ q }) });
  const filterSlot = h('div', { class: 'page-filters q-filters' });
  function paintFilters() {
    const subjectOptions = [{ value: '', label: 'Any subject' }, ...subjects.map((s) => ({ value: s, label: s }))];
    if (state.subject && !subjects.includes(state.subject)) subjectOptions.push({ value: state.subject, label: state.subject });
    filterSlot.replaceChildren(
      state.owner
        ? h(
            'span',
            { class: 'chip' },
            h('span', { class: 'chip-key' }, 'Owner'),
            h('span', null, ownerLabel || 'One account'),
            h('button', { class: 'chip-x', type: 'button', 'aria-label': 'Show everyone', onclick: () => { ownerLabel = ''; change({ owner: '' }); paintFilters(); } }, icon('x', 14)),
          )
        : '',
      dropdown({ options: subjectOptions, value: state.subject, ariaLabel: 'Subject', onChange: (v) => change({ subject: v }) }),
      ...FILTERS[state.kind].map(([key, label, opts]) =>
        dropdown({ options: opts.map(([value, text]) => ({ value, label: text })), value: state[key], ariaLabel: label, onChange: (v) => change({ [key]: v }) }),
      ),
    );
  }
  paintFilters();

  stats.refresh();
  region.refresh();
  const head = pageHeader({ title: 'Questions', subtitle: 'Question papers and the question bank teachers build, and the question sets students make from their own pages.', actions: search });
  head.append(h('div', { class: 'page-tabs' }, tabs), filterSlot);
  const el = h('div', null, head, h('div', { class: 'stack-lg' }, stats, card({ className: 'card-flush' }, region)));
  el.destroy = () => {
    stats.dispose();
    region.dispose();
  };
  return el;
}
