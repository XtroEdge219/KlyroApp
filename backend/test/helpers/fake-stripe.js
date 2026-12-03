// An in-memory stand-in for the parts of Stripe the billing code calls. Webhook signatures are
// the real thing (Stripe's own offline signing helpers), everything else is simulated.
import Stripe from 'stripe';

export const WEBHOOK_SECRET = 'whsec_test_studybuddy';
const real = new Stripe('sk_test_offline');
const DAY = 24 * 60 * 60;
const now = () => Math.floor(Date.now() / 1000);

export function createFakeStripe() {
  let seq = 0;
  const id = (p) => `${p}_${Date.now().toString(36)}${(++seq).toString(36)}`;
  const priceMap = new Map(); // id → price
  const customers = new Map();
  const sessions = new Map();
  const subs = new Map();
  const calls = [];

  const periodEnd = (price) => now() + (price.recurring.interval === 'year' ? 365 : 30) * DAY;

  function makeSub(session, price) {
    const sub = {
      id: id('sub'),
      object: 'subscription',
      status: 'active',
      customer: session.customer,
      cancel_at_period_end: false,
      cancel_at: null,
      ended_at: null,
      canceled_at: null,
      livemode: false,
      metadata: { ...session.subscription_data?.metadata },
      latest_invoice: id('in'),
      items: {
        data: [
          {
            id: id('si'),
            price: { id: price.id, lookup_key: price.lookup_key, unit_amount: price.unit_amount },
            current_period_start: now(),
            current_period_end: periodEnd(price),
          },
        ],
      },
    };
    subs.set(sub.id, sub);
    return sub;
  }

  const fake = { calls, priceMap, subs, sessions, webhooks: real.webhooks };
  fake.prices = {
    async list({ lookup_keys: keys }) {
      calls.push(['prices.list', keys]);
      return {
        data: [...priceMap.values()].filter((p) => p.active && keys.includes(p.lookup_key)).slice(0, 1),
      };
    },
    async create(params) {
      calls.push(['prices.create', params.lookup_key]);
      for (const p of priceMap.values()) if (p.lookup_key === params.lookup_key) p.lookup_key = null;
      const price = { id: id('price'), active: true, ...params };
      priceMap.set(price.id, price);
      return price;
    },
  };
  fake.customers = {
    async create(params) {
      calls.push(['customers.create', params.email]);
      const c = { id: id('cus'), ...params };
      customers.set(c.id, c);
      return c;
    },
  };
  fake.checkout = {
    sessions: {
      async create(params) {
        calls.push(['checkout.sessions.create', params.line_items[0].price]);
        const session = {
          id: id('cs_test'),
          status: 'open',
          payment_status: 'unpaid',
          subscription: null,
          url: `https://checkout.stripe.test/${seq}`,
          ...params,
        };
        sessions.set(session.id, session);
        return session;
      },
      async retrieve(sessionId) {
        const s = sessions.get(sessionId);
        if (!s) throw Object.assign(new Error('No such checkout session'), { type: 'StripeInvalidRequestError' });
        return s;
      },
    },
  };
  fake.subscriptions = {
    async retrieve(subId) {
      const s = subs.get(subId);
      if (!s) throw Object.assign(new Error('No such subscription'), { type: 'StripeInvalidRequestError' });
      return structuredClone(s);
    },
    async update(subId, params) {
      calls.push(['subscriptions.update', subId, Object.keys(params)]);
      const s = subs.get(subId);
      if (params.cancel_at_period_end !== undefined) s.cancel_at_period_end = params.cancel_at_period_end;
      if (params.metadata) s.metadata = params.metadata;
      if (params.items) {
        const price = priceMap.get(params.items[0].price);
        const item = s.items.data[0];
        item.price = { id: price.id, lookup_key: price.lookup_key, unit_amount: price.unit_amount };
        item.current_period_start = now();
        item.current_period_end = periodEnd(price);
      }
      return structuredClone(s);
    },
    async cancel(subId) {
      calls.push(['subscriptions.cancel', subId]);
      const s = subs.get(subId);
      s.status = 'canceled';
      s.ended_at = now();
      s.canceled_at = now();
      return structuredClone(s);
    },
  };
  fake.billingPortal = {
    sessions: {
      async create(params) {
        calls.push(['billingPortal.sessions.create', params.customer, params.return_url]);
        return { id: id('bps'), url: `https://billing.stripe.test/${params.customer}` };
      },
    },
  };

  /** The customer paid on the hosted page: the session completes and a subscription exists. */
  fake.completeCheckout = (sessionId) => {
    const session = sessions.get(sessionId);
    const price = priceMap.get(session.line_items[0].price);
    const sub = makeSub(session, price);
    session.status = 'complete';
    session.payment_status = 'paid';
    session.subscription = sub.id;
    return sub;
  };

  /** A signed webhook request body + header for an event about [object]. */
  fake.signedEvent = (type, object) => {
    const payload = JSON.stringify({ id: id('evt'), object: 'event', type, data: { object } });
    const header = real.webhooks.generateTestHeaderString({ payload, secret: WEBHOOK_SECRET });
    return { payload, header };
  };

  return fake;
}
