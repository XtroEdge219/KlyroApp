# StudyBuddy — project notes

## Repo layout
The Flutter app lives in `frontend/`, the API in `backend/`. Paths in these notes such as `lib/…`, `test/…` and `pubspec.yaml`
are relative to `frontend/`; run all `flutter`/`dart` commands from there (e.g. the snapshot command under Tooling).

## AI quiz (upload PDF/image → MCQs)
Entry: Practice tab → "Quiz from my files" (`lib/screens/student/ai_quiz/`).

Pipeline (`lib/core/services/quiz/`): validate file (extension + magic bytes + size) →
extract text (PDF text layer via Syncfusion; images via vision-model OCR) → generate MCQs
(OpenAI-compatible chat completions; offline cloze fallback for PDFs) → play → results → save/retake/regenerate.

- **Built-in AI is the default** for signed-in server accounts: `AiClient.builtIn(api)` posts to `/api/ai/chat` (server holds the key; set
  `AI_API_KEY` in `backend/.env`). `QuizServices.usesBuiltIn` / `aiReady` / `aiAvailable` decide; no popup or setup is shown.
- Provider (2026-12-08): XtroEdge AI (`AI_BASE_URL=https://api-code.xtroedge.com/api/v1`, `AI_MODEL=pro`, `xek_…` key). It is not
  chat-completions: `callProvider` (`backend/src/lib/aiProvider.js`) sends xtroedge.com hosts to `/messages` (`x-api-key`) and converts
  the reply back to a chat-completions body. Never send `temperature` there (400 "deprecated"). Text, JSON and vision verified live.
  Test: `backend/test/ai-provider.test.js` (no DB; `node --test test/ai-provider.test.js`).
- Token saving (2026-12-09): output is most of the bill (logged chats averaged ~760 output vs a few dozen input tokens). Every call passes
  `maxTokens` from `AiBudget` (`ai_client.dart`: hint 120, chat 900, voice 500, attachment 1600, scan 800, OCR page 2500, solve 1400,
  quiz `300 + 220·n`); the server sends `outputBudget(maxTokens, cfg.maxOutputTokens)` (`backend/src/lib/ai.js`), never above the admin cap.
  Study chat asks for <150 words, re-sends only 6 turns clipped to 800 chars; quiz material is `min(plan chars, TextBudget.forQuestions(n))`
  (8k + 1.6k per question). Usage logs count `cache_creation`/`cache_read` input too (`fromMessagesResponse`), so "Tokens used" is honest.
  Keep quiz budgets generous: cut-off JSON wastes the whole call plus a top-up call.
- **No custom AI in the app** (removed 2026-12-08, user's decision): no Settings › Advanced section, no "Custom AI model" row/sheet
  (`ai_settings_sheet.dart`, `CustomAiRow`, `showAiSettingsSheet`, `AppState.showCustomAi/canUseCustomAi` and their test are deleted), no
  "AI settings" / "Set up AI" buttons. `main.dart` passes `QuizServices(customAllowed: () => false)` and no longer calls `aiSettings.load()`, so
  old on-device keys are ignored. Without an account (offline demo) AI is simply off: copy says "Sign in to a StudyBuddy account…" and PDFs
  use the offline generator. `AiSettingsController`/`AiSettings` remain only as the service-level hook tests use to inject a fake AI.
  Server side is unchanged: `/api/me/custom-ai` is admin-only (`CUSTOM_AI_EMAILS` or an active `admins` row, `backend/src/lib/aiAccess.js`;
  `backend/test/custom-ai.test.js`) and `/api/ai/chat` uses an admin's stored model; `capabilities.customAi` is still sent but the app ignores it.
- Screen catalog: the Developer section is gone from the profiles and `lib/screens/catalog/screen_catalog_page.dart` is deleted.
- DI: `QuizServicesScope` (above `CupertinoApp`). Tests inject a fake picker and `pipelineOverride`.
- Saved quizzes: `AppState.savedQuizzes`, key `saved_quizzes_v1`.
- Limits: PDF 20 MB, image 10 MB, 5 files; pdf/png/jpg/jpeg/webp (HEIC rejected). 28k chars sent to the model.
- Scanned PDFs have no text layer: upload them as images instead.
- Upload speed (2026-12-09): `AiVisionOcrEngine.recognize` first runs `shrinkForAi` (`lib/core/services/quiz/image_shrink.dart`; pictures
  over 512 KB → JPEG ≤1800 px, q82, in an isolate), so library files, quiz files and scans never send full-size photos/PNG screenshots
  (the upload was most of the wait on mobile data). `photo_capture.dart` re-exports it. Library "Files" reads all picked files at once on
  plans with `priorityAi` (same perk as the quiz's `parallelExtraction`), one by one otherwise. Tests: `shrinkForAi` group in `test/scan_services_test.dart`.

## Tooling (Windows)
`flutter.bat` can hang on its lock file; run the snapshot directly:
`dart.exe --packages=<sdk>/packages/flutter_tools/.dart_tool/package_config.json <sdk>/bin/cache/flutter_tools.snapshot --no-version-check <args>`
with `FLUTTER_ROOT` set. C: is nearly full on this machine: also set `TMP`/`TEMP` to a folder on H: (e.g. `H:/tmp_flutter`), else
`flutter test` fails with "not enough space" (errno 112) while copying `.dill` files.

Tests: `test/quiz_services_test.dart` (services), `test/ai_quiz_flow_test.dart` (UI flow).

## Design system (Liquid Glass + dark mode)
- `lib/core/widgets/glass.dart`: `AppBackdrop`, `GlassSurface` (blur + saturation lift, specular rim, layered shadow;
  `borderRadius` for uneven corners), `GlassTabBar`, `GlassScaffold`, `GlassSwitch`, `GlassBackButton`.
- Colours: `AppColors` neutrals/glass/semantic backgrounds are getters resolved against `AppColors.dark`; brand colours
  are `const`. Never hard-code light-only colours — use `AppColors.ink*`, `errorText`, `sheetFill`, `glass*` tokens.
- Appearance: `AppSettings.appearance` (system/light/dark) is set via `AppearanceRow` (student + teacher settings) and
  persisted under `appearance_v1`. `main.dart` flips `AppColors.dark` and calls `reassembleApplication()` so const
  subtrees rebuild. Dev deep link: `/?step=main&role=student&appearance=dark`.
- Because colour getters are not const, don't put `AppColors.<neutral>` inside `const` widgets.
- `GlassTabBar` (2026-12-09): only the selected tab shows its name, as an emerald capsule (icon + label) that widens while the others
  shrink to icons (300 ms, instant with reduced motion). Every tab keeps its label for VoiceOver and has the key `ValueKey('tab:<label>')`;
  tests must tap tabs by that key (unselected labels are not rendered) and pump one extra frame before checking the animated label.
  The open capsule is as wide as its label (TextPainter: icon + gap + label + 14 pt padding + 1 pt rim per side; closed tabs share the rest,
  min 40 pt) and is re-measured on `PaintingBinding.systemFonts`, because Inter (google_fonts) loads after the first frame. A bordered
  `Container` pads its child by the border width too; leaving that out faded "Home" to "Hom". Test: `test/glass_tab_bar_test.dart`.

## Backend + sync (`backend/`)
Next.js 16 (App Router route handlers, plain JavaScript) + Neon Postgres API, migrated from Express; see `backend/README.md`. Routes live in `src/app/**/route.js` (thin: each wraps its handler in `route()` from `src/lib/route.js`), logic in `src/lib/**`, schema in `db/schema.sql`, CORS in `src/proxy.js` (must sit inside `src/`, else Next ignores it). Rate limits are rows in Postgres (`rate_limits`), not in memory, so they hold on serverless. Deploys to Vercel (root dir `backend`). Run: `cd backend && npm run migrate && npm run dev`; tests: `npm test`
(hits the DB in `backend/.env`, gitignored).

- Flutter side: `lib/core/services/api/` — `ApiClient` (bearer + single-flight refresh), `codec.dart` (model↔JSON),
  `AuthBackend` (`RemoteAuthBackend` in the real app; `DemoAuthBackend` default in tests/catalog so no network is touched).
- `StudyBuddyApp(api: ApiClient())` = server mode; `StudyBuddyApp()` = offline demo (used by tests). `--dart-define=API_BASE_URL=...`.
- `AppState` mutations mirror to the server through an ordered fire-and-forget queue (`_sync`, retries, `syncError` → red banner).
  Client generates ids (`newId`); server upserts with `PUT /api/<resource>/:id`. Sign-in loads `/api/bootstrap`.
- Dev mode (no SMTP): register/forgot responses carry `devCode`; the verify screen shows it.
- 2026-12-08 "Please wait 9s before requesting another code" on sign-up: the live Vercel backend has **no SMTP_*** set, so every
  register made a code, then 503'd on sending; the retry hit the 30 s cooldown. Fixed in code (`assertMailAvailable` before saving,
  failed sends `discardOtp`, register/forgot `reuseRecent` → `alreadySent`; test `backend/test/otp-delivery.test.js`, no DB).
  SMTP is now Gmail (App Password "StudyBuddy" on the account's Gmail, `smtp.gmail.com:587`), set in `backend/.env` and on Vercel `klyro-app`
  Production (sensitive vars); redeployed and verified live (register → 201 + email, repeat → `alreadySent`). Gmail limit ≈ 500 mails/day;
  `MAIL_FROM` must be that same Gmail. Env var changes on Vercel only apply after a redeploy (`vercel redeploy <prod url> --target production`).
- A `Stack` in `main.dart` builder must be `StackFit.expand` (all-positioned stacks collapse to 0 height).

## Authorization (server accounts)
Details in `backend/README.md`. Role is fixed at sign-up (`switchRole` is a no-op when `isRemote`; the Switch rows are hidden).
Teacher classes get a server-issued join code (`ClassRoom.joinCode`, adopted from the PUT response); students join with it.
`lib/screens/shared/account_access_screens.dart`: `MyClassesScreen` (student), `ClassAccessScreen` (teacher, from the class ⋯ menu),
`SecurityScreen` (devices, password, delete account). These rows only show when `state.isRemote`. Tests: `test/account_access_test.dart`
(fake server via `MockClient`) and `backend/test/authz.test.js`.

## Profile picture
Tap the avatar (`ProfileAvatar` in `lib/screens/shared/profile_photo.dart`) → viewer sheet with upload-from-device / remove.
`lib/core/services/avatar_service.dart`: `AvatarPicker.instance` (swappable; tests use a fake), `prepareAvatar` centre-crops to a
square PNG ≤512 px and under the server's 1 MB cap. `AppState.setAvatar` uploads first, so a failed upload keeps the old photo;
offline demo mode keeps it in memory only; `signOut` clears it. Other people's pictures: `MemberAvatar` / `AppState.userAvatar`
(cached per `userId@version`). Endpoints in `backend/README.md`. Tests: `test/profile_photo_test.dart`, `backend/test/avatar.test.js`.
- Storage is Postgres (`user_avatars` bytea, one row per user), never a device path. On sign-in/launch `_bootstrap` starts `_loadOwnAvatar`
  (`GET /api/me/avatar`) in the background: `avatarLoading` shows a spinner in `AppAvatar(loading:)`, network errors retry 3×, and a generation
  counter stops a slow download from overwriting a newer upload. `AppAvatar` falls back to initials on undecodable bytes.
- 2026-12-07 fix: `GET /api/me/avatar` had been dropped in the Next.js migration (only PUT/DELETE existed), so the photo 404'd on every
  launch and looked lost. When moving routes, check that every client path still has a handler.

## Subscriptions (Free / Starter / Pro by default, server-driven)
Display names were renamed (2026-12-07): id `pro` is shown as **Starter**, id `max` as **Pro**. Ids, product ids and prices are unchanged; only `name` (plans.json, plan_catalog.dart, the `app_settings` override via `db/schema.sql`, admin labels) and copy changed. Older notes below that say Pro/Max mean ids `pro`/`max`.
Server is authoritative; backend details and App Store Connect setup are in `backend/README.md`. Plan limits: `backend/src/lib/plans.json`
mirrored by `lib/core/services/subscription/plan_catalog.dart` (`test/subscription_controller_test.dart` fails if they drift).
- Plans are server-driven: `PlanId` is a value class (not an enum; `PlanId.free/pro/max`, `PlanId.parse(anyString)`, `.label/.rank/.isPaid`,
  `PlanId.values` = active plans by rank). The `catalog` in every `/api/subscription` response REPLACES `kPlans`, `kTrialDays` and `kTrialPlan`
  (only when it has a usable `free` entry); the built-in defaults are just the offline fallback. Never write `== PlanId.max` or a plan `switch`;
  use `isTopPlan` / `nextPlanAbove` / `activePaidPlans`. Never hard-code a plan name in UI text ("Starter", "Pro"): use `plan.label`,
  `planNames(paidPlansWhere((l) => l.hardDifficulty))` ("Starter and Pro") or `hardLockedLabel()`, so admin renames show up in the app. Unknown ids resolve to a Title-cased label with Free limits. `active:false` plans are
  not sold or listed but still resolve for holders. The paywall draws one card per active plan, shows Monthly/Yearly only when some plan has a
  yearly price, and lists `features` (or `planBullets(plan)` generated from the limits when empty). It refreshes on open and on app resume
  (`refreshIfStale`). Tests: `test/dynamic_plans_test.dart`.
- `lib/core/services/subscription/`: `subscription_models.dart` (`SubscriptionInfo.resolve(now)` expires access locally at the
  boundary), `subscription_backend.dart` (`RemoteSubscriptionBackend`; `LocalSubscriptionBackend` for demo/tests, `preview:` fakes a
  plan), `store_gateway.dart` (`AppleStoreGateway` = StoreKit 2 via `in_app_purchase`; `UnavailableStoreGateway` off iOS),
  `subscription_controller.dart` (trial, purchase → server verify → `finish`, restore, quota reserve/release, boundary timer).
  `AppState.subscription` owns one; `SubscriptionController.preview(PlanId.x)` in tests.
- A purchase is only finished with Apple after the server verified it; failures leave it queued for redelivery.
- Billing periods: by default Pro/Max each have a monthly and a yearly product ($3/$30, $5/$50; yearly saves 17%). `BillingPeriod` in `plan_catalog.dart`;
  `purchase(plan, period:)`, `priceFor(plan, period)`, `SubscriptionInfo.billing`. The paywall's Monthly/Yearly toggle defaults to how the user
  pays now; holding the same plan on the other period shows "Switch to yearly billing". Both products must exist in App Store Connect (see README).
- UI: `lib/screens/shared/subscription_screens.dart` — `showPaywall`, `showUpgradePrompt`, `PaywallScreen`, `UsageMeter`,
  `SubscriptionSettingsRow` (Profile/Settings), `TrialEndedPromptHost` (wraps the signed-in shell, prompts once per trial end).
- Gating: quiz setup (question cap, Hard, upload limits via `UploadLimits.fromPlanLimits`), generating screen (reserve ticket, released on
  failure), results (save cap, regenerate). Client checks are UX only; the server re-checks on reserve and on saving quizzes.
- Card payments (Stripe Checkout) for web/non-iOS; iOS stays App Store only. Server: `backend/src/stripeBilling.js` (see `backend/README.md`,
  "Card payments"); needs `STRIPE_SECRET_KEY` + `STRIPE_WEBHOOK_SECRET`. Client: `SubscriptionController.canPayByCard` (server reports
  `payments.stripe`), `_purchaseByCard` saves the checkout session id (`card_checkout_pending_v1`) then opens Stripe (same tab on web);
  `confirmCheckout()` runs on `attach()` and app resume (`TrialEndedPromptHost`) and emits `checkoutResults`. Card subscribers cancel/resume
  in-app (`setCardRenewal`) and `manage()` opens the Stripe portal. Fakes for tests: `test/fake_card_payments.dart` (mixin),
  `test/subscription_card_test.dart`. Real Stripe is untested without keys.
- Cancel/Manage (Apple subscribers) open Apple's subscriptions page (Apple does not allow in-app cancellation). Off iOS the paywall is read-only
  ("Subscribe on iPhone").
- Tests: `test/subscription_controller_test.dart`, `test/subscription_ui_test.dart`, gating in `test/ai_quiz_flow_test.dart`,
  `backend/test/subscription.test.js`. Real StoreKit/sandbox purchases need a device or simulator with a sandbox Apple ID.
- Open items before release: real Terms/Privacy URLs (currently in-app summaries), no ad system exists (`adFree` is a flag only).

## Add material (library upload)
`lib/screens/student/student_library_and_upload.dart` (`UploadMaterialScreen`, `ProcessingStatesScreen`). Three sources: files
(PDF/photo, several at once), pasted text, web link. Ingestion is `lib/core/services/library/material_ingest.dart`
(`MaterialIngestor`: files reuse the quiz extractor via `QuizServices`; `fromUrl` fetches + `HtmlText.parse`; `MaterialException` messages are
user-safe). Title/subject autofill until the user edits them (`StudyAi.guessSubjectScored` needs a clear winner, else asks).
- Text is stored on `LibraryDoc.content` (first 12,000 chars; server column `library_docs.content`, API cap 12,000) and chat/flashcards
  answer from it (`StudyAi.bestPassages`, page citations). Older docs without content fall back to the topic-based answers.
- Limits: `maxLibraryDocs` 10/100/300 (plans.json ↔ plan_catalog.dart; server `assertCanAddDoc` returns 402 `plan_limit`); files per add
  = plan `maxFiles` capped by `AppState.libraryRoom`. Duplicate check: `AppState.findDuplicateDoc` (title or identical text) → "Add anyway".
- Link fetch fails on Flutter web (CORS) — shows an honest message; works on mobile. Image OCR needs the built-in AI (a signed-in account).
- 4th source **Scan**: `ScanCamera` (`core/services/library/scan_camera.dart`, `image_picker`; `QuizServices.camera`, swappable in tests)
  takes up to 10 pages, each read by vision OCR (uses the built-in AI; shows "AI scan is ready", never opens a setup popup — when no AI is available it toasts "Sign in to your account and try again"), merged into ONE item by `MaterialIngestor.fromScans`.
  iOS needs `NSCameraUsageDescription` / `NSPhotoLibraryUsageDescription` (set in `ios/Runner/Info.plist`). Web falls back to a photo chooser.
  - "Back to Home after taking a photo" bug = Android killing the app while the camera is in front (process death), so it restarted at Home. Fix:
    `ScanSessionStore` (`scan_session.dart`) writes a capture marker before the camera opens and a draft of confirmed pages; `ScanCamera.recoverLost`
    (`retrieveLostData`) brings the photo back; `ScanRecoveryHost` (`screens/student/scan_recovery_host.dart`, wraps the student shell in `main.dart`)
    reopens `UploadMaterialScreen(resumeScan: true)`. Android `<queries>` declares `IMAGE_CAPTURE`. Real-device process death is not verified yet.
  - Flow: "Scan a page" / "Choose from photos" → camera permission asked first (`askForPermission`) → `ScanReviewScreen` (Retake / "Use this page",
    rotate, crop, brightness/contrast/document; dark/empty warnings) → `ScanImageOps` (`scan_image_ops.dart`, `image` package in an isolate, ≤1800 px JPEG)
    → per-page OCR with spinner, Retry and remove → "Add to library". Cancel/errors only leave a note; `PopScope` asks before discarding pages.
  - Editor tools (2026-12-08): Rotate (crop turns with it, `ScanRect.turned`) · Crop (corners + edges, "Auto-detect page" from `ScanQuality.page`,
    Otsu + longest light rows/cols; "Full photo") · Filters (`ScanFilter` original/grayscale/document/B&W; B&W = Bradley adaptive threshold, the
    preview swaps in the real result after 200 ms) · Adjust · Undo (≤30 steps). Retake/confirm buttons measure their labels and stack when they
    don't fit (large system text). Test: `test/scan_review_test.dart`.
  - After adding one scan, `ProcessingStatesScreen(scanBytes:)` shows "Make a quiz from this scan" → `AiQuizFromMaterialScreen` → `QuizJob.fromText`
    (counts as a new quiz, not a paid regenerate) → the normal generating / play / results / save screens.
  - Page images are stored per account: `AppState.saveScanPages` → `PUT /api/docs/:id/scans/:page` (table `doc_scans`, `src/lib/docScans.js`, 2 MB, 20 pages).
  - Image previews (2026-12-09): photos/screenshots added from Files are stored the same way as page 1 (`AppState.saveDocPicture`, re-encoded
    above 512 KB). `DocThumb` (`student_home_and_chat.dart`; library rows, Home recents, processing header) shows `AppState.docPreview(doc)`, a
    ≤240 px JPEG made on add or downloaded once from `GET /api/docs/:id/scans/1`. It is kept in memory only, and items without a stored picture
    (added before this change, or in offline demo after a restart) keep the icon. Test: "a picture added from files shows its preview" in `library_upload_test.dart`.
    2026-12-11: a network error while downloading the preview is retried (2/4/8 s, `AppState.previewRetryDelay`) and then again on the next
    visit; only a 404 is final. Home's "Continue studying" thumb is 56 pt. The user's two "Screenshot 20261117…" items (added 2026-12-09
    morning) have no stored picture on the server, so they can only show the icon; re-adding the picture fixes it. Test: `test/doc_preview_test.dart`.
  - `AppRow` titles stop at 2 lines with an ellipsis (`titleLines`, default 2; null = whole title), e.g. long file names in Recent activity.
  - Test hooks: `ScanImageOps.useIsolates = false`, `ScanSessionStore.memory = {}` (set in `test/flutter_test_config.dart`). Tests: scan group in
    `test/library_upload_test.dart`, `test/scan_services_test.dart`, "quiz from scanned text" in `test/ai_quiz_flow_test.dart`, `backend/test/doc-scans.test.js`.
- **Auto generate** switches (Summary on, Flashcards on, Practice Quiz off by default): flashcards go straight to the deck.
  - Practice Quiz is a saved preference, not screen state: `AppSettings.autoPracticeQuiz` → `PATCH /api/me` settings (`BOOL_SETTINGS` in
    `backend/src/lib/users.js`, so it follows the account across devices and sign-outs) plus a device copy `auto_practice_quiz_v1` (SharedPreferences,
    `main.dart`). At launch the device copy applies via `AppState.restoreDeviceSettings`, which is skipped once `/api/bootstrap` has loaded the account
    (server wins); accounts that never saved it keep the device value.
  - When on (one item at a time, any subject) `ProcessingStatesScreen(practiceQuiz:)` adds a "Generating practice quiz" step and runs
    `AutoPracticeQuiz.build` (`core/services/library/auto_practice_quiz.dart`): AI from `doc.content` (reserves a generation ticket, released on
    failure) → offline cloze generator → the subject's question bank → `AutoPracticeQuizException` ("Practice quiz not ready" card; "Try again" only
    when retrying can help). Success makes "Start practice quiz" the main CTA (`AiQuizPlayScreen(session:)`, or `McqPracticeScreen` for bank questions).
- "Add to library" is never a dead button (2026-12-09, bug: a scanned page with no guessable subject left it greyed out and the
  subject chips were below the fold, so "nothing happened"). It is enabled once something is ready (`_canTryAdd`; full library and loading
  still disable it); a tap with a missing title/subject scrolls to that field (`_titleKey`/`_subjectKey`), shows a red error under the
  chips and a toast. Test: "with no subject guessed, Add shows where to pick one" (scan group).
- Library meter shows an **Upgrade** pill on Free (always) and "See plans" on paid plans when nearly full.
- Not built: automatic edge detection / perspective fix for scans (crop is manual), folders/tags. Tests: `test/library_upload_test.dart`, `backend/test/subscription.test.js`.

## Solver tab
`lib/screens/student/student_solver_and_mcqs.dart` (`SolveProblemInputScreen`, `ProblemSolutionScreen`), engine `lib/core/services/math_solver.dart`
(offline, deterministic), AI helper `lib/core/services/solver/ai_solver.dart`.
- Input (2026-12-09): full scientific-calculator keypad `ScientificKeypad` (`lib/screens/student/solver_keypad.dart`). It starts **closed**
  (user's request): the glass "Calculator" `_ToolPill` (next to "Scan photo", semantics 'Open calculator') opens it as a bottom sheet exactly like
  the Profile photo sheet (`showAppSheet`, title 'Calculator', green Done; `_openCalculator`). The field is dimmed behind the sheet, so the sheet
  shows `_CalcDisplay` (live problem text with a green caret, live region 'Problem: …' / 'Problem is empty'). The field unfocuses before the sheet
  opens, so no phone keyboard appears; Done / swipe down closes it and the text stays. `ScientificKeypad.onClose` is optional (no ⌄ key inside the
  sheet). Keys are glass (rim gradient, shadow that settles and 0.94 scale on press). Tests call `_openPad(tester)` first and close with 'Done'. Four sets in `AppSegmented` tabs, 6 × 4 keys each: **123** (digits, ÷ × − +, ( ), x², xⁿ, √, π, =, x, %), **f(x)** (sin cos tan
  + inverses, ln, log, eˣ, 10ˣ, ∛, ⁿ√ `root(n, x)`, x³, x⁻¹, n!, |x| `abs()`, nCr/nPr, a/b, °, rad), **Calc** (d/dx, ∫, ∫ₐᵇ, lim, Σ, ∞, Solve/Factor/
  Expand/Simplify, < > ≤ ≥ ≠ ±), **abc** (letters + Greek). Pinned row: ← → (hold to repeat), space, AC, ⌫ (hold to repeat). A key's `insert` uses
  `|` for where the cursor lands (`sin(|)`). The field itself is a normal multiline field (phone keyboard for word problems). Semantics labels are spoken
  names ('sine', 'squared', 'Delete', 'Move cursor left'); tests find keys by them.
  `Semantics(excludeSemantics: true)` drops the child GestureDetector's tap action, so such wrappers must also pass `onTap:` (fixed in `_PadKey`,
  `_GlassTab`, `GlassBackButton`; before that, screen readers and the browser tool could not press keys or switch tabs). `AppTap` is fine. A Paste button sits inside the field (becomes Clear once there is text),
  a labelled "Scan photo" pill, history (empty state card "No solved problems yet" with the `HistoryArt` notebook illustration, `lib/core/widgets/history_art.dart`;
  `AppEmptyState` takes `art:` instead of `icon:`). A white ← Back (`GlassBackButton(icon:, color:)`) returns to Home via `TabNav` and only shows inside the tab shell.
  Scan action sheet: "Take photo", "Choose from photos", "Choose file" via `captureEditedPhoto` (`lib/screens/shared/photo_capture.dart`) → straightens and crops in `ScanReviewScreen` → downscaled with `shrinkForAi` (keeps JPEGs under the 4.5 MB Vercel limit) → `AiSolver.transcribe`
  (vision model via `QuizServices.buildAiClient()`; null when there is no AI, i.e. no account → "AI isn’t available" alert; "Solve with AI" is then hidden). PDFs are refused.
  - 2026-12-08 fix ("No problem could be read from that photo"): the scan prompt said "maths or science problem", so the model answered `NO_TEXT`
    for theory questions, notes and photos of screens (confirmed in `ai_usage_events`: 9-token replies). The prompt is now any subject/language and
    falls back to the main readable text; `NO_TEXT` only when nothing is readable. `transcribe` also strips code fences and accepts a wrapped
    `NO_TEXT.`. Probe the live model without the app: `node --env-file=.env` a script that calls `getAiConfig()` + `callProvider()` (never print the key).
- History: `MathSolver.recentProblems`, persisted under `solver_history_v1` (max 20, `loadHistory/forget/clearHistory`).
- Scientific calculations are solved offline by `ScientificCalc` (`lib/core/services/solver/scientific_calc.dart`, recursive-descent parser;
  degrees by default, radians with "rad" or π inside the argument; inverse trig answers in degrees; `log(x, b)`; domain errors → `CalcMathError`
  with a friendly message) through the `_scientific` handler in `MathSolver` (only for input without `=` that `looksScientific`). Steps list each
  function value, then the arithmetic. Test: `test/scientific_calc_test.dart`.
- AI solves the rest **automatically**: when `SolveResult.notRecognised` (default "I can't solve that yet." message) and `aiReady`, the solution
  page starts `AiSolver.solve` itself (`didChangeDependencies`, once) and shows a "Solving with AI…" card. Results the solver understood but found
  undefined (tan 90°, ÷ 0) are explained without AI and only keep a manual "Solve with AI" button. A failure shows the reason + "Try again with AI".
  `_solvePrompt` explains the keypad notation (sin⁻¹, log base 10, root(n, x), nCr, degrees). AI results are labelled, cannot be
  auto-checked (no "Check my answer", no "Practice similar") and are not added to history.
- Solution page: "One at a time" mode reveals steps and the answer on demand.
- Tests: `test/solver_features_test.dart` (keypad, auto AI), `test/student_solver_mcq_test.dart`, `test/scientific_calc_test.dart`.

## Topic icons
`lib/core/widgets/topic_icon.dart`: `TopicIcon(topic)` = tinted tile with a vector line icon (CustomPainter on a 24-unit grid, Lucide-style; no SVG package,
no emoji). `TopicGlyph.of(name)` matches keywords in order (specific first: "Thermodynamics" → heat, not gear); unknown → book. Used by the teacher
Reports "Topic mastery" cards (`_TopicCard` in `teacher_analytics.dart`). `test/topic_icon_test.dart` fails if a question-bank topic falls back to the book.

## Loaders
`lib/core/widgets/app_loader.dart`: `AppSpinner` (brand-green arc, `size`/`color`; pulses instead of rotating with reduced motion),
`AppLoader` (centred spinner + optional caption, for lists/cards), `AppLoadingScreen` (full screen, used by `_RootGate` while a session
restores; matches the HTML boot screen in `web/index.html`, which has its own CSS spinner). Never use `CupertinoActivityIndicator` directly.
Test: `test/app_loader_test.dart`.

## Greetings (good morning / good evening)
`lib/core/services/greeting.dart`: `greetingFor(t)` (05–12 morning, 12–17 afternoon, 17–05 evening), `greetingWithName`, `nextGreetingChange`.
`GreetingBuilder` (`lib/core/widgets/greeting_builder.dart`, `clock` swappable) rebuilds at those boundaries/midnight and on app resume; used by the
student Home header (eyebrow + date) and the teacher Home title. Notifications: `planReminders(greetings: true, name:)` adds "Good morning, <name>"
at 8 AM and "Good evening, <name>" at 6 PM for 3 days (ids 4000+), skipped when that day's study nudge is within 2 h; tied to the Study reminders
switch (students only, like all local reminders). Test: `test/greeting_test.dart`.

## Onboarding → account → free-trial flow
Welcome → Role → Personalization (studies) → Permissions → `SignUpScreen` / `VerifyCodeScreen` (or Google) → `TrialOfferScreen` → Home.
Questions come first and nothing is created until sign-up; the trial is tied to the account, so reinstalls/new phones never re-offer it.
- Launch splash: `_RootGate` (`main.dart`, stateful) shows `SplashScreen` (logo + name only, `SplashScreen.duration` = 5 s from its first frame) on every
  cold start, signed in or not, while a saved session restores behind it; then fades (350 ms) to Welcome / Home (`AppLoadingScreen` only if restoring
  takes longer). Sign-out goes straight to Welcome (no second splash). `?step=…` dev deep links skip it. On web the HTML boot screen in `index.html`
  stays until Flutter's first frame, then the 5 s splash runs. Tests: `test/widget_test.dart`, splash tests in `test/auth_screens_test.dart`.
- `completeSignUp(context, OnboardingData, {account})` (`onboarding_screens.dart`) is the single exit from sign-up: it applies the answers
  (`OnboardingData.applyTo(profile)` for server accounts, pushed with `pushProfile: true`) and calls `signIn(..., newAccount: true)`.
- `AppState.trialOfferPending` (set by `signIn(newAccount: true)`, cleared by `dismissTrialOffer`, sign-out, session expiry, bootstrap failure).
  `_RootGate` shows `AppLoadingScreen` until the subscription loads, then `TrialOfferScreen` only if `subscription.canStartTrial`; otherwise it dismisses.
- `TrialOfferScreen` (`subscription_screens.dart`): "Start my N-day free trial" (`startTrial`), "Continue with the Free plan", Already purchased? (restore),
  Terms/Privacy. No yearly plan: only monthly Pro/Max products exist. Existing-account sign-in never shows it.
- Tests: `test/trial_offer_flow_test.dart`, `test/auth_screens_test.dart`.

## Google sign-in
Server-verified ID token flow; details + Cloud Console setup in `backend/README.md` ("Sign in with Google").
- Build config: `--dart-define=GOOGLE_CLIENT_ID=<web client id>` (+ `GOOGLE_IOS_CLIENT_ID` on iOS); backend env `GOOGLE_CLIENT_IDS`. Without them
  the button shows "isn't available yet" in server mode. In offline demo mode (`!auth.isRemote`) both social buttons stay simulated.
- `lib/core/services/auth/google_auth.dart`: `GoogleAuth.instance` (swappable, tests set a fake) wraps `google_sign_in` v7. Web can't call `authenticate()`:
  it must show Google's rendered button (`google_web_button*.dart`, conditional import) and tokens arrive on `GoogleAuth.idTokens`.
- UI: `_SocialButtons` in `auth_screens.dart` → `AuthBackend.signInWithGoogle(idToken, {role})`; 409 `role_required` opens a student/teacher sheet and retries
  (shared `_finishSocial(provider, signIn)` also serves Apple).
- Google-only accounts: `UserProfile.hasPassword == false` → Security page hides "Change password" (they add one via Forgot password) and
  account deletion asks for the account email (`confirmEmail`) instead of a password.
- Tests: `test/google_signin_test.dart`, passwordless case in `test/account_access_test.dart`, `backend/test/google.test.js`. Real Google login needs real client ids (not testable offline).
- 2026-12-07 finding: the live backend answers `503 google_not_configured` and the shipped web/APK builds have no `GOOGLE_CLIENT_ID`; `backend/.env` has
  `GOOGLE_CLIENT_IDS` empty. That (not code) is why the button says "isn't available yet". Setup table for all three places + Android SHA-1 + iOS
  `Google.xcconfig` (URL scheme in `Info.plist`) is in `backend/README.md`. Mobile builds read ids from `--dart-define-from-file=env/prod.json` (`env/example.json`).
  Android release uses `android/key.properties` when present, else the debug key (debug SHA-1 listed in the README).
- Tooling: `C:\flutter\bin\cache\lockfile` may be unwritable here; `H:\flutter_sdk` works with the same snapshot command (`FLUTTER_ROOT=H:/flutter_sdk`).
- Dev setup done (2026-12-02): Cloud project "My First Project", Web client "StudyBuddy Web" (origins `http://localhost:8099` + `http://localhost`); its id is in
  `backend/.env` `GOOGLE_CLIENT_IDS` and passed as `--dart-define=GOOGLE_CLIENT_ID` when building `frontend/build/web` (served on :8099). Consent screen is in
  Testing mode, so only listed test users can sign in.
- Setup status (2026-12-07): Android client (package + debug SHA-1) and iOS client now exist in the same Cloud project (number 585891037947).
  `GOOGLE_CLIENT_IDS` (Web client id) is set on the Vercel `klyro-app` project (Production) and in `backend/.env`; live `/api/auth/google` no longer
  returns `google_not_configured`. `klyro-web` was rebuilt with `GOOGLE_CLIENT_ID` and deployed from `frontend/site/` (gitignored staging dir; `vercel link --project klyro-web`,
  `vercel deploy --prod`, root `vercel.json` without the build/output fields). Ids for mobile builds are in the gitignored `frontend/env/prod.json` and `ios/Flutter/Google.xcconfig`.
  Still to do: add the production web origin `https://klyro-web-livid.vercel.app` to the Web client (unverified), a **release** SHA-1 once a keystore exists, and
  publish the consent screen (or add test users). Not yet tested on a real phone sign-in end to end.

## Student subjects (select / add / rename / remove)
A subject is just a name stored on `UserProfile.subjects` (synced via `PATCH /api/me`; backend `cleanSubjects` trims, collapses spaces, drops
case-insensitive duplicates, max 30 × 80 chars; no migration). Rules + 18 suggestions: `lib/core/data/subject_catalog.dart` (`SubjectCatalog`: max 30,
40 chars client-side, `mixed/all/other` reserved, `hasBank`).
- `AppState` ("Student: subjects"): `mySubjects`, `studySubjects` (own list, else the 4 bank subjects so new accounts/tests still work), `addSubject`,
  `renameSubject` (also re-files `LibraryDoc`s via `setDocSubject` and saved-quiz questions), `removeSubject` (library items keep their label),
  `ensureSubject` (student only; adds a subject typed during upload), `practicePoolFor` = offline bank + questions from saved quizzes of that subject.
- UI: `lib/screens/student/subjects_screen.dart` — `SubjectsScreen` (Profile › Study › My subjects; tap a row → Practice / Rename / Remove),
  `promptAddSubject`, `pickSubject`, `showSubjectNameSheet` (used by onboarding too), `startSubjectPractice` (honest alert when a custom subject has no
  questions; caps the count at the pool size when there is no bank).
- Wired into: Practice tab chips (+ "Manage", "Add"), Mock test chips ("Add"), library upload chips (typed "Other" subjects join the list), library row menu
  ("Change subject"), onboarding "Add" chip. The "Add" chips use `plus_circle` on purpose — stepper tests find `CupertinoIcons.plus`.
- Subjects outside the bank (`SubjectCatalog.hasBank` false) are studied from the student's own material (library docs, "Quiz from my files").
- Tests: `test/subjects_test.dart`, `backend/test/api.test.js` ("subjects: custom names…"). Flaky in the full run but green alone: `subscription_card_test.dart`
  ("Pro and Max can be bought…" once hung 10 min) and `subscription_controller_test.dart` ("a wrong device clock…", clock-dependent).

## Mock test
`lib/screens/student/student_tests_and_profile.dart` (`CreateTestScreen`, `TestConfig`, `TestInstructionsScreen`, `TestTakingScreen`).
- Subject chips include **Mixed** (all subjects). **Question source**: Offline Bank / My Files (questions from `AppState.savedQuizzes`;
  Continue is disabled with none, and a files-only test is capped at what is saved) / Mixed (half from files, rest from the bank).
- **Exam options**: auto-submit on timeout (off → clock stops at 00:00, toast, student submits), show explanations after test,
  negative marking (−0.25 per wrong answer, skipped is free).
- `QuizAttempt.negativeMarking` / `hideExplanations` are stored with the attempt (backend columns `negative_marking`,
  `hide_explanations`; run `npm run migrate`). `QuizAttempt.score`/`percent` apply the penalty (percent floors at 0); the results screen
  shows "Score x of n"; the review hides the explanation box when it was switched off.
- **Instructions** (`TestInstructionsScreen`, stateful): each rule row has a right-hand checkbox (`_RuleBox`); the master "I read and understand
  the test rules" row ticks/unticks all rules, ticking every rule ticks it, and **Start test stays disabled until all are ticked**. A "Grading
  scheme" row (+1 / −0.25 / 0, info alert) follows the config. Bottom bar: Go Back · "N Qs • Xm" · Start test (`AppButton.iconAfter`);
  below 360 px the summary moves above two equal buttons. Tests tap the master row first (`_agree` in the test file).
- Tests: `test/student_tests_profile_test.dart`, `backend/test/api.test.js`.
- **Study goal** (Profile › Study, `ProfileAndSettingsScreen._pickGoal`): the sheet marks the current goal; after a pick a "Goal set: …" dialog
  offers the goal's next step (`_goalSteps`): Exam preparation → mock test (`CreateTestScreen`), Daily revision → flashcards, Deep understanding →
  Ask AI (`AiStudyChatScreen`); "Not now" closes it. Before 2026-12-08 a pick only changed the label + a toast, so it felt like nothing happened.
  The goal still does not change anything else in the app. Test: "each study goal leads to its next step".

## Question screens (mock test + practice)
`lib/core/widgets/question_card.dart`: `QuestionCard` (raised white card: topic/difficulty pills, read-aloud speaker, question text; stops reading when
the question changes or the screen closes) and `QuestionNavBar` (floating bar: round Back, "2 / 10", green Next/Submit pill). Mock test
(`TestTakingScreen`) uses both; `McqPracticeScreen` uses the card (keeps Check answer / Next question). A selected option keeps its letter in a green badge.
Read aloud = `lib/core/services/speech_service.dart` (`SpeechService.instance`, `flutter_tts`; tests swap in a fake, web uses speechSynthesis).
Tests: `test/student_tests_profile_test.dart` ("Test taking" group).
`AppPill` text is one line with an ellipsis (loose `Flexible`), so a long bank topic no longer overflows the card on 320 pt phones. The
"320x568 test taking" test used to fail randomly on such topics; regression test "a long topic pill ends in an ellipsis, never overflows".
Close buttons on both screens are `GlassBackButton(icon: xmark, label: 'Close …')` (round). Action bars: Instructions uses one glass pill holding
`_BarPill` Go Back / "10 Qs • 15m" / green Start test; the Practice tab uses `_StartPracticeBar` (green gradient pill, "START PRACTICE" + white
"10 Qs • Mixed ▶" chip; semantics label stays "Start practice · N questions" — tests find it by label, not text).

## Exam question sets (student) and question papers (teacher) — added 2026-12-11
Shared core in `lib/core/services/papers/`: `question_models.dart` (`QuestionType` mcq/short/long, `QuestionItem` with marks/answer/
subject/chapter/topic/difficulty 1–3, `QuestionSet`, `QuestionPaper` with `sections` A/B/C, `totalMarks`, `durationMinutes`), `question_ai.dart`,
`duplicates.dart` (`DuplicateDetector`: normalised wording + token similarity; `groups`, `findIn`), `paper_pdf.dart` (`PaperPdf.questionSet`,
`questionPaper`, `answerKey`; DejaVu fonts in `assets/fonts/` so ², √, Greek etc. print), `pdf_saver.dart`, `paper_store.dart` (device copies
`question_sets_v1` / `question_papers_v1` / `question_bank_v1`). Shared UI: `lib/screens/shared/question_widgets.dart` (`QuestionView`,
`AnswerPanel` — its label renders UPPERCASE, so tests look for 'YOUR ANSWER · 2/2'; `CountTile`, `QuestionTypeFilter`, `exportPdf`).
- **No fixed question limit.** `QuestionSetGenerator` splits the material with `QuestionChunker` and asks each part for as many questions as it
  supports (`SetBudget.bounds`: per 1k chars ≈3 MCQ / 2 short / 0.8 long, capped per call so output stays under 3,600 tokens), runs parts in
  parallel (4 on `priorityAi`, else 2), dedupes across parts. A long PDF therefore yields 50–100+ questions. Material read = 3× `maxContextChars`.
- **Quota:** one generation ticket per run (`reserveGeneration(kind: 'set')`; server `reserveGeneration` skips the per-quiz question cap and the
  files requirement for `kind === 'set'`). Solve / answer key / improve / marking do not reserve. Released on failure or cancel.
- **Student** (Practice tab → "Exam questions from my files" in `student_solver_and_mcqs.dart`): `question_sets/` setup (files + which types)
  → generating (extract → parts → save) → `QuestionSetScreen` (answers hidden until solved; "Solve with AI" = `QuestionSolver`, "Solve manually" =
  `QuestionSetSolveScreen`, MCQs auto-marked, written answers marked by `AnswerEvaluator`) → results show **Your answer** and **AI answer** as
  separate panels. PDF download with MCQ / short / long sections, optionally with answers. `QuestionSetsListScreen` lists saved sets.
- **Teacher** (`lib/screens/teacher/papers/`; entry: Home "Question papers" section + Exams tab row): `QuestionPapersScreen` hub, `createPaper`
  → `PaperDetailsScreen` (title, subject, grade, chapter, school, duration, instructions) → `PaperEditorScreen` (paper builder: write MCQ/short/long
  in `question_editor_screen.dart` (+ "Improve with AI", `QuestionImprover`), "Generate with AI" = `ai_question_generator_screen.dart`
  (`TopicQuestionGenerator` from subject/chapter/topics, Easy/Medium/Hard, every suggestion approve/edit/discard; repeats of the paper dropped),
  from the bank; per-section marks with auto total, reorder, sort easy→hard, duplicate warning + "Remove repeats", "Write with AI" fills the
  answer key, Ready/Draft, separate PDFs for paper and answer key). `QuestionBankScreen` groups subject › chapter › topic with search, filters and
  "Find duplicates". `AnswerCheckScreen`: teacher types a student's answers, MCQs auto-score, AI suggests marks + feedback for written ones (half
  steps, never overwrites a mark the teacher set).
- Sync: `AppState.saveQuestionSet/savePaper/saveToBank` upsert (newest first) and mirror to `PUT /api/qsets|papers|bank/:id` (tables
  `question_sets`, `question_papers`, `bank_questions` in `db/schema.sql`; migrated on the live DB and deployed on 2026-12-11).
  `npm run verify:live` (local `next start` against the `.env` DB, throwaway accounts deleted at the end) covers them: 68 checks, all pass.
  Since the 2026-12-08 mail fix, register answers 503 `mail_unavailable` **before** saving in production mode without SMTP, so the script
  now inserts its verified throwaway users itself (`hashPassword`) instead of relying on the row existing.
  The bank is newest first, so "Delete repeats" keeps the copy listed first.
- Tests: `test/question_tools_test.dart` (models, duplicates, chunker, AI parsing with `MockClient`, AppState, widget flows for paper builder,
  answer check, student solve, AI generator, bank), `test/papers_pdf_test.dart` (`PDF_OUT=<dir>` keeps the PDFs), `backend/test/api.test.js`,
  `backend/test/subscription.test.js`. Horizontal chip rows in tests need `ensureVisible` before tapping (chips past 390 px miss the hit test).

## Admin panel (web, `backend/public/admin/` + `backend/src/lib/admin`)
Separate from the Flutter app: static vanilla-ES-module UI (folder `backend/public/admin/`) served by the backend at `/admin` (no build step) over `/api/admin/*`. Setup, security model and
endpoints are in `backend/README.md` ("Admin panel"). Create an admin with `npm run admin:create -- --email … --name …`; `ADMIN_PANEL=false` removes it.
- Admins are their own table (`admins`), JWT `{typ:'admin', tv}` 8 h, re-checked in the DB each request (`requireAdmin`); logout/password change bump `token_version`.
  Token lives in sessionStorage. Errors are `{error:{message, code}}`; 401 `admin_session_expired` sends the UI back to sign-in.
- Server routes: `src/admin/{auth,stats,users,subscriptions,ai,announcements,audit,common,index}.js`. Every mutation writes `admin_audit_log` (`audit.js`).
- App-side effects: `users.suspended_at` blocks sign-in (403 `account_suspended`) and revokes refresh tokens; `users.ai_blocked` → 403 `ai_blocked` on `/api/ai/chat`.
  Admin plan grant = subscription row with `environment='admin'`, `auto_renew=false`. Announcements insert `notifications` rows `adm-<id>` (verified, non-suspended users).
  Flutter copy (2026-12-09): `lib/core/services/api/error_copy.dart` (`ErrorCopy.forCode`, applied by `ApiClient` to every failed call). A session that
  gets `account_suspended` (any call or token refresh) is signed out once and `main.dart` shows an "Account suspended" alert (`AppState` account notice);
  `ai_blocked` shows "AI features are turned off for your account…" on every AI screen. Test: `test/server_errors_test.dart`.
  **Send feedback** (Help › Send feedback, server accounts only): `lib/screens/shared/feedback_screen.dart` (`FeedbackScreen`, `SendFeedbackRow`) →
  `AppState.sendFeedback` → `POST /api/feedback`; admin replies arrive as notifications. Test: `test/feedback_test.dart`. App version comes from
  `ErrorReporter.appVersion`, which is hard-coded: bump it with the pubspec version.
- UI (`backend/public/admin/`, served at `/admin` — locally http://localhost:4000/admin while `npm run dev` runs): `js/app.js` shell + hash router (`#/users/:id?…`), `js/pages/*` (each exports `page({query, params})`), `js/components.js` (dialogs, tables, `asyncRegion`),
  `js/charts.js` (SVG bar charts with table toggle, keyboard and tooltip), `styles.css` tokens (light/dark via `html[data-theme]`, set by blocking `js/theme.js`).
  Render with `h()`/`textContent` only (never innerHTML with data); SVG colours via `el.style.fill` (CSP).
  Look mirrors the app's Liquid Glass: `--backdrop` sky→mint gradient + curved `body::before` wash, `--glass*` tokens on sidebar/cards/dialogs,
  `--brand-fill` green pill buttons, Inter (Google Fonts link in `index.html`), green `--focus` ring. Change tokens, not per-component colours.
- Usage (`src/admin/usage.js`, `user_activity` written by `touchActivity` in `requireAuth`, 5-min throttle) and AI settings (`src/settings.js`, `src/aiProvider.js`,
  `src/admin/settings.js`): `.env` is the default, panel overrides live in `app_settings` key `ai` (merged per field, key AES-256-GCM via `SETTINGS_ENCRYPTION_KEY`,
  never returned/audited, 15 s cache). `src/app/api/ai/chat/route.js` reads `getAiConfig()`. Plan control: `POST /users/:id/subscription/set` (409 `has_subscription` for Apple payers); UI `pages/planDialog.js`.
- Tests: `backend/test/admin.test.js`, `backend/test/admin-security.test.js`. Tests preload `test/setup.mjs`; single file: `node --env-file-if-exists=.env --import ./test/setup.mjs --test test/<file>`. Tests create `…@studybuddy.test` accounts
  and only delete them in `after()`, so a killed run leaves them behind. `setup.mjs` therefore uses `TEST_DATABASE_URL` and **refuses a non-localhost
  `DATABASE_URL`** (the live Neon DB the admin panel shows) unless `ALLOW_SHARED_TEST_DB=1`. Test DB (2026-12-09): a local Postgres cluster in `H:/pgtest/data`
  (`TEST_PG_DATA`), `TEST_DATABASE_URL=…localhost:5544/studybuddy_test`; `npm test`'s `pretest` (`scripts/test-db.mjs ensure`) starts it, creates the DB and
  loads `db/schema.sql`; `npm run testdb:stop`. 302/302 pass against it. To click through the panel without the live DB, run a second `next dev --webpack`
  from a copy of `backend/` with `DATABASE_URL` set to the test URL (a second `next dev` in the same folder is refused).
  2026-12-07 cleanup of the live DB: 114 test users, 23 test admins, 259 test audit rows, 10 announcements, 30 fake Apple notifications (txn `900000000999`),
  9 orphan trial claims, rate-limit rows. Left: 2 real users, 1 admin.
- Students / Teachers pages (`src/admin/people.js`, `admin/js/pages/peoplePage.js` shared by `students.js` + `teachers.js`): role-scoped lists
  (`GET /students|/teachers` + `/summary`; students: tests, avg score, materials, flashcards, classes; teachers: classes, students, exams, lesson plans).
  `GET /users/:id` also returns `learning` (`learningOf`, rendered by `pages/learning.js` on the user page and side panel). Avg score = raw % correct
  (negative marking ignored). Tests: `backend/test/people.test.js`. Admin logic is in `src/lib/admin/*.js`, routes in `src/app/api/admin/**`.
  There is **no separate Users list page** (removed): Students/Teachers carry the status (`active|unverified|suspended|ai_blocked`) + plan filters (`?status=&plan=`),
  "Invite student/teacher" (`POST /users/invite`) and the row menu (change plan, reset password, suspend/reinstate). `#/users/:id` stays as the account page
  (back link follows the role; `nav: null`); `pages/users.js` only exports `planBadge`/`userCell`. Old bulk-select/CSV export UI is gone (`/users/export` API remains).
- Overview (`pages/dashboard.js` ← `GET /api/admin/stats?days=7|30|90`, `src/lib/admin/stats.js`): KPI cards with sparklines from `daily`
  (signups, cumulative users, active from `user_activity`, paid, quiz, chat), range in the URL (`#/dashboard?days=7`), 60 s auto-refresh while visible.
  Paid = paying + admin grants (`revenue.paying/granted`; MRR counts paying only). Recent activity hides `admin.login/logout`; `ok` comes from `details.ok`.
  Quick actions: grant plan dialog, `#/announcements?compose=1` (focuses the title), AI test call, audit CSV export.
  Summaries of the newer pages (2026-12-09), each linking to its page: Revenue (`revenue.*` from `revenueSnapshot` in `revenue.js`: MRR, new paying /
  cancelled / refunds in the range, trials + conversion, "set to stop renewing"), Feedback (`feedback`: new / open problems / resolved + the 3 newest
  unresolved), Announcements (`announcements`: next scheduled, last sent, overdue > 5 min), Security & housekeeping (`system`: admins with two-step,
  locked admins, IP allowlist, last maintenance run + failed jobs, `CRON_SECRET` set, `@studybuddy.test` accounts left). No "late job" warning on purpose:
  jobs only run after requests or the cron, so a quiet panel looked broken. Tests: "stats reports totals…" and "stats shows the newest…" in `admin.test.js`.
  Announcement history sorts sent/cancelled by when that happened (a cancelled future one used to sit above what was just sent).
- Security (2026-12-09; details + endpoints in `backend/README.md`): TOTP two-step sign-in per admin (`src/lib/admin/twoFactor.js`, no library;
  secret encrypted like the AI key, 10 hashed recovery codes; login → `{twoFactor, ticket}` → `/auth/login/verify`), admins management on
  **Admins & security** (`pages/security.js`, `src/lib/admin/admins.js`: add with a temporary password shown once + `must_change_password`, disable,
  remove, reset password / 2FA, unlock; never yourself, never the last active admin), panel rules in `app_settings` key `admin_security`
  (`requireTwoFactor` → `pages/setup.js` forced setup screen; `ipAllowlist` + env `ADMIN_IP_ALLOWLIST`; saving a list without your own IP → 409).
  Lockout escape: `npm run admin:security -- --clear-allowlist | --no-require-2fa | --reset-2fa --email … | --unlock --email …`.
  QR is drawn by `js/qr.js` (own encoder). Live admins have 2FA off and no allowlist; don't switch them on for the user.
- Feedback inbox (`pages/feedback.js`, `src/lib/admin/feedback.js`; `feedback` table, `user_id ON DELETE SET NULL`), Revenue (`pages/revenue.js`,
  `src/lib/admin/revenue.js`; Apple notifications + Stripe events incl. `charge.refunded`, which must be added to the Stripe webhook), announcement
  scheduling/cancel + audience preview (`pages/announcements.js`), Maintenance (`pages/maintenance.js`, `src/lib/maintenance.js`: AI-usage retention
  default 180 days / `AI_USAGE_RETENTION_DAYS` / min 35 / 0 = forever, `maintenance_runs`, "Delete test accounts"). Jobs run from Vercel Cron
  `GET /api/cron/maintenance` (daily, `CRON_SECRET`) and opportunistically after API requests (≤1/min; `MAINTENANCE_AUTO=false` in tests).
- Not deployed yet (2026-12-09): live `npm run migrate`, Vercel deploy, `CRON_SECRET` on Vercel, `charge.refunded` in the Stripe webhook.
- 2026-12-11 pages (endpoints in `backend/README.md`; libs `src/lib/admin/{classes,questions,library,appErrors,customAi}.js`, pages of the same names in `js/pages/`):
  **Classes** (join code, members, tests, latest results, teacher's roster; New code, remove member), **Questions** (tabs papers / sets / bank,
  delete with reason), **Library** (scans load on tap as `data:` URLs because the CSP blocks `blob:`; remove with reason), **App errors**
  (`client_errors` grouped by `md5(message)`, resolve / reopen / delete; needs the `resolved_at`/`resolved_by` columns, so the live DB must be
  migrated first), **Custom AI access** card on AI settings (`app_settings` key `custom_ai` + `CUSTOM_AI_EMAILS` + active admins; saved models can be
  switched off or deleted), **Export data** on the account page (`GET /users/:id/export`, JSON, no secrets). The account page's learning block
  (`pages/learning.js`) links to the filtered lists (`?owner=` / `?teacher=`); teacher tile "Results published" = `exams.status='published'`,
  not handed out. Overview shows their counts too. Sheets close on route change (`sheet.js`).
  CSS gotchas: `.table-cards` right-aligns `.cell-wrap` only under 720 px (first cell stays left); `.page-tabs .segmented` is `max-width: none`
  so the pill covers every tab while `.page-tabs` scrolls on phones. Tests: 302/302 (`npm test`).
- Delete account (2026-12-11): Students/Teachers row ⋯ menu, the side panel ("Delete Account") and the account page all call `deleteUser` in
  `pages/userActions.js` (type the account's email, case-insensitive; role-specific list of what goes). Server `deleteUser` (`src/lib/admin/users.js`)
  cancels a Stripe subscription first (`cancelStripeForUser`), cascades the delete and returns `appStoreRenews` (Apple can't be cancelled
  server-side → red toast, audit detail "App Store subscription still renews"). Tests in `admin.test.js`.
- Scrollbars (2026-12-11, `styles.css` tokens `--scroll-thumb*`/`--scroll-track`): slim rounded thumb, no arrow buttons, thicker on hover, green
  while dragged. Chrome ignores `::-webkit-scrollbar` on any element that sets `scrollbar-width`/`scrollbar-color` and draws the system bar
  with arrows (that was the sidebar bug), so use those two only in the Firefox `@supports` block (or as `scrollbar-width: none` for hidden
  scrollers). The window's bar is styled through `body::-webkit-scrollbar` (14 px glass rail); `html::` has no effect. The sidebar `.nav`
  thumb only shows while the pointer is over the sidebar.

## Plans management (admin)
The plan catalogue is DB-backed: `backend/src/plans.json` is the built-in default, overrides live in `app_settings` key `plans` (one full document).
`backend/src/plans.js` exposes live ES bindings (`PLANS`, `PLAN_IDS`, `TRIAL_DAYS`…) mutated in place by `setCatalog`; `loadPlans()` at boot,
`startPlanSync()` (20 s) for other instances. Mutations (`src/admin/plans.js`: `/api/admin/plans`, `/plans/:id`, `/reset`, `/trial-settings`) run in a
transaction under an advisory lock, then `adoptCatalog`. `subscriptions.plan` CHECKs were dropped (custom plan ids are allowed).
- Fully admin-driven (files now live in `backend/src/lib/plans.js`, `backend/src/lib/admin/plans.js`, defaults `plans.json`): only **Free** is protected (no rename/rank/price/disable/delete).
  Pro/Max can be renamed, re-priced, disabled ("Disable plan", `active:false`) or deleted when nobody is on them and they are not the trial plan; `POST /plans/:id/reset` restores a shipped plan (even a deleted one).
  Plans carry `features` (≤8 lines × 80 chars, optional; the app generates bullets from limits when empty). Disabled plans stay valid for their members.
  `publicCatalog()` (sent inside every `/api/subscription`) now lists ALL plans in rank order with `active`, `features`, plus `trialDays` and `trialPlan`; deleted plans are absent. The app replaces its plans with it (no app update needed).
- Client: `SubscriptionInfo.fromJson` calls `applyServerCatalog(j['catalog'])`, which REPLACES `kPlans`, `kTrialDays` and `kTrialPlan` (built-in defaults are only the offline fallback; `resetPlanCatalog()` restores them). `PlanId` is a string-id value class, so custom plans work with no app update. The paywall and compare table draw one card/column per active plan and refresh on open and on app resume. Drift test compares defaults with `backend/src/lib/plans.json` (ignores features/description/active). Tests: `test/dynamic_plans_test.dart`.
- UI: `admin/js/pages/plans*.js`, `admin/js/plansStore.js` (replaces hard-coded Pro/Max lists). Tests: `backend/test/plans.test.js`, "server catalog" group in `subscription_controller_test.dart`.
- Plan drawer (`pages/planForm.js`) has a **Members** section (not for Free/disabled plans): search people (≥2 chars), pick an end date / "No end date",
  and on save each person gets `POST /users/:id/subscription/set` (App Store payers fail with 409 and are listed in a toast). Edit mode lists who is on the plan now.
- Trial length is **3 days** (user's decision 2026-12-09): set live via Plans › Edit trial (`app_settings` `plans`) and as the default in `plans.json` /
  `kDefaultTrialDays`. Trials that already started keep their end date.
- "Plan during the trial" also offers **Free (no trial)** (2026-12-09): `trialPlan: 'free'` = trial off. Server: `trialOffered()` in
  `src/lib/plans.js` gates `trialEligible`, `hasTrialAccess`, `startTrial` (409) and admin `extendTrial` (409 `trial_off`); the Plans banner
  reads "Free trial · Off". App: `canStartTrial` and `LocalSubscriptionBackend` also require `kTrialPlan.isPaid`
  (test "a trial plan of Free means no trial is offered"). The live setting is still 3 days of Starter.

## Sign in with Apple
Backend in `backend/README.md` ("Sign in with Apple"): `POST /api/auth/apple {identityToken, nonce, name?, role?}`, same `role_required` flow as Google.
- `lib/core/services/auth/apple_auth.dart`: `AppleAuth.instance` (swappable) wraps `sign_in_with_apple`; only iOS/macOS (`isAvailable`), elsewhere the button
  explains it. A random nonce is generated per attempt, its SHA-256 goes to Apple, the raw nonce goes to our server. Cancelling returns null.
- `ios/Runner/Runner.entitlements` (`com.apple.developer.applesignin`) is referenced from all three Runner build configs; the App ID needs the capability.
- Not done: revoking the Apple token on account deletion (needs a .p8 key + Apple `/auth/revoke`). Not testable offline.
- Tests: `test/apple_signin_test.dart`, `backend/test/apple-signin.test.js`.

## Class assignments (teacher → student)
A teacher marks an exam assigned to a class (`exams` resource; server `src/lib/classroom.js` `assertAssignable` / `notifyAssigned`, due date optional).
Students see "Assigned to you" (`lib/screens/student/assigned_tests_screens.dart`: `AssignmentRow`, `openAssignment`, taking via the mock-test engine,
`AssignedResultScreen`). Marks are graded **by the server**; the answer key is revealed after the due date (immediately when none); error code
`assignment_closed` once it has passed. Client side: `lib/core/services/classroom/assignments.dart`, `AppState.refreshAssignments`.
Tests: `test/assignments_test.dart`, `backend/test/assignments.test.js`.

## Class roster (teacher class page, real data)
`ClassDetailScreen` lists `ClassRoster.build(class, exams, members:)` (`lib/core/services/classroom/class_roster.dart`): students who joined with the code
(`AppState.classMembers` → `GET /api/classes/:id/members`, cached in `cachedMembers(classId)`, cleared on sign-out; server mode only, loader + retry row)
plus names the teacher added (`ClassRoom.students`, "paper only"), deduped by name. Marks come **only from graded papers** of that class (online
submissions match by `studentId`, scanned ones by name); no papers → "No marks" / "Unranked". `ClassStudent.attendance` and `ClassRoom.average` are gone;
the stored `ClassStudent.average` is legacy and never shown. Class/home averages use `ClassRoster.paperAverage`. Demo seed rosters are names only.
Tests: `test/class_roster_test.dart`, `test/teacher_home_classes_test.dart`, class page test in `test/account_access_test.dart`.

## Study chat (AI + retrieval)
`lib/core/services/study_chat_ai.dart` (`StudyChatResult.usedAi`): retrieves passages from `LibraryDoc.content` (`StudyAi.bestPassages`), asks the model through
`QuizServices.buildAiClient()` / the built-in `/api/ai/chat`, and falls back to the offline `StudyAi` "Demo AI" (with the failure reason) when AI is off or fails.
Supports attached files/photos (`attached:` list of `LibraryDoc`s): attached text is injected first into the prompt within a 9000-char budget and cited by doc name.
- Composer attachments: `_attach()` action sheet (Choose a file / Choose a photo) and `_photo(ScanSource.camera)`. Photos crop through `ScanReviewScreen` and downscale via `shrinkForAi`. Reading uses `MaterialIngestor.fromFile` (PDF text layer or AI vision OCR). While reading, a `_PendingChip` shows progress and can be dismissed. Sent message prefixes with `Attached: <name>`.
- Voice input: `VoiceInput.instance` (`lib/core/services/voice_input.dart`, wraps `speech_to_text`), animated red recording button, auto-stops on silence or tap, dictates into the composer field.
- Copy: every AI answer has a round icon-only copy button in its footer (`_CopyButton`, no text; semantics "Copy message", turns into a green tick / "Copied" for 2 s); long-press on any bubble
  (also the student's) copies with a "Message copied" toast. Test: "copy button under an answer copies it" in `test/student_home_library_test.dart`.
- **Voice chat** (2026-12-08, ChatGPT-style): with an empty composer the Send button becomes a waveform "Start voice chat" button → mic permission →
  `VoiceChatScreen` (`lib/screens/student/voice_chat_screen.dart`, full-screen). Loop: listen (2.2 s pause ends the turn) → `ask` callback = chat's `_ask(q, voice: true)`
  (question + typed answer land in the normal chat history) → `SpeechService` reads `speakableText(answer)` (markdown/LaTeX stripped, ~700 chars, then
  "The rest is written in the chat") → listens again. Main button: send / interrupt / talk; mute (answers only shown, mic waits for a tap); End.
  English/اردو choice in the Voice settings sheet, "Language" section (header pill removed 2026-12-08; `localeId` en_US / ur_PK, prefs `voice_chat_locale_v1`); TTS picks `ur-PK` for Urdu-script text when the device has it.
  `StudyChatAi.answer(voice: true)` asks for a reply in the student's language, answer first, plain-text maths. Silence → "Paused", never an empty question.
  Redesign (2026-12-08): `_VoiceOrb` (Ticker-driven wavy mint/teal layers; reacts to mic loudness via `VoiceInput.start(onLevel:)`, static under reduced motion),
  live caption of heard words, "Show transcript" (bubbles), answer caption with "Play again", suggestion chips (`suggestions:` = `StudyAi.suggestedPrompts`,
  Urdu list when اردو) that ask without the mic, gear → "Voice settings" sheet: read aloud, "Keep listening" (hands-free, `voice_chat_hands_free_v1`),
  reading speed Slow/Normal/Fast (`SpeechService.rate`, `voice_chat_rate_v1`, restored on close). Header shows `aiName` ("Demo AI" without an account).
  Tests: `test/voice_chat_test.dart` (fake voice + fake speech; the screen animates forever, so tests `pump` in steps instead of `pumpAndSettle`).
- "Attachments are simulated in this demo" / "Attached scan: … (simulated)" on a phone = an APK built before commit `4632068`. The fix is a fresh build
  (`build apk --release --dart-define-from-file=env/prod.json`), copied to the gitignored repo-root `StudyBuddy.apk` (rebuilt 2026-12-11 as **1.4.9+14**: question sets, question papers, bank, 2-line row titles, preview retry; same signing cert as 1.4.7, so it installs as an update).
  A version bump touches four places: `pubspec.yaml`, `ErrorReporter.appVersion`, the Profile "Version" row/toast in `student_tests_and_profile.dart`,
  and its expectation in `test/student_tests_profile_test.dart`. Check a build with `aapt2 dump badging <apk>` (`C:\Android\Sdk\build-tools\37.0.0`). To check an APK:
  `unzip -p <apk> lib/arm64-v8a/libapp.so | grep -a -c "Attachments are simulated"` must print 0.
Server limits: per-minute limiter plus a **per-plan daily AI quota** (`plans.json` ↔ `plan_catalog.dart`, `assertDailyAllowance` in `src/lib/ai.js`, counts
`ai_usage_events` kinds chat/quiz; 429 with a readable message). Needs `AI_API_KEY` in `backend/.env` (or the admin AI settings).
Tests: `test/study_chat_ai_test.dart`, `test/study_chat_attach_test.dart`, `backend/test/ai.test.js`.

## Question bank, flashcards (SRS), reminders
- Bank: `lib/core/data/question_bank*.dart` — 424 questions across Physics / Maths / Biology / CS, tagged topic + difficulty (`test/question_bank_test.dart`
  checks counts, duplicates and answer indices).
- Flashcards: `lib/core/services/srs.dart` (trimmed SM-2; Again/Hard/Good/Easy → `dueAt`, `interval`, `ease`, synced). Review screen in
  `student_tests_and_profile.dart` (tap to flip, swipe right = Good, left = Again, buttons preview the next interval). Tests: `test/srs_test.dart`.
- Reminders: `lib/core/services/reminders/` — `ReminderPlan` builds notifications (streak at risk, due cards, assignment due), `ReminderService` wraps
  `flutter_local_notifications` (`supported` is false on web/desktop), `reminder_permission.dart` asks the OS. Tests install `fake_reminders.dart` via
  `test/flutter_test_config.dart`. Users who chose notifications during onboarding before this shipped must toggle "Study reminders" once to grant OS permission.
  Real delivery is unverified on a device.

## Study calendar (student)
`lib/screens/student/study_calendar_screen.dart` (`StudyCalendarScreen(initialMode:, initialDate:)`, `CalendarViewMode` day/week/month/progress). Opened from
Profile › Study › "Study calendar", the Home "Calendar" quick action and the Home "Today's schedule" section (`_TodayScheduleSection`, hidden with no sessions).
- Model (`models.dart`): `StudySession` (subject, title, notes, `startDate` 'YYYY-MM-DD', `startTime` 'HH:MM', duration, `RepeatRule` none/daily/weekly/monthly,
  `weekdays` 1=Mon, `untilDate`, `reminderMinutes` null/0/n, `overrides` keyed by ORIGINAL date). `occurrencesBetween(from, to, now:)` expands them
  (monthly clamps to month end; moved occurrences appear on their new day even when the original is out of range). Status: set ones (completed/skipped)
  win, else missed / inProgress / upcoming from the clock. Use calendar arithmetic (`DateTime(y, m, d + n)`), never `Duration(days:)` (DST).
- AppState: `sessions`, `add/update/deleteSession`, `setOccurrenceStatus`, `rescheduleOccurrence`, `cancelOccurrence`, `occurrencesForRange/Day`. Synced as
  resource `schedule` → `PUT /api/schedule/:id` (table `study_sessions`, student only; run `npm run migrate`), loaded from `/api/bootstrap`; codec `scheduleToApi/FromApi`.
- Colours: `SubjectColor.forSubject(name, known)` (`lib/core/theme/subject_colors.dart`, 8 dark-aware colours).
- Reminders: `planReminders(sessions:)` adds a lead (`reminderMinutes` before) and a start notification per occurrence (ids 3000+, max 20, none while asleep,
  none for completed/skipped).
- Tests: `test/study_calendar_test.dart` (recurrence, state, reminders, Day/Week/Month/Progress, 320 pt overflow check), `backend/test/schedule.test.js`.

## Teacher scan = preview
`teacher_omr_and_grading.dart`: scanning is labelled **Preview** (deterministic sample results, `exam_sets.dart`). For server accounts it is blocked with an
explanation so fake marks can't reach real students. Real OMR (bubble detection) is not built.

## Legal pages and crash reports
- `backend/src/legal.js` serves `/terms` and `/privacy` (draft text — **needs legal review**; set `LEGAL_COMPANY`, `LEGAL_CONTACT_EMAIL`). The app links to them via
  `AppState.legalUri` / `lib/screens/shared/legal.dart` (`showLegal`, `LegalLink`; the offline demo shows the in-app summary only). Tests: `test/legal_test.dart`, `backend/test/legal.test.js`.
- `POST /api/client-errors` (`src/app/api/client-errors/route.js`, table `client_errors`) receives uncaught Flutter errors from `lib/core/services/error_reporter.dart`
  (`ErrorReporter.install(api)` in `main.dart`; 10 per session, de-duplicated; `appVersion` is hardcoded to match pubspec — bump both). No dashboard yet: query the table.
  Tests: `test/error_reporter_test.dart`.

## CI
`.github/workflows/ci.yml`: Flutter job (`flutter analyze lib --no-fatal-infos`, `flutter test`, `flutter build web`) and backend job (Postgres service,
`npm run migrate`, `npm test`; the `sslmode=disable` URL skips TLS in `src/lib/db.js`). Not yet run anywhere (no GitHub remote) — expect small fixes on the first run.
Analyzer baseline: 16 pre-existing infos (curly braces etc.), no errors or warnings.

## Audit & roadmap (updated 2026-12-02)
The six "feels unfinished" gaps (AI chat, assignments, question bank, SRS, reminders, scan preview) and the Apple / legal / AI-quota / crash-report / CI
blockers are done (sections above). Remaining, from reading the code:

### Release blockers / hardening
- Set real values: `AI_API_KEY`, `LEGAL_*`, the "Sign in with Apple" capability on the App ID, iOS/Android Google OAuth clients, App Store product ids. Have the legal text reviewed.
- Revoke Apple tokens on account deletion (App Store guideline) — needs the .p8 secret.
- Verify on real devices: local notifications (Android gradle changes, iOS permission), StoreKit sandbox, Apple/Google sign-in.
- `/api/ai/chat` per-minute limiter is in-memory (resets on restart, not shared across instances); the daily quota is in Postgres.
- Real crash reporting dashboard/alerting (Sentry/Crashlytics) instead of just the `client_errors` table.
- Big files: `app_state.dart` and screen files of 1.7–2.7k lines (`student_tests_and_profile.dart` holds mock test + flashcards + profile + history). Split by feature.
- Accessibility: Semantics added to the shared tap wrapper and the flashcard flip; still audit tap targets (≥44 px), focus order, 200% text scaling, reduced motion per screen.
- Dark mode: visually spot-checked on Home only; run a pass per screen (`test/dark_mode_test.dart` is the only automated coverage).

### New features worth adding (ordered by value/effort)
1. **Study plan & daily goal**: exam date → daily quota of cards/questions, progress ring on Home, streak freeze.
2. **Weak-topic practice**: attempts store topic per question; build "Practice my weak topics" and a topic mastery chart.
3. "Explain this question" (AI) on mock-test/practice review; teacher "send reminder" to students who haven't submitted.
4. **Notes/Library upgrades**: multi-page scan with crop, folders/tags, search inside note text, export (PDF/CSV for teachers).
5. **Pomodoro / focus timer** with study-time stats; opt-in class streaks/leaderboards.
6. **Localization** (Urdu/RTL first): no `flutter_localizations`/ARB yet; strings are hard-coded English. Plus an AI answer-language setting.
7. **Offline mode**: the queue is fire-and-forget; add a cached bootstrap, a visible offline/syncing state and conflict handling.
8. Weekly progress email (`mailer.js` exists); **ads** only if the Free plan needs them (`adFree` is a flag only).
9. **Tablet/desktop layout**: the web build is a phone column; add a centred max width and a side nav at ≥ 900 px.
10. **Admin panel**: 2FA, admin management UI, retention for `ai_usage_events`, per-user AI quota view.

## Web deploy (Vercel `klyro-web`)
The `klyro-web` project is **not git-connected**: pushing does not redeploy it (the backend project `klyro-app` does). Deploy by building
(`flutter build web --release --no-tree-shake-icons --base-href /app/ --dart-define=API_BASE_URL=https://klyro-app-omega.vercel.app`; under Git Bash
set `MSYS_NO_PATHCONV=1` or the base href gets mangled), copy the output to `site/app`, add `landing/*` and a `vercel.json` with the `/app/:path*` rewrite,
then `vercel link --project klyro-web` + `vercel deploy --prod` from `site/`. A stale deploy served an old build for hours.
2026-12-11: both Vercel projects had been deleted and were recreated, then the user connected both to GitHub (`XtroEdge219/KlyroApp`, `main`), so a
push now deploys both. Root Directory must be `backend` (klyro-app) and `frontend` (klyro-web, builds with `vercel-build.sh`, env `GOOGLE_CLIENT_ID`);
with `.` the builds were empty (404 / Error). `.gitignore` ignores all images, so the logos/icons those builds need are re-included by `!` rules there;
add any new app image the same way or git builds ship without it. With rootDirectory `frontend`, a CLI deploy from `site/` no longer works. API: `https://klyro-app-omega.vercel.app` (`klyro-app.vercel.app` belongs to someone else; env vars copied from `backend/.env`
plus a new `CRON_SECRET`). App: `https://klyro-web-livid.vercel.app/app/`.
Machines without a GPU (VMs, remote desktops: WebGL renderer "Basic Render Driver"/SwiftShader) take seconds per frame, so taps look dead.
`web/index.html` sets `window.__softwareRendering`; `RenderBudget.watch()` (via `software_rendering*.dart`) then starts in lite mode (no blur, instant pages).

## Permissions (camera / notifications / microphone)
Switches ask the system the moment they are turned on, and stay off when refused (alert explains; "Open Settings" on phones).
`lib/core/services/permissions/device_permissions.dart` (`DevicePermissions.instance`, swappable; `FakeDevicePermissions` is installed for every test
in `test/flutter_test_config.dart`): camera = `permission_handler` on iOS/Android, `getUserMedia` on web (`browser_permissions_web.dart`);
notifications = `ReminderService.requestPermission` on phones, `Notification.requestPermission` on web (web has no reminder delivery yet);
microphone = `permission_handler` microphone (+ speech on iOS), `getUserMedia(audio: true)` on web (`browser_permissions_web.dart`), true on desktop.
UI helper `lib/screens/shared/permission_prompts.dart` (`askForPermission`), used by onboarding `PermissionsScreen` (switches default OFF now) and Profile › Privacy.
Needs `CAMERA` + `RECORD_AUDIO` in `AndroidManifest.xml`, speech recognizer query intent, and `PERMISSION_CAMERA=1`, `PERMISSION_MICROPHONE=1`, `PERMISSION_SPEECH_RECOGNIZER=1` in `ios/Podfile` (hand-written; if the Podfile is ever regenerated, re-add the macros).
Microphone is used by `VoiceInput` in study chat.

## Brand logo
Source art: dark emerald rounded tile with a glowing brain + book. Assets: `frontend/assets/brand/logo.png` (512, rounded) and `logo_square.png` (1024, full-bleed);
`AppLogoWidget` (`common_widgets.dart`) draws `logo.png`. Launcher: Android `mipmap-*/ic_launcher.png` + adaptive `drawable-nodpi/ic_launcher_foreground.png` on `#0E2E1E`,
iOS `AppIcon-1024.png`, web `favicon.png` + `icons/*` (boot screen uses `Icon-192.png`). Non-Flutter surfaces: `frontend/landing/logo.png`, `backend/public/logo.png`
(home page), `backend/public/admin/{logo,favicon}.png`. Regenerate all from one source when the art changes.
