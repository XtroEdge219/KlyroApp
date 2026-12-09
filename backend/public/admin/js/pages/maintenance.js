import { get, post, put } from '../api.js';
import { asyncRegion, badge, btn, card, formDialog, pageHeader, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { fmtDate, fmtDateTime, fmtNum, plural, relTime } from '../format.js';

// Housekeeping: how long AI usage rows are kept, the background jobs (scheduled announcements, retention),
// and removing the accounts automated tests leave behind.

const MIN_DAYS = 35; // same limits as the server
const MAX_DAYS = 3650;
const JOBS = {
  announcements: { label: 'Scheduled announcements', every: 'Every minute', icon: 'megaphone' },
  retention: { label: 'Delete old AI usage', every: 'Once a day', icon: 'archive' },
};

function resultText(job, r) {
  if (!r) return 'Hasn’t run yet';
  if (!r.ok) return `Failed: ${r.error ?? 'unknown error'}`;
  if (job === 'announcements') return r.sent ? `Sent ${plural(r.sent, 'announcement')}` : 'Nothing was due';
  if (job === 'retention') return r.keptDays === 0 ? 'Keeping everything (retention off)' : r.deleted ? `Deleted ${plural(r.deleted, 'row')}` : 'Nothing old enough to delete';
  return 'Done';
}

export default function maintenancePage() {
  let data = null;

  const region = asyncRegion({
    skeleton: 'form',
    label: 'Loading maintenance…',
    load: async () => (data = await get('/maintenance')),
    view,
  });

  function retentionCard(d) {
    const r = d.retention;
    const forever = h('input', { id: 'ret-forever', type: 'checkbox', role: 'switch', checked: r.aiUsageDays === 0 });
    const days = h('input', { id: 'ret-days', class: 'input', type: 'number', min: MIN_DAYS, max: MAX_DAYS, step: 1, inputmode: 'numeric', value: r.aiUsageDays || r.defaultDays || 180, required: true });
    const daysField = h(
      'div',
      { class: 'field' },
      h('label', { for: 'ret-days' }, 'Keep AI usage for'),
      h('div', { class: 'input-unit' }, days, h('span', { class: 'unit', 'aria-hidden': 'true' }, 'days')),
      h('p', { class: 'hint' }, `${MIN_DAYS}–${fmtNum(MAX_DAYS)} days. At least ${MIN_DAYS} so this month’s AI quota still counts every request; 180 keeps the panel’s 90-day comparisons complete.`),
    );
    const paint = () => {
      days.disabled = forever.checked;
      daysField.classList.toggle('is-off', forever.checked);
    };
    forever.addEventListener('change', paint);
    paint();
    const error = h('p', { class: 'form-error', role: 'alert', hidden: true });
    const save = h('button', { class: 'btn btn-primary', type: 'submit' }, icon('check', 18), h('span', null, 'Save'));
    const u = d.aiUsage;
    const form = h(
      'form',
      {
        class: 'settings-form stack',
        onsubmit: async (e) => {
          e.preventDefault();
          error.hidden = true;
          const value = forever.checked ? 0 : Number(days.value);
          if (!forever.checked && (!Number.isInteger(value) || value < MIN_DAYS || value > MAX_DAYS)) {
            error.textContent = `Enter a whole number of days from ${MIN_DAYS} to ${fmtNum(MAX_DAYS)}, or keep everything.`;
            error.hidden = false;
            days.focus();
            return;
          }
          save.disabled = true;
          try {
            data = await put('/maintenance', { aiUsageDays: value });
            toast(value ? `AI usage is now kept for ${fmtNum(value)} days` : 'AI usage is now kept forever');
            region.refresh();
          } catch (err) {
            error.textContent = err.message;
            error.hidden = false;
          } finally {
            save.disabled = false;
          }
        },
      },
      h(
        'div',
        { class: 'mini-stats' },
        h('div', { class: 'mini-stat' }, h('strong', null, fmtNum(u.total)), h('span', null, 'rows stored')),
        h('div', { class: 'mini-stat' }, h('strong', { title: u.oldest ? fmtDateTime(u.oldest) : undefined }, u.oldest ? fmtDate(u.oldest) : '—'), h('span', null, u.oldest ? `oldest, ${relTime(u.oldest)}` : 'oldest row')),
        h('div', { class: 'mini-stat' }, h('strong', { class: u.overdue ? 'count-warn' : null }, fmtNum(u.overdue)), h('span', null, 'past the limit')),
      ),
      daysField,
      h('label', { class: 'check switch-row', for: 'ret-forever' }, forever, h('span', null, h('strong', null, 'Keep everything'), h('small', null, 'Never delete AI usage. The table keeps growing.'))),
      u.overdue && r.aiUsageDays ? h('p', { class: 'callout callout-info' }, icon('info', 18), h('span', null, `${plural(u.overdue, 'row')} older than ${fmtNum(r.aiUsageDays)} days will be deleted at the next daily run, or now with “Run jobs now”.`)) : null,
      h(
        'p',
        { class: 'hint' },
        r.source === 'panel'
          ? `Set here${r.updatedBy ? ` by ${r.updatedBy}` : ''}${r.updatedAt ? ` on ${fmtDate(r.updatedAt)}` : ''}. The server default is ${r.defaultDays ? `${fmtNum(r.defaultDays)} days` : 'keep forever'}.`
          : `Using the server default (AI_USAGE_RETENTION_DAYS, else 180 days). Saving here overrides it.`,
      ),
      error,
      h('div', { class: 'btn-row' }, save),
    );
    return card({ title: 'AI usage history', subtitle: 'One row per AI request (quiz, chat, scan). Totals on the AI usage page come from these.', actions: h('span', { class: 'card-glyph', 'aria-hidden': 'true' }, icon('sparkles', 20)) }, form);
  }

  function jobsCard(d) {
    const rows = Object.entries(JOBS).map(([key, meta]) => {
      const j = d.jobs[key] ?? {};
      const failed = j.lastResult && !j.lastResult.ok;
      return h(
        'li',
        { class: 'row-item' },
        h('span', { class: 'row-icon' }, icon(meta.icon, 18)),
        h(
          'span',
          { class: 'row-text' },
          h('strong', null, meta.label),
          h('small', null, `${meta.every} · ${j.lastRunAt ? `last ran ${relTime(j.lastRunAt)}` : 'never ran'}`),
          h('small', { class: failed ? 'hint-error' : null }, resultText(key, j.lastResult)),
        ),
        failed ? badge('Failed', 'danger', 'alert') : j.lastRunAt ? badge('OK', 'success', 'check') : badge('Waiting', 'neutral'),
      );
    });
    const s = d.scheduledAnnouncements;
    return card(
      { title: 'Background jobs', subtitle: 'Run on their own; “Run jobs now” forces both' },
      h(
        'div',
        { class: 'stack' },
        h('ul', { class: 'rows' }, rows),
        h(
          'p',
          { class: 'hint' },
          s.count ? [`${plural(s.count, 'announcement')} scheduled; next `, h('a', { class: 'link', href: '#/announcements' }, fmtDateTime(s.next)), ` (${relTime(s.next)}).`] : 'No announcements are scheduled.',
        ),
        d.cron
          ? h('p', { class: 'callout callout-ok' }, icon('circleCheck', 18), h('span', null, 'Vercel Cron calls /api/cron/maintenance on a timer (CRON_SECRET is set), so scheduled announcements go out even when nobody is using the app.'))
          : h('p', { class: 'callout callout-warn' }, icon('alert', 18), h('span', null, 'CRON_SECRET isn’t set, so jobs only run while the API is in use (checked after requests, at most once a minute). Set CRON_SECRET on the server so scheduled announcements are always sent on time.')),
      ),
    );
  }

  function testAccountsCard(d) {
    const t = d.testAccounts;
    const total = t.users + t.admins;
    const remove = btn('Delete test accounts', {
      variant: 'danger',
      icon: 'trash',
      disabled: total === 0,
      title: total === 0 ? 'There are no test accounts' : undefined,
      onclick: async () => {
        let removed = null;
        const ok = await formDialog({
          title: 'Delete all test accounts?',
          description: `Removes ${[t.users ? plural(t.users, 'user') : '', t.admins ? plural(t.admins, 'admin') : ''].filter(Boolean).join(' and ')} with an @studybuddy.test email, with everything they own (subscriptions, quizzes, notes). Real accounts are never touched. This can’t be undone.`,
          fields: [{ name: 'confirm', label: 'Type DELETE to confirm', required: true, autocomplete: 'off', placeholder: 'DELETE' }],
          submitLabel: 'Delete test accounts',
          danger: true,
          onSubmit: async (v) => {
            const r = await post('/maintenance/test-accounts', { confirm: v.confirm.trim() });
            removed = r.removed;
          },
        });
        if (!ok) return;
        toast(`Deleted ${plural(removed.users, 'test user')} and ${plural(removed.admins, 'test admin')}`);
        region.refresh();
      },
    });
    return card(
      { title: 'Test accounts', subtitle: 'Made by the automated tests (…@studybuddy.test). A stopped test run can leave them behind.', className: 'card-danger-zone' },
      h(
        'div',
        { class: 'danger-row' },
        h(
          'div',
          { class: 'mini-stats mini-stats-2' },
          h('div', { class: 'mini-stat' }, h('strong', { class: t.users ? 'count-warn' : null }, fmtNum(t.users)), h('span', null, t.users === 1 ? 'test user' : 'test users')),
          h('div', { class: 'mini-stat' }, h('strong', { class: t.admins ? 'count-warn' : null }, fmtNum(t.admins)), h('span', null, t.admins === 1 ? 'test admin' : 'test admins')),
        ),
        h('div', { class: 'btn-row' }, remove),
      ),
      total === 0 ? h('p', { class: 'hint' }, 'All clean. Tests run against their own database now, so this should stay at zero.') : null,
    );
  }

  function view(d) {
    return h('div', { class: 'stack-lg' }, h('div', { class: 'grid-2 grid-top' }, retentionCard(d), jobsCard(d)), testAccountsCard(d));
  }

  const runBtn = btn('Run jobs now', {
    icon: 'refresh',
    onclick: async () => {
      runBtn.disabled = true;
      try {
        const r = await post('/maintenance/run');
        const parts = Object.entries(r.results).map(([job, res]) => resultText(job, res));
        toast(parts.length ? parts.join(' · ') : 'Jobs ran');
        region.refresh();
      } catch (e) {
        toast(e.message, 'error');
      } finally {
        runBtn.disabled = false;
      }
    },
  });

  region.refresh();
  const el = h('div', null, pageHeader({ title: 'Maintenance', subtitle: 'Data retention, background jobs and test-data cleanup. Every change is in the audit log.', actions: runBtn }), region);
  el.destroy = () => region.dispose();
  return el;
}
