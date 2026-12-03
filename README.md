# StudyBuddy

| Folder | What | Run |
| --- | --- | --- |
| `frontend/` | Flutter app (iOS-style Cupertino UI, web build for dev) | `cd frontend && flutter run -d chrome` |
| `backend/` | Express 5 + Neon Postgres API (`http://localhost:4000`) | `cd backend && npm run migrate && npm run dev` |

The app talks to `http://localhost:4000` by default; override with
`--dart-define=API_BASE_URL=https://api.example.com`. Backend setup (database, SMTP, App Store) is in `backend/README.md`.
Project notes for contributors are in `XTROEDGE.md`.
