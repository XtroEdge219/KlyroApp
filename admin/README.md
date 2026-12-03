# StudyBuddy admin panel

Web panel for running the app: users, plans, usage, AI settings, announcements and the audit log.
Plain ES modules and CSS, **no build step**.

```
admin/
  index.html        shell + strict CSP
  styles.css        design tokens (light/dark) and components
  js/               app shell, router, API client, components, pages/
```

## How it connects

The backend serves this folder at `/admin` and the panel talks to the same origin at `/api/admin/*`
(own admin sign-in, JWT kept in `sessionStorage`). Nothing to configure for local work:

```bash
cd backend
npm run migrate
npm run admin:create -- --email you@example.com --name "Your Name"
npm run dev            # open http://localhost:4000/admin/
```

- The backend looks for `../admin` (next to `backend/`). If you deploy the folders apart, set `ADMIN_UI_DIR` in `backend/.env`
  to the absolute path of this folder. If it is missing the backend logs a warning and `/admin` is off (the API keeps running).
- `ADMIN_PANEL=false` in `backend/.env` removes both `/admin` and `/api/admin`.
- Because it is served from the API's own origin there is no CORS setup, and the CSP stays `'self'` only.

Setup, security model and endpoints: see `backend/README.md` ("Admin panel").
