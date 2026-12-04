// Small pieces every people / plan / usage page shares. The account list itself lives in the Students and Teachers pages.
import { avatar, badge } from '../components.js';
import { h } from '../dom.js';
import { PLAN_LABEL } from '../format.js';

export const planBadge = (plan) => badge(PLAN_LABEL[plan] ?? plan, { free: 'neutral', trial: 'info', pro: 'success', max: 'warn' }[plan] ?? 'brand');

export const userCell = (u) =>
  h('a', { class: 'user-cell', href: `#/users/${u.id}` }, avatar(u.name, u.email), h('span', { class: 'user-cell-text' }, h('strong', null, u.name || u.email.split('@')[0]), h('span', null, u.email)));
