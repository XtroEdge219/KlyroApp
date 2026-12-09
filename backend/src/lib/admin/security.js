import net from 'node:net';
import { query } from '../db.js';
import { badRequest, HttpError } from '../http.js';

// Panel-wide sign-in rules, stored in app_settings key `admin_security`:
//   ipAllowlist        addresses / CIDR ranges allowed to use /api/admin (empty = anywhere). ADMIN_IP_ALLOWLIST in the
//                      environment adds entries that the panel can't remove (e.g. the office range).
//   requireTwoFactor   admins without two-step sign-in must set it up before they can do anything else.
// Read on every admin request, so it is cached for a few seconds (other instances see a change within CACHE_MS).

const CACHE_MS = 10_000;
const MAX_ENTRIES = 50;
let cache = null; // { at, value }

const envList = () =>
  String(process.env.ADMIN_IP_ALLOWLIST ?? '')
    .split(/[,\s]+/)
    .map((s) => s.trim())
    .filter(Boolean);

export const clearSecurityCache = () => {
  cache = null;
};

/** { ipAllowlist, requireTwoFactor, envAllowlist, updatedAt, updatedBy } */
export async function getSecuritySettings() {
  if (cache && Date.now() - cache.at < CACHE_MS) return cache.value;
  const { rows } = await query("SELECT value, updated_at, updated_by FROM app_settings WHERE key = 'admin_security'");
  const v = rows[0]?.value ?? {};
  const value = {
    ipAllowlist: Array.isArray(v.ipAllowlist) ? v.ipAllowlist.map(String) : [],
    requireTwoFactor: v.requireTwoFactor === true,
    envAllowlist: envList(),
    updatedAt: rows[0]?.updated_at?.toISOString() ?? null,
    updatedBy: rows[0]?.updated_by ?? '',
  };
  cache = { at: Date.now(), value };
  return value;
}

// ───────── Addresses ─────────

/** `::ffff:203.0.113.7` (IPv4 seen through an IPv6 socket) → `203.0.113.7`; strips a zone id and brackets. */
export function normalizeIp(ip) {
  let s = String(ip ?? '').trim().replace(/^\[|\]$/g, '').replace(/%.*$/, '');
  const mapped = s.match(/^::ffff:(\d+\.\d+\.\d+\.\d+)$/i);
  if (mapped) s = mapped[1];
  return s;
}

/** Validates one allowlist entry (`203.0.113.7`, `203.0.113.0/24`, `2001:db8::/32`) and returns it tidied, or throws 400. */
export function cleanEntry(raw) {
  const text = String(raw ?? '').trim();
  const [addrRaw, bitsRaw, extra] = text.split('/');
  const addr = normalizeIp(addrRaw);
  const family = net.isIP(addr);
  if (!family || extra !== undefined) throw badRequest(`“${text.slice(0, 60)}” is not an IP address or range (e.g. 203.0.113.7 or 203.0.113.0/24).`, 'invalid_field');
  if (bitsRaw === undefined) return addr;
  const max = family === 4 ? 32 : 128;
  const bits = Number(bitsRaw);
  if (!/^\d+$/.test(bitsRaw) || bits > max) throw badRequest(`“${text.slice(0, 60)}” has an invalid range size (0–${max}).`, 'invalid_field');
  return `${addr}/${bits}`;
}

function blockListOf(entries) {
  const list = new net.BlockList();
  for (const e of entries) {
    try {
      const [addr, bits] = e.split('/');
      const type = net.isIP(addr) === 6 ? 'ipv6' : 'ipv4';
      if (bits === undefined) list.addAddress(addr, type);
      else list.addSubnet(addr, Number(bits), type);
    } catch {
      // a bad entry (only possible from the environment) matches nothing
    }
  }
  return list;
}

/** True when [ip] matches one of [entries]. An empty list allows everyone. */
export function ipAllowed(ip, entries) {
  if (!entries.length) return true;
  const addr = normalizeIp(ip);
  const family = net.isIP(addr);
  if (!family) return false;
  return blockListOf(entries).check(addr, family === 6 ? 'ipv6' : 'ipv4');
}

/** Throws 403 `ip_not_allowed` when the caller's address is outside the allowlist. */
export async function assertIpAllowed(ip) {
  const s = await getSecuritySettings();
  const entries = [...s.envAllowlist, ...s.ipAllowlist];
  if (!ipAllowed(ip, entries)) {
    throw new HttpError(403, `The admin panel can't be used from this network (${normalizeIp(ip) || 'unknown address'}). Ask another admin to add it to the IP allowlist.`, 'ip_not_allowed');
  }
}

// ───────── Saving ─────────

/**
 * PUT /api/admin/security — { ipAllowlist?: string[], requireTwoFactor?: boolean }.
 * Refuses a list that would lock out the admin saving it, and requiring two-step sign-in before the saving admin has it.
 */
export async function saveSecuritySettings(ctx, admin, patch) {
  const current = await getSecuritySettings();
  const next = { ipAllowlist: current.ipAllowlist, requireTwoFactor: current.requireTwoFactor };
  const changed = [];

  if (patch.ipAllowlist !== undefined) {
    if (!Array.isArray(patch.ipAllowlist)) throw badRequest('The IP allowlist must be a list.', 'invalid_field');
    const cleaned = [...new Set(patch.ipAllowlist.filter((s) => String(s ?? '').trim()).map(cleanEntry))];
    if (cleaned.length > MAX_ENTRIES) throw badRequest(`At most ${MAX_ENTRIES} entries.`, 'invalid_field');
    const effective = [...current.envAllowlist, ...cleaned];
    if (!ipAllowed(ctx.ip, effective)) {
      throw new HttpError(409, `This list would lock you out: your address ${normalizeIp(ctx.ip)} is not on it. Add it first.`, 'would_lock_out');
    }
    if (cleaned.join() !== current.ipAllowlist.join()) changed.push('ipAllowlist');
    next.ipAllowlist = cleaned;
  }
  if (patch.requireTwoFactor !== undefined) {
    const on = patch.requireTwoFactor === true;
    if (on && !admin.twoFactor) {
      throw new HttpError(409, 'Turn on two-step sign-in for your own account first, so you are not locked out.', 'two_factor_needed');
    }
    if (on !== current.requireTwoFactor) changed.push('requireTwoFactor');
    next.requireTwoFactor = on;
  }

  if (changed.length) {
    await query(
      `INSERT INTO app_settings (key, value, updated_at, updated_by) VALUES ('admin_security', $1, now(), $2)
       ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now(), updated_by = EXCLUDED.updated_by`,
      [JSON.stringify(next), admin.email],
    );
    clearSecurityCache();
  }
  return { changed, settings: await getSecuritySettings() };
}
