import { asyncRegion, btn, card, dataTable, emptyState, pageHeader, statCard } from '../components.js';
import { h, icon } from '../dom.js';
import { fmtNum, fmtUsd, plural } from '../format.js';
import { actionMenu } from '../menu.js';
import { loadPlans, plansNow } from '../plansStore.js';
import { openPlanForm } from './planForm.js';
import { callout, LIMIT_GROUPS, limitCell, monthlyText, NOT_IN_APP_HELP, planBadges, planMenuItems, trialDialog, yearlyText } from './planKit.js';

const sourceBits = (s) => [s.store && `${fmtNum(s.store)} store`, s.card && `${fmtNum(s.card)} card`, s.admin && `${fmtNum(s.admin)} admin`].filter(Boolean);

function planCell(p) {
  return h(
    'div',
    { class: 'plan-cell' },
    h('a', { class: 'plan-name', href: `#/plans/${p.id}` }, p.name),
    h('code', { class: 'mono plan-id' }, p.id),
    planBadges(p),
  );
}

function priceCell(p) {
  if (p.free) return h('span', { class: 'muted' }, 'Free');
  return h('div', { class: 'cell-2' }, h('span', null, monthlyText(p)), h('small', null, yearlyText(p)));
}

function membersCell(p) {
  const s = p.subscribers;
  const bits = sourceBits(s);
  return h(
    'div',
    { class: 'cell-2' },
    h('span', null, s.total ? fmtNum(s.total) : '0'),
    h('small', null, [s.total ? bits.join(' · ') : '', p.trialUsers ? `${fmtNum(p.trialUsers)} on trial` : ''].filter(Boolean).join(' · ') || 'No one yet'),
  );
}

function limitsCell(p) {
  const l = p.limits;
  return h('div', { class: 'cell-2' }, h('span', null, `${fmtNum(l.aiQuizzesPerMonth)} quizzes / month`), h('small', null, `${fmtNum(l.aiRequestsPerDay)} requests / day`));
}

function compareCard(plans, rules) {
  const keys = (g) => g.keys.filter((k) => rules[k]);
  const head = h(
    'tr',
    null,
    h('th', { scope: 'col', class: 'compare-first' }, 'Limit'),
    plans.map((p) => h('th', { scope: 'col', class: 'compare-plan' }, h('a', { class: 'link', href: `#/plans/${p.id}` }, p.name), p.active ? null : h('small', null, 'Disabled'))),
  );
  const rows = LIMIT_GROUPS.flatMap((g) => [
    h('tr', { class: 'compare-group' }, h('th', { scope: 'rowgroup', colspan: plans.length + 1 }, g.title)),
    ...keys(g).map((k) =>
      h(
        'tr',
        null,
        h('th', { scope: 'row', class: 'compare-first' }, rules[k].label),
        plans.map((p) => h('td', null, limitCell(k, p.limits[k]))),
      ),
    ),
  ]);
  return card(
    { title: 'Compare limits', subtitle: 'Every limit side by side. Open a plan to see which ones differ from the defaults.' },
    h('div', { class: 'table-wrap compare-wrap', tabindex: '0', role: 'region', 'aria-label': 'Limits compared across plans, scrolls sideways on small screens' }, h('table', { class: 'table compare' }, h('caption', { class: 'sr-only' }, 'Plan limits compared'), h('thead', null, head), h('tbody', null, rows))),
  );
}

export default function plansPage() {
  let region;
  const refresh = () => region.refresh();

  function view(d) {
    const plans = d.plans;
    const paid = plans.filter((p) => !p.free);
    const onSale = plans.filter((p) => p.active);
    const archived = plans.length - onSale.length;
    const paying = paid.reduce((n, p) => n + p.subscribers.store + p.subscribers.card, 0);
    const granted = paid.reduce((n, p) => n + p.subscribers.admin, 0);
    const revenue = paid.reduce((n, p) => n + p.subscribers.mrrUsd, 0);
    const trialPlan = plans.find((p) => p.id === d.trial.plan);
    const trialUsers = trialPlan?.trialUsers ?? 0;

    const table = dataTable({
      caption: 'Plans',
      rows: plans,
      rowHref: (p) => `#/plans/${p.id}`,
      columns: [
        { label: 'Plan', className: 'plan-col', render: planCell },
        { label: 'Price', render: priceCell },
        { label: 'Members', render: membersCell },
        { label: 'Revenue', align: 'right', render: (p) => (p.free ? h('span', { class: 'muted' }, '—') : h('div', { class: 'cell-2' }, h('span', null, fmtUsd(p.subscribers.mrrUsd)), h('small', null, 'a month'))) },
        { label: 'Key limits', render: limitsCell },
        {
          label: 'Actions',
          className: 'actions',
          render: (p) =>
            h(
              'div',
              { class: 'btn-row btn-row-tight row-actions' },
              btn('View', { variant: 'primary', size: 'sm', href: `#/plans/${p.id}`, ariaLabel: `View ${p.name}` }),
              btn('Edit', { size: 'sm', ariaLabel: `Edit ${p.name}`, onclick: () => openPlanForm({ id: p.id }).then((saved) => saved && refresh()) }),
              actionMenu({ label: `More actions for ${p.name}`, items: planMenuItems(p, refresh) }),
            ),
        },
      ],
    });

    return h(
      'div',
      { class: 'stack-lg' },
      h(
        'div',
        { class: 'stat-grid stat-grid-3' },
        statCard({ label: 'Plans on sale', value: fmtNum(onSale.length), sub: archived ? `${plural(archived, 'plan')} disabled` : 'None disabled' }),
        statCard({ label: 'Paying subscribers', value: fmtNum(paying), sub: granted ? `${fmtNum(granted)} more given by admins` : 'Through the App Store or card', href: '#/subscriptions?state=paid' }),
        statCard({ label: 'Monthly revenue', value: fmtUsd(revenue), sub: 'From list prices. Apple and Stripe fees are not deducted, and admin grants are left out.' }),
      ),
      h(
        'section',
        { class: 'card trial-strip', 'aria-label': 'Free trial' },
        h('span', { class: 'trial-icon', 'aria-hidden': 'true' }, icon('gift', 20)),
        h(
          'div',
          { class: 'trial-text' },
          d.trial.plan === 'free'
            ? [h('strong', null, 'Free trial · Off'), h('span', null, `New accounts start on ${trialPlan?.name ?? 'Free'}. Pick a trial plan to offer one again.`)]
            : [
                h('strong', null, `Free trial · ${plural(d.trial.days, 'day')} of ${trialPlan?.name ?? d.trial.plan}`),
                h('span', null, trialUsers ? `${plural(trialUsers, 'person is', 'people are')} on a trial right now. New accounts start one automatically.` : 'Nobody is on a trial right now. New accounts start one automatically.'),
              ],
        ),
        btn('Edit trial', {
          icon: 'pencil',
          onclick: async (e) => {
            const b = e.currentTarget;
            if (b.disabled) return;
            b.disabled = true; // the form fetches the current setting first; a second click must not open two
            const before = `${d.trial.days}/${d.trial.plan}`;
            const ok = await trialDialog();
            b.disabled = false;
            const now = plansNow()?.trial;
            if (ok || (now && `${now.days}/${now.plan}` !== before)) refresh(); // saved, or this page was showing an old setting
          },
        }),
      ),
      card({ className: 'card-flush plans-card', title: 'All plans', subtitle: `${plural(plans.length, 'plan')}, in plan order` }, table),
      callout('info', h('span', null, h('strong', null, 'Live in the app. '), NOT_IN_APP_HELP, ' The app re-reads the catalogue whenever the plans screen opens or the app comes back to the foreground.')),
      compareCard(plans, d.limitRules),
    );
  }

  region = asyncRegion({
    label: 'Loading plans…',
    load: () => loadPlans({ fresh: true }),
    view,
    emptyWhen: (d) => !d.plans.length,
    empty: () => emptyState({ iconName: 'layers', title: 'No plans yet', text: 'Create the first plan to start selling.' }),
  });
  region.refresh();

  const el = h(
    'div',
    { class: 'plans-page' },
    pageHeader({
      title: 'Plans',
      subtitle: 'What each plan costs, who is on it and what it unlocks. Limit changes apply to the next request.',
      actions: btn('New plan', { variant: 'primary', icon: 'plus', onclick: () => openPlanForm().then((saved) => saved && (location.hash = `#/plans/${saved.id}`)) }),
    }),
    region,
  );
  // Coming back to a tab that sat in the background re-reads the catalogue, so the page never shows (and edits) an old copy.
  let hiddenAt = 0;
  const onVisibility = () => {
    if (document.hidden) hiddenAt = Date.now();
    else if (hiddenAt && Date.now() - hiddenAt > 30_000 && !document.body.classList.contains('has-dialog')) refresh();
  };
  document.addEventListener('visibilitychange', onVisibility);
  el.destroy = () => {
    document.removeEventListener('visibilitychange', onVisibility);
    region.dispose();
  };
  return el;
}
