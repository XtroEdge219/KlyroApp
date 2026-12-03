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

## Plans

The **Plans** page (`#/plans`) is the catalogue every other page reads from: names, prices, store product ids and the 13 limits
(AI quizzes, files, library size, perks). Open a plan (`#/plans/<id>`) for its members, revenue, change history and whether it can be bought in the app.

- **New plan / Edit** open a side sheet. A new plan starts from Free, Pro or Max so every limit has a sensible value. Prices are whole dollars,
  and a yearly price needs a yearly product id. Changing a product id is refused while people are billed on the old one.
- **Free trial** (the strip at the top) sets how many days new accounts get and which paid plan they get.
- **Built-in plans** (Free, Pro, Max) are named and ordered by the app, so their name and rank are locked and they can't be archived or deleted.
  Their limits, prices and product ids are editable, and **Reset to defaults** puts them back.
- **Archive** takes a custom plan off sale: nobody new can be given it, people already on it keep it. **Delete** only works for a plan with nobody on it
  (the menu says why when it is blocked).
- Limit changes take effect on the next request; price changes only affect new subscribers.
- **Custom plans can't be bought in the mobile app until an app update ships.** The app only lists the plans built into it. Admins can still give a custom plan
  from Subscriptions or a user's page, and the server enforces its limits.
- Plan pickers, filters and labels elsewhere in the panel (Users, Usage, Subscriptions, the plan dialog) are built from this catalogue, so a new plan appears there without any code change.
- Every change is written to the audit log (filter: **Plan catalogue**).
