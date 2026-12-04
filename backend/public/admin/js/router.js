// Hash routing: #/users/abc?status=suspended. List pages keep their filters in the query
// so refresh, back and shared links land on the same view.

export function parseHash() {
  const raw = location.hash.slice(1) || '/dashboard';
  const [path, qs = ''] = raw.split('?');
  return { path: path || '/dashboard', query: Object.fromEntries(new URLSearchParams(qs)) };
}

export function hashFor(path, query = {}) {
  const qs = new URLSearchParams();
  for (const [k, v] of Object.entries(query)) if (v !== undefined && v !== null && v !== '') qs.set(k, v);
  const s = qs.toString();
  return `#${path}${s ? `?${s}` : ''}`;
}

/** Updates the address bar without re-rendering the page (no hashchange fires). */
export function replaceQuery(path, query) {
  history.replaceState(null, '', hashFor(path, query));
}
