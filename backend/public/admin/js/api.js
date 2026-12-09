// Talks to /api/admin. The bearer token lives in sessionStorage: it dies with the tab,
// and the server also ends it on sign-out, password change or when the admin is disabled.
const KEY = 'sb_admin_token';

let token = null;
try {
  token = sessionStorage.getItem(KEY);
} catch {
  /* storage blocked: the session just won't survive a reload */
}

let onExpired = () => {};

export const hasToken = () => Boolean(token);
export const onSessionExpired = (fn) => {
  onExpired = fn;
};

export function setToken(value) {
  token = value;
  try {
    if (value) sessionStorage.setItem(KEY, value);
    else sessionStorage.removeItem(KEY);
  } catch {
    /* ignore */
  }
}

export class ApiError extends Error {
  constructor(status, message, code) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

async function request(method, path, { body, query } = {}) {
  const url = new URL(`/api/admin${path}`, location.origin);
  for (const [k, v] of Object.entries(query ?? {})) {
    if (v !== undefined && v !== null && v !== '') url.searchParams.set(k, v);
  }
  const headers = {};
  if (token) headers.Authorization = `Bearer ${token}`;
  if (body !== undefined) headers['Content-Type'] = 'application/json';

  let res;
  try {
    res = await fetch(url, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) });
  } catch {
    throw new ApiError(0, 'Can’t reach the server. Check your connection and try again.', 'network');
  }
  let data = null;
  try {
    data = await res.json();
  } catch {
    /* empty or non-JSON body */
  }
  if (!res.ok) {
    const e = data?.error;
    if (res.status === 401 && e?.code === 'admin_session_expired') {
      setToken(null);
      onExpired();
    }
    throw new ApiError(res.status, e?.message ?? 'Something went wrong. Try again.', e?.code);
  }
  return data;
}

export const get = (path, query) => request('GET', path, { query });
export const post = (path, body = {}) => request('POST', path, { body });
export const del = (path, body) => request('DELETE', path, { body });
export const put = (path, body = {}) => request('PUT', path, { body });
export const patch = (path, body = {}) => request('PATCH', path, { body });

/** GET that returns a file: resolves to { blob, name }. */
export async function download(path, query) {
  const url = new URL(`/api/admin${path}`, location.origin);
  for (const [k, v] of Object.entries(query ?? {})) {
    if (v !== undefined && v !== null && v !== '') url.searchParams.set(k, v);
  }
  let res;
  try {
    res = await fetch(url, { headers: token ? { Authorization: `Bearer ${token}` } : {} });
  } catch {
    throw new ApiError(0, 'Can’t reach the server. Check your connection and try again.', 'network');
  }
  if (!res.ok) {
    const e = (await res.json().catch(() => null))?.error;
    if (res.status === 401 && e?.code === 'admin_session_expired') {
      setToken(null);
      onExpired();
    }
    throw new ApiError(res.status, e?.message ?? 'Something went wrong. Try again.', e?.code);
  }
  const name = /filename="([^"]+)"/.exec(res.headers.get('Content-Disposition') ?? '')?.[1] ?? 'download.csv';
  return { blob: await res.blob(), name };
}

/** Hands a downloaded file to the browser's save flow. */
export function saveFile(blob, name) {
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = name;
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 2000);
}
