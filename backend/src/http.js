/** An error that is safe to show to the client. */
export class HttpError extends Error {
  constructor(status, message, code) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

export const badRequest = (msg, code) => new HttpError(400, msg, code ?? 'bad_request');
export const unauthorized = (msg = 'Please sign in again.', code = 'unauthorized') =>
  new HttpError(401, msg, code);
export const notFound = (msg = 'Not found.') => new HttpError(404, msg, 'not_found');
export const suspended = () =>
  new HttpError(403, 'This account has been suspended. Contact support if you think this is a mistake.', 'account_suspended');

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;

export function cleanEmail(value) {
  const email = typeof value === 'string' ? value.trim().toLowerCase() : '';
  if (!email || email.length > 254 || !EMAIL.test(email)) {
    throw badRequest('That email address doesn’t look right.', 'invalid_email');
  }
  return email;
}

export function cleanPassword(value, label = 'Password') {
  if (typeof value !== 'string' || value.length < 8) {
    throw badRequest(`${label} must be at least 8 characters.`, 'weak_password');
  }
  // bcrypt only uses the first 72 bytes.
  if (Buffer.byteLength(value) > 72) {
    throw badRequest(`${label} is too long (72 bytes max).`, 'weak_password');
  }
  return value;
}

export function cleanText(value, label, { max = 200, required = false } = {}) {
  const text = typeof value === 'string' ? value.trim() : '';
  if (required && !text) throw badRequest(`${label} is required.`, 'invalid_field');
  if (text.length > max) throw badRequest(`${label} is too long.`, 'invalid_field');
  return text;
}

export function cleanCode(value) {
  const code = typeof value === 'string' ? value.trim() : String(value ?? '');
  if (!/^\d{6}$/.test(code)) throw badRequest('Enter the 6-digit code.', 'invalid_code');
  return code;
}

export function errorHandler(err, req, res, _next) {
  if (err instanceof HttpError) {
    return res.status(err.status).json({ error: { message: err.message, code: err.code } });
  }
  if (err?.type === 'entity.parse.failed') {
    return res.status(400).json({ error: { message: 'Invalid JSON body.', code: 'bad_json' } });
  }
  if (err?.type === 'entity.too.large') {
    return res.status(413).json({ error: { message: 'Request is too large.', code: 'too_large' } });
  }
  // The user behind a still-valid access token was deleted.
  if (err?.code === '23503') {
    return res
      .status(401)
      .json({ error: { message: 'Your account no longer exists.', code: 'unauthorized' } });
  }
  console.error('[error]', req.method, req.originalUrl, err);
  res.status(500).json({ error: { message: 'Something went wrong on our side.', code: 'server_error' } });
}
