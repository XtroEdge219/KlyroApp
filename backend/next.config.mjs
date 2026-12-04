// Security headers every response carries. The API only returns JSON/CSV/images and the admin panel
// is a static app with external scripts, so a strict policy (no inline scripts) fits everything.
// The home page previews the student web app in a frame, so that one origin may be framed.
const WEB_ORIGIN = (() => {
  try {
    return new URL(process.env.WEB_APP_URL || '').origin;
  } catch {
    return '';
  }
})();

const CSP = [
  "default-src 'self'",
  "base-uri 'self'",
  "font-src 'self' https: data:",
  "form-action 'self'",
  `frame-src 'self'${WEB_ORIGIN ? ` ${WEB_ORIGIN}` : ''}`,
  "frame-ancestors 'self'",
  "img-src 'self' data:",
  "object-src 'none'",
  "script-src 'self'",
  "script-src-attr 'none'",
  "style-src 'self' https: 'unsafe-inline'",
  ...(process.env.NODE_ENV === 'production' ? ['upgrade-insecure-requests'] : []),
].join('; ');

/** @type {import('next').NextConfig} */
const nextConfig = {
  poweredByHeader: false,
  reactStrictMode: true,
  // `/admin` and `/admin/` both serve the panel's single page (assets are referenced by absolute path).
  async rewrites() {
    return [{ source: '/admin', destination: '/admin/index.html' }];
  },
  async headers() {
    return [
      {
        source: '/:path*',
        headers: [
          { key: 'Content-Security-Policy', value: CSP },
          { key: 'X-Content-Type-Options', value: 'nosniff' },
          { key: 'Referrer-Policy', value: 'no-referrer' },
          { key: 'Strict-Transport-Security', value: 'max-age=15552000; includeSubDomains' },
          { key: 'X-Frame-Options', value: 'SAMEORIGIN' },
          { key: 'Cross-Origin-Opener-Policy', value: 'same-origin' },
          { key: 'X-DNS-Prefetch-Control', value: 'off' },
        ],
      },
      // The panel shows personal data: keep it out of shared caches and search engines.
      {
        source: '/admin/:path*',
        headers: [{ key: 'X-Robots-Tag', value: 'noindex, nofollow' }],
      },
    ];
  },
  // Apple's root certificates are read from disk at runtime (StoreKit / App Store notification verification).
  outputFileTracingIncludes: {
    '/api/**': ['./certs/apple/**/*'],
  },
  // The proxy (CORS) buffers request bodies; the AI scan route accepts up to 20 MB of images.
  experimental: {
    proxyClientMaxBodySize: '25mb',
  },
};

export default nextConfig;
