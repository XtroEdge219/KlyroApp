import { ApiError, get } from '../api.js';
import { asyncRegion, badge, btn, card, copyButton, dataTable, emptyState, kv, mono, statCard } from '../components.js';
import { h, icon } from '../dom.js';
import { actionLabel, describeDetails, fmtDate, fmtNum, fmtUsd, isForever, plural, relTime } from '../format.js';
import { actionMenu } from '../menu.js';
import { invalidate, loadPlans } from '../plansStore.js';
import { openPlanForm } from './planForm.js';
import { callout, fmtLimit, LIMIT_GROUPS, monthlyText, NOT_IN_APP_HELP, planBadges, planMenuItems, savePercent, yearlyText } from './planKit.js';
import { userCell } from './users.js';

const SOURCE = { admin: ['Admin grant', 'neutral'], card: ['Card', 'info'], store: ['App Store', 'success'] };

/** Whether people can buy this plan in the app today, and why (not). */
function sellable(p) {
  if (p.free) return { yes: false, reason: 'Free needs no purchase. Everyone starts here.' };
  if (!p.active) return { yes: false, reason: 'The plan is disabled, so it is hidden from the app.' };
  if (!p.productId) return { yes: false, reason: 'It has no store product id yet. Add one when you edit the plan.' };
  return { yes: true, reason: p.productIdYearly ? 'Monthly and yearly are both on sale.' : 'Only monthly is on sale.' };
}

function productRow(id) {
  // A <wbr> after each dot lets a long id wrap between its parts instead of in the middle of a word.
  const parts = id ? id.split('.').flatMap((part, i, all) => (i < all.length - 1 ? [`${part}.`, h('wbr')] : [part])) : [];
  return id ? h('span', { class: 'copy-row' }, h('code', { class: 'mono' }, parts), copyButton(id, 'Copy product id')) : h('span', { class: 'muted' }, 'Not set');
}

function numbers(p) {
  const s = p.subscribers;
  if (p.free) {
    return callout('info', h('strong', null, 'Everyone starts on Free. '), 'It has no subscriptions to count. ', h('a', { class: 'link', href: '#/students?plan=free' }, 'See who is on Free'));
  }
  const switching = s.pendingIn;
  const unmatched = s.store + s.card - s.monthly - s.yearly;
  return h(
    'div',
    { class: 'stat-grid' },
    statCard({
      label: 'Members',
      value: fmtNum(s.total),
      sub: s.total ? [s.store && `${fmtNum(s.store)} store`, s.card && `${fmtNum(s.card)} card`, s.admin && `${fmtNum(s.admin)} admin`].filter(Boolean).join(' · ') + (switching ? ` · ${fmtNum(switching)} switching in` : '') : switching ? `${fmtNum(switching)} switching in` : 'No one yet',
      href: s.total ? `#/subscriptions?state=paid&plan=${p.id}` : undefined,
    }),
    statCard({ label: 'Monthly revenue', value: fmtUsd(s.mrrUsd), sub: 'List prices, before store fees. Admin grants are left out.' }),
    statCard({ label: 'Billing', value: `${fmtNum(s.monthly)} monthly`, sub: `${fmtNum(s.yearly)} yearly${unmatched > 0 ? ` · ${fmtNum(unmatched)} not matched to a product id` : ''}` }),
    statCard({ label: 'Renewal', value: `${fmtNum(s.renewing)} renewing`, sub: `${fmtNum(s.ending)} not renewing` }),
  );
}

function pricingCard(p) {
  const sale = sellable(p);
  const save = savePercent(p);
  const list = card(
    { title: 'Pricing and store', subtitle: p.free ? 'Free has no price.' : 'Changing a price only affects new subscribers.' },
    kv(
      p.free
        ? [['Price', 'Free']]
        : [
            ['Monthly', monthlyText(p)],
            ['Yearly', h('span', null, yearlyText(p), save ? h('span', { class: 'muted' }, ` · saves ${save}% against 12 months`) : null)],
            ['Monthly product id', productRow(p.productId)],
            ['Yearly product id', productRow(p.productIdYearly)],
            ['Sellable in the app', h('div', { class: 'sellable' }, badge(sale.yes ? 'Yes' : 'No', sale.yes ? 'success' : 'neutral'), h('span', { class: 'muted' }, sale.reason))],
          ],
    ),
  );
  list.querySelectorAll('.kv-row').forEach((row, i) => i >= 2 && row.classList.add('kv-row-stack'));
  return list;
}

function featuresCard(p) {
  return card(
    { title: 'Features', subtitle: p.features.length ? 'The bullet points people see on this plan in the app' : 'The app writes these from the limits' },
    p.features.length
      ? h('ul', { class: 'note-list' }, p.features.map((f) => h('li', null, icon('check', 16), h('span', null, f))))
      : h('p', { class: 'muted' }, 'No custom features. Edit the plan to write your own bullet points; until then the app lists the main limits.'),
  );
}

function limitsCard(p) {
  const defaults = p.defaults?.limits ?? null;
  const rules = p.limitRules;
  const changed = (k) => defaults && defaults[k] !== undefined && defaults[k] !== p.limits[k];
  const total = defaults ? Object.keys(p.limits).filter(changed).length : 0;
  const value = (k, v) => (typeof v === 'boolean' ? h('span', { class: `limit-flag ${v ? 'is-on' : 'is-off'}` }, icon(v ? 'check' : 'minus', 16), h('span', null, v ? 'Yes' : 'No')) : h('span', null, fmtLimit(k, v)));
  return card(
    { title: 'Limits', subtitle: defaults ? (total ? `${plural(total, 'limit')} changed from the defaults` : 'Everything is at its default') : 'What people on this plan can do' },
    ...LIMIT_GROUPS.map((g) =>
      h(
        'div',
        { class: 'limit-group', role: 'group', 'aria-label': g.title },
        h('h4', null, g.title),
        h(
          'dl',
          { class: 'limit-lines' },
          g.keys
            .filter((k) => rules[k])
            .map((k) =>
              h(
                'div',
                { class: `limit-line${changed(k) ? ' is-changed' : ''}` },
                h('dt', null, rules[k].label),
                h('dd', null, changed(k) ? [badge('Changed', 'warn'), h('span', { class: 'muted limit-was' }, `default ${fmtLimit(k, defaults[k])}`)] : null, value(k, p.limits[k])),
              ),
            ),
        ),
      ),
    ),
  );
}

function membersCard(p) {
  const rows = p.recentSubscribers;
  const total = p.subscribers.total;
  const allLink = `#/subscriptions?state=paid&plan=${p.id}`;
  return card(
    {
      className: 'card-flush plans-card',
      title: 'Who’s on this plan',
      subtitle: total ? `${rows.length < total ? `The ${rows.length} most recent of ` : ''}${plural(total, 'member')}` : undefined,
      actions: total ? h('a', { class: 'link', href: allLink }, 'View all members') : null,
    },
    rows.length
      ? dataTable({
          caption: `People on ${p.name}`,
          rows,
          rowHref: (r) => `#/users/${r.userId}`,
          columns: [
            { label: 'Person', className: 'user-col', render: (r) => userCell({ id: r.userId, name: r.name, email: r.email }) },
            { label: 'Source', render: (r) => badge(...SOURCE[r.source]) },
            { label: 'Billing', render: (r) => (r.billing ? r.billing[0].toUpperCase() + r.billing.slice(1) : '—') },
            {
              label: 'Renews / ends',
              render: (r) => (isForever(r.expiresAt) ? 'No end date' : h('div', { class: 'cell-2' }, h('span', null, `${r.autoRenew ? 'Renews' : 'Ends'} ${fmtDate(r.expiresAt)}`), h('small', null, relTime(r.expiresAt)))),
            },
          ],
        })
      : emptyState({ iconName: 'users', title: `No one is on ${p.name} yet`, text: p.free ? 'Everyone starts on Free, so it has no subscriptions to list.' : p.active ? 'Give it to someone from Subscriptions, or people can pick it in the app.' : 'It is disabled, so nobody new can get it.' }),
  );
}

function historyCard(p) {
  return card(
    { title: 'Change history', subtitle: p.history.length ? `Last changed ${relTime(p.history[0].at)} by ${p.history[0].by}` : 'Every edit to this plan is recorded' },
    p.history.length
      ? h(
          'ul',
          { class: 'timeline' },
          p.history.map((e) =>
            h(
              'li',
              null,
              h('span', { class: 'timeline-dot' }),
              h(
                'div',
                null,
                h('p', { class: 'timeline-text' }, h('strong', null, actionLabel(e.action))),
                describeDetails(e.action, e.details) ? h('p', { class: 'timeline-body' }, describeDetails(e.action, e.details)) : null,
                h('p', { class: 'timeline-meta' }, `${e.by} · ${relTime(e.at)}`),
              ),
            ),
          ),
        )
      : h('p', { class: 'muted' }, 'No changes recorded yet. Edits made from here show up in this list and in the audit log.'),
  );
}

function aboutCard(p) {
  if (p.free) {
    return card(
      { title: 'Why some things are locked' },
      h(
        'ul',
        { class: 'note-list' },
        h('li', null, icon('lock', 16), h('span', null, h('strong', null, 'Name, rank and price can’t change. '), 'Free is every account’s starting plan, so it always comes first and costs nothing.')),
        h('li', null, icon('lock', 16), h('span', null, h('strong', null, 'It can’t be disabled or deleted. '), 'Everyone without a paid plan is on it.')),
        h('li', null, icon('pencil', 16), h('span', null, h('strong', null, 'Everything else can change. '), 'Limits, features and the description are yours to edit.')),
      ),
    );
  }
  return card(
    { title: 'About this plan' },
    h(
      'ul',
      { class: 'note-list' },
      h('li', null, icon('info', 16), h('span', null, h('strong', null, 'Live in the app. '), NOT_IN_APP_HELP)),
      h('li', null, icon('archive', 16), h('span', null, h('strong', null, 'Disable to stop new sign-ups. '), 'People already on it keep it until their access ends.')),
      h('li', null, icon('trash', 16), h('span', null, h('strong', null, p.canDelete ? 'Nobody is on it, so it can be deleted. ' : 'It can’t be deleted yet. '), p.canDelete ? 'Deleting removes it for good.' : p.deleteBlockedReason)),
    ),
  );
}

export default function planDetailPage({ params }) {
  const { id } = params;
  let region;
  const refresh = () => region.refresh();

  function view(p) {
    const done = (kind) => {
      if (kind === 'delete') location.hash = '#/plans';
      else refresh();
    };
    const actions = [
      btn('Edit', { icon: 'pencil', onclick: () => openPlanForm({ id: p.id }).then((saved) => saved && refresh()) }),
      actionMenu({ label: `More actions for ${p.name}`, items: planMenuItems(p, done) }),
    ];
    return h(
      'div',
      { class: 'stack-lg' },
      h(
        'div',
        { class: 'plan-head' },
        h(
          'div',
          { class: 'plan-head-text' },
          h('div', { class: 'plan-head-title' }, h('h1', { class: 'page-title' }, p.name), planBadges(p)),
          h('p', { class: 'page-sub' }, p.description || 'No description yet.'),
          h('p', { class: 'plan-head-id' }, 'Plan id ', mono(p.id)),
        ),
        h('div', { class: 'page-actions' }, actions),
      ),
      numbers(p),
      h('div', { class: 'grid-2 grid-top' }, h('div', { class: 'stack-lg' }, pricingCard(p), featuresCard(p), aboutCard(p)), limitsCard(p)),
      membersCard(p),
      historyCard(p),
    );
  }

  region = asyncRegion({
    label: 'Loading plan…',
    load: async () => {
      try {
        const [plan, catalog] = await Promise.all([get(`/plans/${id}`), loadPlans({ fresh: true })]);
        return { ...plan, limitRules: catalog.limitRules };
      } catch (e) {
        if (e instanceof ApiError && e.status === 404) {
          invalidate();
          return { missing: true };
        }
        throw e;
      }
    },
    view,
    emptyWhen: (d) => d.missing,
    empty: () =>
      emptyState({
        iconName: 'layers',
        title: 'This plan doesn’t exist',
        text: `There is no plan with the id “${id}”. It may have been deleted.`,
        action: btn('Back to plans', { href: '#/plans', icon: 'back' }),
      }),
  });
  region.refresh();

  const el = h('div', { class: 'plan-page' }, h('a', { class: 'back-link', href: '#/plans' }, icon('back', 16), 'Plans'), region);
  el.destroy = () => region.dispose();
  return el;
}
