/** Short human label from a User-Agent string. */
export function describeDevice(ua = '') {
  if (!ua) return 'Unknown device';
  const os =
    /Android/i.test(ua) ? 'Android'
    : /iPhone|iPad|iOS/i.test(ua) ? 'iOS'
    : /Windows/i.test(ua) ? 'Windows'
    : /Mac OS|Macintosh/i.test(ua) ? 'macOS'
    : /Linux/i.test(ua) ? 'Linux'
    : '';
  const app =
    /Dart/i.test(ua) ? 'StudyBuddy app'
    : /Edg\//i.test(ua) ? 'Edge'
    : /Chrome/i.test(ua) ? 'Chrome'
    : /Firefox/i.test(ua) ? 'Firefox'
    : /Safari/i.test(ua) ? 'Safari'
    : 'Browser';
  return os ? `${app} on ${os}` : app;
}
