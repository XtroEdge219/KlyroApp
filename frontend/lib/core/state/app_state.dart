import 'dart:async';
import 'dart:typed_data';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

import '../services/library/scan_image_ops.dart';
import '../services/library/scan_session.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/models.dart';
import '../data/question_bank.dart';
import '../data/subject_catalog.dart';
import '../services/api/api_client.dart';
import '../services/api/auth_backend.dart';
import '../services/api/codec.dart';
import '../services/api/error_copy.dart';
import '../services/classroom/assignments.dart';
import '../services/papers/paper_store.dart';
import '../services/papers/question_models.dart';
import '../services/quiz/saved_quiz_store.dart';
import '../services/srs.dart';
import '../services/subscription/store_gateway.dart';
import '../services/subscription/subscription_backend.dart';
import '../services/subscription/subscription_controller.dart';

/// Single source of truth for the whole app. Screens read it with
/// `AppScope.of(context)` (rebuilds on change) or `AppScope.read(context)`.
///
/// Without an [ApiClient] everything lives in memory (tests, screen catalog).
/// With one, and a signed-in session, each change is applied locally first and
/// then mirrored to the server in order; sign-in loads the account's data.
class AppState extends ChangeNotifier {
  AppState({
    bool seed = true,
    AuthBackend? auth,
    ApiClient? api,
    SubscriptionController? subscription,
  }) : auth = auth ?? const DemoAuthBackend(),
       _api = api,
       subscription =
           subscription ??
           SubscriptionController(
             backend: api == null
                 ? LocalSubscriptionBackend()
                 : RemoteSubscriptionBackend(api),
             // Only the real (server-backed) app talks to the App Store.
             store: api != null && AppleStoreGateway.platformSupported
                 ? AppleStoreGateway()
                 : const UnavailableStoreGateway(),
             // On the web, checkout takes over the tab and returns to the app.
             openUrl: (uri) => launchUrl(
               uri,
               mode: LaunchMode.externalApplication,
               webOnlyWindowName: kIsWeb ? '_self' : null,
             ),
           ) {
    if (seed) _seed();
    api?.onSessionExpired = _onSessionExpired;
    api?.onAccountSuspended = _onAccountSuspended;
    this.subscription.addListener(notifyListeners);
    // Offline demo has no sign-in to load a plan from.
    if (api == null) unawaited(this.subscription.refresh());
  }

  /// The user's plan, trial and purchases (see [SubscriptionController]).
  final SubscriptionController subscription;

  @override
  void dispose() {
    subscription
      ..removeListener(notifyListeners)
      ..dispose();
    super.dispose();
  }

  /// Sign-in / sign-up / password-reset calls.
  final AuthBackend auth;
  final ApiClient? _api;

  int _idCounter = 100;
  final math.Random _random = math.Random();

  /// Ids are generated on the device and must stay unique across sessions and
  /// devices, so they carry the clock plus a random suffix.
  String newId(String prefix) =>
      '$prefix${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
      '${(_idCounter++).toRadixString(36)}'
      '${_random.nextInt(1 << 24).toRadixString(36)}';

  // ───────────── Server sync ─────────────

  /// True when a server session is active and changes are mirrored.
  bool get isRemote => _api?.hasSession ?? false;

  /// Where a public page (`terms`, `privacy`) is hosted; null without a server.
  Uri? legalUri(String page) {
    final base = _api?.baseUrl;
    return base == null || base.isEmpty ? null : Uri.tryParse('$base/$page');
  }

  Future<void> _queue = Future<void>.value();
  String? _syncError;

  /// Last failure to save to the server (null when everything is saved).
  String? get syncError => _syncError;

  bool _restoring = false;

  /// True while a saved session is being resumed at launch.
  bool get restoring => _restoring;

  /// Mirrors a change to the server. Operations run strictly in order so an
  /// add followed by a delete can't overtake each other; transient network
  /// failures are retried before surfacing [syncError].
  void _sync(Future<void> Function(ApiClient api) op) {
    final api = _api;
    if (api == null || !api.hasSession) return;
    _queue = _queue.then((_) => _runSync(api, op));
  }

  Future<void> _runSync(
    ApiClient api,
    Future<void> Function(ApiClient api) op,
  ) async {
    for (var attempt = 0; ; attempt++) {
      if (!api.hasSession) return; // signed out meanwhile
      try {
        await op(api);
        if (_syncError != null) {
          _syncError = null;
          notifyListeners();
        }
        return;
      } on ApiException catch (e) {
        if (e.network && attempt < 3) {
          await Future<void>.delayed(Duration(seconds: 1 << attempt));
          continue;
        }
        // _onSessionExpired / _onAccountSuspended sign the user out.
        if (e.status == 401 || e.isAccountSuspended) return;
        _syncError = e.message;
        notifyListeners();
        return;
      }
    }
  }

  /// Loads the signed-in account's profile, settings and data.
  Future<void> _bootstrap(ApiClient api) async {
    final out = await api.get('/api/bootstrap');
    final u = (out['user']! as Map).cast<String, Object?>();
    _user = userFromApi(u);
    _settings = settingsFromApi(u['settings'], _settings);
    _bootstrapped = true;

    _clearUserData();
    _notifications.addAll(parseAll(out['notifications'], notificationFromApi));
    _docs.addAll(parseAll(out['docs'], docFromApi));
    for (final (docId, m) in parseAll(out['chat'], chatFromApi)) {
      _chats.putIfAbsent(docId, () => []).add(m);
    }
    _cards.addAll(parseAll(out['flashcards'], flashcardFromApi));
    _attempts.addAll(parseAll(out['attempts'], attemptFromApi));
    _savedQuizzes.addAll(parseAll(out['quizzes'], SavedQuiz.fromJson));
    _questionSets.addAll(parseAll(out['qsets'], QuestionSet.fromJson));
    _papers.addAll(parseAll(out['papers'], QuestionPaper.fromJson));
    _bank.addAll(parseAll(out['bank'], QuestionItem.fromJson));
    _questionSets.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    _papers.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    _loadOwnAvatar(api, u['avatarUpdatedAt'] != null);
    _classes.addAll(parseAll(out['classes'], classFromApi));
    _enrollments.addAll(parseAll(out['enrollments'], enrollmentFromApi));
    _lessons.addAll(parseAll(out['lessons'], lessonFromApi));
    _exams.addAll(parseAll(out['exams'], examFromApi));
    _assignments.addAll(parseAll(out['assignments'], assignmentFromApi));
    _sessions.addAll(parseAll(out['schedule'], scheduleFromApi));
    _mergeOnlineSubmissions(onlineSubmissionsFromApi(out['examSubmissions']));
    final sub = out['subscription'];
    if (sub is Map) {
      subscription.apply(sub.cast<String, Object?>());
    } else {
      await subscription.refresh();
    }
    // Without a plan there is nothing to offer a trial on.
    if (!subscription.loaded) _trialOfferPending = false;
    _syncError = null;
    notifyListeners();
    unawaited(subscription.attach());
  }

  void _clearUserData() {
    _setAvatar(null);
    _avatarCache.clear();
    _notifications.clear();
    _docPreviews.clear();
    _previewRequested.clear();
    _docs.clear();
    _chats.clear();
    _cards.clear();
    _attempts.clear();
    _savedQuizzes.clear();
    _questionSets.clear();
    _papers.clear();
    _bank.clear();
    _classes.clear();
    _members.clear();
    _enrollments.clear();
    _lessons.clear();
    _exams.clear();
    _assignments.clear();
    _sessions.clear();
  }

  void _onSessionExpired() {
    _user = null;
    _trialOfferPending = false;
    _clearUserData();
    subscription.reset();
    _syncError = null;
    notifyListeners();
  }

  String? _accountNotice;

  /// Why the user was signed out behind their back (an admin suspended the
  /// account); the sign-in flow shows it once, then calls [clearAccountNotice].
  String? get accountNotice => _accountNotice;

  void clearAccountNotice() => _accountNotice = null;

  /// The server suspended the account mid-session: sign out and say why.
  void _onAccountSuspended() {
    _accountNotice = ErrorCopy.accountSuspendedMessage;
    _onSessionExpired();
  }

  /// Resumes the session saved by an earlier launch, if there is one.
  Future<void> restoreSession() async {
    final api = _api;
    if (api == null) return;
    _restoring = true;
    notifyListeners();
    try {
      if (await api.restore()) await _bootstrap(api);
    } on ApiException catch (e) {
      // Offline: keep the tokens so the next launch can try again.
      if (!e.network) await api.clearSession();
      if (e.isAccountSuspended) _accountNotice = ErrorCopy.accountSuspendedMessage;
    } finally {
      _restoring = false;
      notifyListeners();
    }
  }

  // ───────────── Session / profile ─────────────

  UserProfile? _user;
  UserProfile? get user => _user;
  bool get signedIn => _user != null;
  UserRole get role => _user?.role ?? UserRole.student;

  /// Used when a screen is shown outside a session (catalog / tests).
  UserProfile get profile =>
      _user ??
      const UserProfile(
        name: 'Jane Doe',
        email: 'jane.doe@oxford.edu',
        role: UserRole.student,
      );

  AppSettings _settings = const AppSettings();
  AppSettings get settings => _settings;

  /// The account's settings have been loaded from the server this launch.
  bool _bootstrapped = false;

  bool _trialOfferPending = false;

  /// A brand-new account has just been created and should be shown the free
  /// trial page before the home screen. The trial itself lives on the account
  /// (server side), so this only decides whether the page is offered now.
  bool get trialOfferPending => _trialOfferPending;

  /// The trial page was answered (started, skipped, or no longer applies).
  void dismissTrialOffer() {
    if (!_trialOfferPending) return;
    _trialOfferPending = false;
    notifyListeners();
  }

  /// Starts the app session for [user].
  ///
  /// With a server session the account's saved data replaces whatever is in
  /// memory. [pushProfile] uploads [user] and the current settings first —
  /// used once, when a brand-new account finishes onboarding. [newAccount]
  /// queues the free-trial page ahead of the home screen.
  void signIn(
    UserProfile user, {
    bool pushProfile = false,
    bool newAccount = false,
  }) {
    _user = user;
    _trialOfferPending = newAccount;
    final api = _api;
    if (api == null) unawaited(subscription.refresh());
    if (api != null && api.hasSession) {
      _clearUserData();
      _queue = _queue.then((_) async {
        if (!api.hasSession) return;
        try {
          if (pushProfile) {
            await api.patch('/api/me', {
              ...profileToApi(user),
              'settings': settingsToApi(_settings),
            });
          }
          await _bootstrap(api);
        } on ApiException catch (e) {
          // No plan could be loaded, so there is nothing to offer a trial on.
          _trialOfferPending = false;
          if (e.status != 401 && !e.isAccountSuspended) {
            _syncError = e.message;
          }
          notifyListeners();
        }
      });
    }
    notifyListeners();
  }

  void signOut() {
    unawaited(ScanSessionStore.clearAll());
    _user = null;
    _trialOfferPending = false;
    _setAvatar(null);
    final api = _api;
    if (api != null && api.hasSession) {
      _clearUserData();
      subscription.reset();
      _syncError = null;
      unawaited(api.logout());
    }
    notifyListeners();
  }

  void switchRole(UserRole role) {
    final u = _user;
    if (u == null || u.role == role) return;
    // A real account's type is fixed at sign-up (the server enforces it).
    if (isRemote) return;
    _user = role == UserRole.teacher
        ? UserProfile(
            name: 'Prof. Marcus Vance',
            email: u.email,
            role: role,
            affiliation: 'Physics Dept',
            institution: 'Northfield Academy',
            subjects: const ['Physics'],
          )
        : UserProfile(
            name: 'Jane Doe',
            email: u.email,
            role: role,
            affiliation: 'Undergraduate · Year 2',
            institution: 'Oxford',
            subjects: const ['Physics', 'Mathematics'],
            studyGoal: 'Exam preparation',
          );
    notifyListeners();
  }

  void updateProfile(UserProfile Function(UserProfile) change) {
    final next = change(profile);
    _user = next;
    _sync((api) => api.patch('/api/me', profileToApi(next)));
    notifyListeners();
  }

  void updateSettings(AppSettings Function(AppSettings) change) {
    _settings = change(_settings);
    final next = _settings;
    _sync((api) => api.patch('/api/me', {'settings': settingsToApi(next)}));
    notifyListeners();
  }

  /// Applies settings saved on this device at launch. Not sent to the server:
  /// the account's own copy (loaded by bootstrap) is newer and wins.
  void restoreDeviceSettings(AppSettings Function(AppSettings) change) {
    if (_bootstrapped) return;
    _settings = change(_settings);
    notifyListeners();
  }

  // ───────────── Student: subjects ─────────────

  /// The subjects the student studies, in their order (saved on the profile).
  List<String> get mySubjects => List.unmodifiable(profile.subjects);

  /// What subject pickers offer: the student's own list, or the built-in
  /// question-bank subjects until they have chosen some.
  List<String> get studySubjects =>
      profile.subjects.isEmpty ? QuestionBank.subjects : profile.subjects;

  bool hasSubject(String name) =>
      profile.subjects.any((s) => SubjectCatalog.same(s, name));

  /// Why [raw] can't be added (or, with [except], renamed to); null when fine.
  String? subjectError(String raw, {String? except}) {
    final err = SubjectCatalog.validate(
      raw,
      profile.subjects,
      except: except,
    );
    if (err != null) return err;
    if (except == null && profile.subjects.length >= SubjectCatalog.maxSubjects) {
      return 'You can keep up to ${SubjectCatalog.maxSubjects} subjects. '
          'Remove one first.';
    }
    return null;
  }

  /// Adds a subject. Returns the stored name, or null when [subjectError]
  /// would have refused it.
  String? addSubject(String raw) {
    if (subjectError(raw) != null) return null;
    final name = SubjectCatalog.canonical(raw);
    updateProfile((p) => p.copyWith(subjects: [...p.subjects, name]));
    return name;
  }

  /// Makes sure material filed under [raw] shows up in the student's list.
  /// Does nothing when it is already there, the list is full or it is invalid.
  void ensureSubject(String raw) {
    if (role != UserRole.student || hasSubject(raw)) return;
    addSubject(raw);
  }

  /// Takes a subject off the list. Material filed under it keeps its label and
  /// stays in the library.
  void removeSubject(String name) {
    if (!hasSubject(name)) return;
    updateProfile(
      (p) => p.copyWith(
        subjects: [
          for (final s in p.subjects)
            if (!SubjectCatalog.same(s, name)) s,
        ],
      ),
    );
  }

  /// Renames a subject in place and re-files its library items and saved quiz
  /// questions under the new name. Returns the stored name, or null when the
  /// rename was refused.
  String? renameSubject(String from, String raw) {
    if (!hasSubject(from) || subjectError(raw, except: from) != null) {
      return null;
    }
    final to = SubjectCatalog.canonical(raw);
    if (to == from) return to;
    updateProfile(
      (p) => p.copyWith(
        subjects: [
          for (final s in p.subjects) SubjectCatalog.same(s, from) ? to : s,
        ],
      ),
    );
    for (final d in List.of(_docs)) {
      if (SubjectCatalog.same(d.subject, from)) setDocSubject(d.id, to);
    }
    for (final q in List.of(_savedQuizzes)) {
      if (q.questions.any((x) => SubjectCatalog.same(x.subject, from))) {
        saveQuiz(q.withSubjectRenamed(from, to));
      }
    }
    return to;
  }

  /// Library items filed under [subject].
  int docCountFor(String subject) =>
      _docs.where((d) => SubjectCatalog.same(d.subject, subject)).length;

  /// Questions from saved quizzes about [subject], once each.
  List<McqQuestion> fileQuestionsFor(String subject) {
    final seen = <String>{};
    return [
      for (final quiz in _savedQuizzes)
        for (final q in quiz.questions)
          if (SubjectCatalog.same(q.subject, subject) && seen.add(q.id)) q,
    ];
  }

  /// Everything practice can draw on for [subject]: the offline bank plus
  /// questions from the student's own saved quizzes.
  List<McqQuestion> practicePoolFor(String subject) => [
    ...QuestionBank.all.where((q) => SubjectCatalog.same(q.subject, subject)),
    ...fileQuestionsFor(subject),
  ];

  // ───────────── Notifications ─────────────

  final List<AppNotification> _notifications = [];
  List<AppNotification> get notifications => List.unmodifiable(_notifications);
  int get unreadCount => _notifications.where((n) => !n.read).length;

  void markAllNotificationsRead() {
    for (var i = 0; i < _notifications.length; i++) {
      _notifications[i] = _notifications[i].markRead();
    }
    _sync((api) => api.post('/api/notifications/read-all'));
    notifyListeners();
  }

  void addNotification(String title, String body) {
    final n = AppNotification(
      id: newId('n'),
      title: title,
      body: body,
      time: DateTime.now(),
    );
    _notifications.insert(0, n);
    _sync((api) => api.put('/api/notifications/${n.id}', notificationToApi(n)));
    notifyListeners();
  }

  // ───────────── Student: library ─────────────

  final List<LibraryDoc> _docs = [];
  List<LibraryDoc> get docs => List.unmodifiable(_docs);

  LibraryDoc? docById(String? id) {
    for (final d in _docs) {
      if (d.id == id) return d;
    }
    return null;
  }

  /// How many more items the plan lets the library hold.
  int get libraryRoom =>
      (subscription.limits.maxLibraryDocs - _docs.length).clamp(0, 1 << 30);

  /// An existing item that looks like the same material (same title, or the
  /// same text), so adding it twice can be flagged.
  LibraryDoc? findDuplicateDoc({required String title, String content = ''}) {
    final t = _norm(title);
    final c = _norm(content);
    for (final d in _docs) {
      if (_norm(d.title) == t) return d;
      if (c.length >= 80 && _norm(d.content) == c) return d;
    }
    return null;
  }

  static String _norm(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  LibraryDoc addDoc({
    required String title,
    required String subject,
    required int pages,
    required DocKind kind,
    String summary = '',
    List<String> topics = const [],
    String content = '',
  }) {
    final doc = LibraryDoc(
      id: newId('d'),
      title: title,
      subject: subject,
      pages: pages,
      kind: kind,
      addedAt: DateTime.now(),
      summary: summary,
      topics: topics,
      content: content,
    );
    _docs.insert(0, doc);
    _sync((api) => api.put('/api/docs/${doc.id}', docToApi(doc)));
    notifyListeners();
    return doc;
  }

  /// Keeps the pictures of a scanned item in the account (server accounts only;
  /// the offline demo has nowhere to put them). Queued behind the item itself.
  void saveScanPages(String docId, List<Uint8List> pages) {
    if (pages.isNotEmpty) unawaited(_makePreview(docId, pages.first));
    for (var i = 0; i < pages.length && i < 20; i++) {
      final bytes = pages[i];
      // The server takes up to 2 MB a page; the editor's JPEGs are far smaller.
      if (bytes.isEmpty || bytes.length > 2 * 1024 * 1024) continue;
      final page = i + 1;
      _sync((api) async {
        await api.putBytes('/api/docs/$docId/scans/$page', bytes);
      });
    }
  }

  /// Keeps the picture of a photo or screenshot added from Files, stored like a
  /// one-page scan. Big photos are re-encoded first (the server takes 2 MB).
  Future<void> saveDocPicture(String docId, Uint8List picture) async {
    var bytes = picture;
    if (bytes.length > 512 * 1024) {
      try {
        bytes = await ScanImageOps.process(bytes, ScanEdit.none);
      } on Object {
        // Not decodable here: send it as it is if it fits.
      }
    }
    saveScanPages(docId, [bytes]);
  }

  // Small previews (≤240 px JPEGs) of image items, by doc id. Made from the
  // picture when it is added, or downloaded once from its first stored page.
  final Map<String, Uint8List> _docPreviews = {};
  final Set<String> _previewRequested = {};

  /// Preview of an image item; null while it loads, for other kinds and for
  /// items saved before pictures were kept (the row shows its icon then).
  Uint8List? docPreview(LibraryDoc doc) {
    final hit = _docPreviews[doc.id];
    if (hit != null || doc.kind != DocKind.image) return hit;
    final api = _api;
    if (api != null && api.hasSession && _previewRequested.add(doc.id)) {
      unawaited(_loadPreview(api, doc.id));
    }
    return null;
  }

  /// Downloads an item's first stored picture. A weak connection is retried
  /// (2, 4, 8 s) and, if it still fails, tried again the next time the item is
  /// shown; a 404 (no picture stored) is final for this session.
  Future<void> _loadPreview(ApiClient api, String docId) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final bytes = await api.getBytes('/api/docs/$docId/scans/1');
        await _makePreview(docId, bytes);
        return;
      } on ApiException catch (e) {
        if (!e.network) return;
      }
      if (previewRetryDelay > Duration.zero) {
        await Future<void>.delayed(previewRetryDelay * (1 << attempt));
      }
      if (!_docs.any((d) => d.id == docId)) return;
    }
    _previewRequested.remove(docId);
  }

  /// First wait between preview download attempts (tests set zero).
  @visibleForTesting
  static Duration previewRetryDelay = const Duration(seconds: 2);

  Future<void> _makePreview(String docId, Uint8List picture) async {
    try {
      final thumb = await ScanImageOps.process(
        picture,
        ScanEdit.none,
        maxSide: 240,
        quality: 80,
      );
      if (!_docs.any((d) => d.id == docId)) return;
      _docPreviews[docId] = thumb;
      notifyListeners();
    } on Object {
      // Undecodable picture: keep the icon.
    }
  }

  /// Files a library item under another subject.
  void setDocSubject(String id, String subject) {
    final i = _docs.indexWhere((d) => d.id == id);
    if (i < 0 || _docs[i].subject == subject) return;
    final doc = _docs[i] = _docs[i].copyWith(subject: subject);
    _sync((api) => api.put('/api/docs/${doc.id}', docToApi(doc)));
    notifyListeners();
  }

  void removeDoc(String id) {
    _docs.removeWhere((d) => d.id == id);
    _docPreviews.remove(id);
    _previewRequested.remove(id);
    _chats.remove(id);
    _sync((api) => api.delete('/api/docs/$id'));
    notifyListeners();
  }

  // ───────────── Student: chat (keyed by doc id, '' = general) ─────────────

  final Map<String, List<ChatMessage>> _chats = {};

  List<ChatMessage> chatFor(String? docId) =>
      List.unmodifiable(_chats[docId ?? ''] ?? const []);

  void addChatMessage(String? docId, ChatMessage message) {
    _chats.putIfAbsent(docId ?? '', () => []).add(message);
    _sync(
      (api) =>
          api.put('/api/chat/${message.id}', chatToApi(docId ?? '', message)),
    );
    notifyListeners();
  }

  void clearChat(String? docId) {
    _chats.remove(docId ?? '');
    _sync((api) => api.delete('/api/chat', query: {'docId': docId ?? ''}));
    notifyListeners();
  }

  // ───────────── Student: flashcards ─────────────

  final List<Flashcard> _cards = [];
  List<Flashcard> get flashcards => List.unmodifiable(_cards);

  Flashcard addFlashcard(String front, String back, {String source = ''}) {
    final c = Flashcard(
      id: newId('f'),
      front: front,
      back: back,
      source: source,
    );
    _cards.add(c);
    _sync((api) => api.put('/api/flashcards/${c.id}', flashcardToApi(c)));
    notifyListeners();
    return c;
  }

  /// Records a review: reschedules the card and mirrors it to the server.
  void reviewFlashcard(String id, SrsRating rating) {
    final i = _cards.indexWhere((c) => c.id == id);
    if (i < 0) return;
    final card = _cards[i] = Srs.review(_cards[i], rating, DateTime.now());
    _sync((api) => api.put('/api/flashcards/${card.id}', flashcardToApi(card)));
    notifyListeners();
  }

  /// Cards that are due for review right now.
  int get dueFlashcardCount {
    final now = DateTime.now();
    return _cards.where((c) => c.isDue(now)).length;
  }

  void removeFlashcard(String id) {
    _cards.removeWhere((c) => c.id == id);
    _sync((api) => api.delete('/api/flashcards/$id'));
    notifyListeners();
  }

  // ───────────── Student: practice & test history ─────────────

  final List<QuizAttempt> _attempts = [];

  /// Most recent first.
  List<QuizAttempt> get attempts => List.unmodifiable(_attempts);

  void recordAttempt(QuizAttempt attempt) {
    _attempts.insert(0, attempt);
    _sync(
      (api) => api.put('/api/attempts/${attempt.id}', attemptToApi(attempt)),
    );
    notifyListeners();
  }

  int get averageScore => _attempts.isEmpty
      ? 0
      : (_attempts.fold<int>(0, (s, a) => s + a.percent) / _attempts.length)
            .round();

  /// Consecutive days (ending today) on which at least one attempt exists.
  int get streakDays {
    final days = {
      for (final a in _attempts)
        DateTime(a.date.year, a.date.month, a.date.day),
    };
    var d = DateTime.now();
    d = DateTime(d.year, d.month, d.day);
    var n = 0;
    while (days.contains(d)) {
      n++;
      d = d.subtract(const Duration(days: 1));
    }
    return n;
  }

  /// Per-topic accuracy (0–100) across all attempts, weakest first.
  List<MapEntry<String, int>> get topicAccuracy {
    final right = <String, int>{};
    final total = <String, int>{};
    for (final a in _attempts) {
      for (var i = 0; i < a.questions.length; i++) {
        final t = a.questions[i].topic;
        total[t] = (total[t] ?? 0) + 1;
        if (a.answers[i] == a.questions[i].correct) {
          right[t] = (right[t] ?? 0) + 1;
        }
      }
    }
    final out = [
      for (final t in total.keys)
        MapEntry(t, ((right[t] ?? 0) * 100 / total[t]!).round()),
    ]..sort((a, b) => a.value.compareTo(b.value));
    return out;
  }

  // ───────────── Student: saved AI quizzes ─────────────

  SavedQuizStore? _quizStore;
  final List<SavedQuiz> _savedQuizzes = [];

  /// Whether the plan has room for one more saved quiz.
  bool get canSaveMoreQuizzes =>
      _savedQuizzes.length < subscription.limits.maxSavedQuizzes;

  /// Newest first.
  List<SavedQuiz> get savedQuizzes => List.unmodifiable(_savedQuizzes);

  SavedQuiz? savedQuizById(String id) {
    for (final q in _savedQuizzes) {
      if (q.id == id) return q;
    }
    return null;
  }

  /// Connects persistence and restores quizzes saved in earlier sessions.
  Future<void> attachQuizStore(SavedQuizStore store) async {
    _quizStore = store;
    final loaded = await store.load();
    final known = {for (final q in _savedQuizzes) q.id};
    _savedQuizzes.addAll(loaded.where((q) => !known.contains(q.id)));
    _savedQuizzes.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    notifyListeners();
  }

  void _persistQuizzes() {
    // Signed-in accounts keep quizzes on the server instead.
    final store = _quizStore;
    if (store != null && !isRemote) store.save(_savedQuizzes);
  }

  void _syncQuiz(SavedQuiz q) =>
      _sync((api) => api.put('/api/quizzes/${q.id}', q.toJson()));

  /// Stores [quiz] (replacing an entry with the same id) and returns it.
  SavedQuiz saveQuiz(SavedQuiz quiz) {
    final i = _savedQuizzes.indexWhere((q) => q.id == quiz.id);
    if (i >= 0) {
      _savedQuizzes[i] = quiz;
    } else {
      _savedQuizzes.insert(0, quiz);
    }
    _persistQuizzes();
    _syncQuiz(quiz);
    notifyListeners();
    return quiz;
  }

  void deleteSavedQuiz(String id) {
    _savedQuizzes.removeWhere((q) => q.id == id);
    _persistQuizzes();
    _sync((api) => api.delete('/api/quizzes/$id'));
    notifyListeners();
  }

  /// Remembers the answers of a finished attempt on a saved quiz.
  void recordSavedQuizAttempt(String id, List<int?> answers) {
    final i = _savedQuizzes.indexWhere((q) => q.id == id);
    if (i < 0) return;
    final updated = _savedQuizzes[i] = _savedQuizzes[i].withAttempt(answers);
    _persistQuizzes();
    _syncQuiz(updated);
    notifyListeners();
  }

  // ───────────── Question sets (student) · papers & bank (teacher) ─────────────

  PaperStore? _paperStore;
  final List<QuestionSet> _questionSets = [];
  final List<QuestionPaper> _papers = [];
  final List<QuestionItem> _bank = [];

  /// A student's question sets, newest first.
  List<QuestionSet> get questionSets => List.unmodifiable(_questionSets);

  /// A teacher's question papers, newest first.
  List<QuestionPaper> get papers => List.unmodifiable(_papers);

  /// A teacher's question bank, newest first.
  List<QuestionItem> get bank => List.unmodifiable(_bank);

  QuestionSet? questionSetById(String id) {
    for (final s in _questionSets) {
      if (s.id == id) return s;
    }
    return null;
  }

  QuestionPaper? paperById(String id) {
    for (final p in _papers) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// Connects offline persistence and restores what earlier sessions saved.
  Future<void> attachPaperStore(PaperStore store) async {
    _paperStore = store;
    void merge<T>(List<T> into, List<T> loaded, String Function(T) id) {
      final known = {for (final e in into) id(e)};
      into.addAll(loaded.where((e) => !known.contains(id(e))));
    }

    merge(_questionSets, [
      for (final j in await store.load(PaperStore.sets)) QuestionSet.fromJson(j),
    ], (s) => s.id);
    merge(_papers, [
      for (final j in await store.load(PaperStore.papers))
        QuestionPaper.fromJson(j),
    ], (p) => p.id);
    merge(_bank, [
      for (final j in await store.load(PaperStore.bank)) QuestionItem.fromJson(j),
    ], (q) => q.id);
    _questionSets.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    _papers.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    notifyListeners();
  }

  void _persistPapers(String key) {
    final store = _paperStore;
    if (store == null || isRemote) return;
    store.save(key, switch (key) {
      PaperStore.sets => [for (final s in _questionSets) s.toJson()],
      PaperStore.papers => [for (final p in _papers) p.toJson()],
      _ => [for (final q in _bank) q.toJson()],
    });
  }

  static void _upsert<T>(List<T> list, T item, bool Function(T) same) {
    final i = list.indexWhere(same);
    if (i >= 0) {
      list[i] = item;
    } else {
      list.insert(0, item);
    }
  }

  /// Stores [set] (replacing one with the same id) and returns it.
  QuestionSet saveQuestionSet(QuestionSet set) {
    _upsert(_questionSets, set, (s) => s.id == set.id);
    _persistPapers(PaperStore.sets);
    _sync((api) => api.put('/api/qsets/${set.id}', set.toJson()));
    notifyListeners();
    return set;
  }

  void deleteQuestionSet(String id) {
    _questionSets.removeWhere((s) => s.id == id);
    _persistPapers(PaperStore.sets);
    _sync((api) => api.delete('/api/qsets/$id'));
    notifyListeners();
  }

  QuestionPaper savePaper(QuestionPaper paper) {
    _upsert(_papers, paper, (p) => p.id == paper.id);
    _persistPapers(PaperStore.papers);
    _sync((api) => api.put('/api/papers/${paper.id}', paper.toJson()));
    notifyListeners();
    return paper;
  }

  void deletePaper(String id) {
    _papers.removeWhere((p) => p.id == id);
    _persistPapers(PaperStore.papers);
    _sync((api) => api.delete('/api/papers/$id'));
    notifyListeners();
  }

  /// Adds or updates bank questions (each keeps its id).
  void saveToBank(Iterable<QuestionItem> items) {
    final list = items.toList();
    if (list.isEmpty) return;
    for (final q in list) {
      _upsert(_bank, q, (b) => b.id == q.id);
      _sync((api) => api.put('/api/bank/${q.id}', q.toBankJson()));
    }
    _persistPapers(PaperStore.bank);
    notifyListeners();
  }

  void deleteFromBank(Iterable<String> ids) {
    final set = ids.toSet();
    if (set.isEmpty) return;
    _bank.removeWhere((q) => set.contains(q.id));
    for (final id in set) {
      _sync((api) => api.delete('/api/bank/$id'));
    }
    _persistPapers(PaperStore.bank);
    notifyListeners();
  }

  // ───────────── Teacher: classes ─────────────

  final List<ClassRoom> _classes = [];
  List<ClassRoom> get classes => List.unmodifiable(_classes);

  ClassRoom? classById(String? id) {
    for (final c in _classes) {
      if (c.id == id) return c;
    }
    return null;
  }

  void _syncClass(ClassRoom c) => _sync((api) async {
    final out = await api.put('/api/classes/${c.id}', classToApi(c));
    _adoptJoinCode(c.id, out['joinCode'] as String?);
  });

  void _adoptJoinCode(String classId, String? code) {
    final i = _classes.indexWhere((c) => c.id == classId);
    if (code == null || i < 0 || _classes[i].joinCode == code) return;
    _classes[i] = _classes[i].copyWith(joinCode: code);
    notifyListeners();
  }

  ClassRoom addClass({
    required String name,
    required String subject,
    required String section,
    required String room,
    required String schedule,
  }) {
    final c = ClassRoom(
      id: newId('c'),
      name: name,
      subject: subject,
      section: section,
      room: room,
      schedule: schedule,
    );
    _classes.add(c);
    _syncClass(c);
    notifyListeners();
    return c;
  }

  void addStudentToClass(String classId, String studentName) {
    final i = _classes.indexWhere((c) => c.id == classId);
    if (i < 0) return;
    final c = _classes[i];
    final updated = _classes[i] = c.copyWith(
      students: [
        ...c.students,
        ClassStudent(id: newId('s'), name: studentName, average: 0),
      ],
    );
    _syncClass(updated);
    notifyListeners();
  }

  void removeClass(String id) {
    _classes.removeWhere((c) => c.id == id);
    _sync((api) => api.delete('/api/classes/$id'));
    notifyListeners();
  }

  int get totalStudents =>
      _classes.fold<int>(0, (s, c) => s + c.students.length);

  // ───────────── Profile picture ─────────────

  Uint8List? _avatar;
  ImageProvider? _avatarImage;
  final Map<String, Future<Uint8List?>> _avatarCache = {};

  /// The signed-in user's picture, or null when they haven't set one.
  Uint8List? get avatar => _avatar;
  ImageProvider? get avatarImage => _avatarImage;

  /// Bumped on every change, so a download that started earlier can tell it is stale.
  int _avatarGen = 0;
  bool _avatarLoading = false;

  /// The saved picture is being downloaded (sign-in / launch); initials show meanwhile.
  bool get avatarLoading => _avatarLoading;

  void _setAvatar(Uint8List? bytes) {
    _avatarGen++;
    _avatarLoading = false;
    _avatar = bytes;
    _avatarImage = bytes == null ? null : MemoryImage(bytes);
  }

  /// Downloads the saved picture in the background: opening the app never waits
  /// on it. Network failures are retried; any other failure leaves the initials.
  void _loadOwnAvatar(ApiClient api, bool has) {
    if (!has) return;
    final gen = _avatarGen;
    _avatarLoading = true;
    unawaited(() async {
      try {
        for (var attempt = 0; ; attempt++) {
          try {
            final bytes = await api.getBytes('/api/me/avatar');
            if (gen == _avatarGen) {
              _setAvatar(bytes);
              notifyListeners();
            }
            return;
          } on ApiException catch (e) {
            final retry =
                e.network && attempt < 3 && gen == _avatarGen && api.hasSession;
            if (!retry) return;
            await Future<void>.delayed(Duration(seconds: 1 << attempt));
          }
        }
      } finally {
        if (gen == _avatarGen) {
          _avatarLoading = false;
          notifyListeners();
        }
      }
    }());
  }

  /// Saves [png] (already prepared by `prepareAvatar`) as the profile picture.
  /// With a server account it is uploaded first, so a failure leaves the old one.
  Future<void> setAvatar(Uint8List png) async {
    final api = _api;
    if (api != null && api.hasSession) {
      await api.putBytes('/api/me/avatar', png);
    }
    _setAvatar(png);
    notifyListeners();
  }

  Future<void> removeAvatar() async {
    final api = _api;
    if (api != null && api.hasSession) await api.delete('/api/me/avatar');
    _setAvatar(null);
    notifyListeners();
  }

  /// Another person's picture (a classmate or teacher). Cached per version so
  /// scrolling a roster doesn't refetch; null when they have none.
  Future<Uint8List?> userAvatar(String userId, DateTime? version) {
    final api = _api;
    if (version == null || api == null || !api.hasSession) {
      return Future<Uint8List?>.value(null);
    }
    return _avatarCache.putIfAbsent(
      '$userId@${version.millisecondsSinceEpoch}',
      () async {
        try {
          return await api.getBytes('/api/avatars/$userId');
        } on ApiException {
          return null;
        }
      },
    );
  }

  // ───────────── Class enrolment & account security (server accounts) ─────────────
  //
  // These act on the server directly and throw [ApiException] so the screen
  // can show the reason (wrong code, wrong password, …).

  final List<Enrollment> _enrollments = [];

  /// Classes the signed-in student has joined with a code.
  List<Enrollment> get enrollments => List.unmodifiable(_enrollments);

  ApiClient get _session {
    final api = _api;
    if (api == null || !api.hasSession) {
      throw ApiException(
        'This needs a StudyBuddy account. Sign in to continue.',
        code: 'no_session',
      );
    }
    return api;
  }

  /// Student: joins a class by its code.
  Future<Enrollment> joinClass(String code) async {
    final out = await _session.post('/api/enrollments', {'code': code});
    final e = enrollmentFromApi(out);
    _enrollments.removeWhere((x) => x.code == e.code);
    _enrollments.insert(0, e);
    notifyListeners();
    return e;
  }

  /// Student: leaves a joined class.
  Future<void> leaveClass(String code) async {
    await _session.delete('/api/enrollments/$code');
    _enrollments.removeWhere((x) => x.code == code);
    notifyListeners();
  }

  final Map<String, List<ClassMember>> _members = {};

  /// Last loaded [classMembers] of [classId]; null until they have been fetched.
  List<ClassMember>? cachedMembers(String classId) => _members[classId];

  /// Teacher: student accounts enrolled in [classId].
  Future<List<ClassMember>> classMembers(String classId) async {
    await _queue; // the class must have reached the server first
    final out = await _session.get('/api/classes/$classId/members');
    final members = parseAll(out['items'], memberFromApi);
    _members[classId] = members;
    notifyListeners();
    return members;
  }

  Future<void> removeClassMember(String classId, String studentId) async {
    await _session.delete('/api/classes/$classId/members/$studentId');
    final cached = _members[classId];
    if (cached != null) {
      _members[classId] = [
        for (final m in cached)
          if (m.id != studentId) m,
      ];
      notifyListeners();
    }
  }

  /// Teacher: replaces the join code. The old one stops working at once.
  Future<String> regenerateClassCode(String classId) async {
    await _queue;
    final out = await _session.post('/api/classes/$classId/regenerate-code');
    final code = out['joinCode']! as String;
    _adoptJoinCode(classId, code);
    return code;
  }

  /// Devices signed in to this account.
  Future<List<DeviceSession>> deviceSessions() async {
    final out = await _session.get('/api/me/sessions');
    return parseAll(out['items'], sessionFromApi);
  }

  Future<void> signOutDevice(String sessionId) async {
    await _session.delete('/api/me/sessions/$sessionId');
  }

  Future<void> signOutOtherDevices() async {
    await _session.post('/api/me/sessions/revoke-others');
  }

  /// Changes the password; every other device is signed out.
  Future<void> changePassword(String current, String next) async {
    await _session.post('/api/me/password', {
      'currentPassword': current,
      'newPassword': next,
    });
  }

  /// Sends a message to the StudyBuddy team (`POST /api/feedback`). Throws
  /// [ApiException] with the server's reason (invalid text, rate limit).
  Future<void> sendFeedback({
    required String category,
    required String message,
    String? appVersion,
    String? platform,
  }) async {
    await _session.post('/api/feedback', {
      'category': category,
      'message': message,
      'appVersion': ?appVersion,
      'platform': ?platform,
    });
  }

  /// Permanently deletes the account and all of its data.
  /// [proof] is the password, or for Google-only accounts (no password) the
  /// account email typed back.
  Future<void> deleteAccount(String proof) async {
    final api = _session;
    final passwordless = _user?.hasPassword == false;
    await api.delete(
      '/api/me',
      body: passwordless ? {'confirmEmail': proof.trim()} : {'password': proof},
    );
    _user = null;
    _clearUserData();
    subscription.reset();
    _syncError = null;
    await api.clearSession();
    notifyListeners();
  }

  // ───────────── Teacher: lesson plans ─────────────

  final List<LessonPlan> _lessons = [];
  List<LessonPlan> get lessons => List.unmodifiable(_lessons);

  void addLesson(LessonPlan plan) {
    _lessons.insert(0, plan);
    _sync((api) => api.put('/api/lessons/${plan.id}', lessonToApi(plan)));
    notifyListeners();
  }

  void removeLesson(String id) {
    _lessons.removeWhere((l) => l.id == id);
    _sync((api) => api.delete('/api/lessons/$id'));
    notifyListeners();
  }

  LessonPlan? lessonById(String? id) {
    for (final l in _lessons) {
      if (l.id == id) return l;
    }
    return null;
  }

  /// Replaces the lesson that has the same id as [plan].
  void updateLesson(LessonPlan plan) {
    final i = _lessons.indexWhere((l) => l.id == plan.id);
    if (i < 0) return;
    _lessons[i] = plan;
    _sync((api) => api.put('/api/lessons/${plan.id}', lessonToApi(plan)));
    notifyListeners();
  }

  // ───────────── Teacher: exams ─────────────

  final List<Exam> _exams = [];
  List<Exam> get exams => List.unmodifiable(_exams);

  Exam? examById(String? id) {
    for (final e in _exams) {
      if (e.id == id) return e;
    }
    return null;
  }

  void addExam(Exam exam) {
    _exams.insert(0, exam);
    _sync((api) => api.put('/api/exams/${exam.id}', examToApi(exam)));
    notifyListeners();
  }

  void updateExam(Exam exam) {
    final i = _exams.indexWhere((e) => e.id == exam.id);
    if (i < 0) return;
    _exams[i] = exam;
    _sync((api) => api.put('/api/exams/${exam.id}', examToApi(exam)));
    notifyListeners();
  }

  void removeExam(String id) {
    _exams.removeWhere((e) => e.id == id);
    _sync((api) => api.delete('/api/exams/$id'));
    notifyListeners();
  }

  // ───────────── Assigned tests (teacher → class → student) ─────────────

  final List<Assignment> _assignments = [];

  /// Student: tests the teachers of their classes handed out, open ones first.
  List<Assignment> get assignments => List.unmodifiable(_assignments);

  /// Student: assigned tests still open and not yet submitted.
  List<Assignment> get pendingAssignments =>
      _assignments.where((a) => a.pending).toList();

  @visibleForTesting
  void setAssignments(List<Assignment> items) {
    _assignments
      ..clear()
      ..addAll(items);
    notifyListeners();
  }

  /// Student: reloads assigned tests (new ones, deadlines, results).
  Future<void> refreshAssignments() async {
    final api = _api;
    if (api == null || !api.hasSession || role != UserRole.student) return;
    try {
      final out = await api.get('/api/assignments');
      _assignments
        ..clear()
        ..addAll(parseAll(out['items'], assignmentFromApi));
      notifyListeners();
    } on ApiException {
      // Offline: keep what we have.
    }
  }

  /// Student: the questions of an assigned test (no answer key until allowed).
  Future<AssignmentPaper> assignmentPaper(String ref) async {
    final out = await _session.get('/api/assignments/$ref');
    return assignmentPaperFromApi(out);
  }

  /// Student: hands in an assigned test. The server grades it, once.
  Future<AssignmentResult> submitAssignment(
    String ref,
    List<int?> answers,
    int durationSeconds,
  ) async {
    final out = await _session.post('/api/assignments/$ref/submit', {
      'answers': answers,
      'durationSeconds': durationSeconds,
    });
    final result = submissionResultFromApi(out);
    final i = _assignments.indexWhere((a) => a.ref == ref);
    if (i >= 0) {
      _assignments[i] = _assignments[i].copyWith(result: result);
      _assignments.sort(_byUrgency);
      notifyListeners();
    }
    return result;
  }

  static int _byUrgency(Assignment a, Assignment b) {
    if (a.submitted != b.submitted) return a.submitted ? 1 : -1;
    final ad = a.dueAt, bd = b.dueAt;
    if (ad != null && bd != null) return ad.compareTo(bd);
    if (ad != null) return -1;
    if (bd != null) return 1;
    return 0;
  }

  /// Teacher: pulls the results students submitted in the app into each exam.
  Future<void> refreshExamSubmissions() async {
    final api = _api;
    if (api == null || !api.hasSession || role != UserRole.teacher) return;
    try {
      final out = await api.get('/api/submissions');
      _mergeOnlineSubmissions(onlineSubmissionsFromApi(out['items']));
      notifyListeners();
    } on ApiException {
      // Offline: keep what we have.
    }
  }

  void _mergeOnlineSubmissions(Map<String, List<Submission>> byExam) {
    for (var i = 0; i < _exams.length; i++) {
      final e = _exams[i];
      final scanned = e.submissions.where((s) => !s.online);
      final online = byExam[e.id] ?? const <Submission>[];
      if (online.isEmpty && scanned.length == e.submissions.length) continue;
      _exams[i] = e.copyWith(submissions: [...scanned, ...online]);
    }
  }

  /// Exams that have scanned papers still waiting on the teacher.
  List<Exam> get examsAwaitingReview => _exams
      .where(
        (e) =>
            e.status != ExamStatus.published &&
            e.submissions.any((s) => s.needsReview),
      )
      .toList();

  /// Builds exam questions from the offline bank.
  static List<ExamQuestion> examQuestionsFrom(
    List<McqQuestion> qs, {
    int marks = 1,
  }) {
    return [
      for (var i = 0; i < qs.length; i++)
        ExamQuestion(
          id: 'eq${DateTime.now().microsecondsSinceEpoch}_$i',
          topic: qs[i].topic,
          text: qs[i].text,
          options: qs[i].options,
          correct: qs[i].correct,
          marks: marks,
        ),
    ];
  }

  // ───────────── Student: Study Calendar & Schedule ─────────────

  final List<StudySession> _sessions = [];
  List<StudySession> get sessions => List.unmodifiable(_sessions);

  void addSession(StudySession session) {
    _sessions.add(session);
    _sync((api) => api.put('/api/schedule/${session.id}', scheduleToApi(session)));
    notifyListeners();
  }

  void updateSession(StudySession session) {
    final idx = _sessions.indexWhere((s) => s.id == session.id);
    if (idx >= 0) {
      _sessions[idx] = session;
    } else {
      _sessions.add(session);
    }
    _sync((api) => api.put('/api/schedule/${session.id}', scheduleToApi(session)));
    notifyListeners();
  }

  void deleteSession(String id) {
    _sessions.removeWhere((s) => s.id == id);
    _sync((api) => api.delete('/api/schedule/$id'));
    notifyListeners();
  }

  void setOccurrenceStatus(String sessionId, String occurrenceDate, OccurrenceStatus status) {
    final idx = _sessions.indexWhere((s) => s.id == sessionId);
    if (idx < 0) return;
    final s = _sessions[idx];
    final nextOverrides = Map<String, SessionOverride>.from(s.overrides);
    final existing = nextOverrides[occurrenceDate];
    nextOverrides[occurrenceDate] = SessionOverride(
      status: status,
      date: existing?.date,
      time: existing?.time,
      durationMinutes: existing?.durationMinutes,
      cancelled: existing?.cancelled,
      at: status == OccurrenceStatus.completed ? DateTime.now() : existing?.at,
    );
    final updated = s.copyWith(overrides: nextOverrides);
    _sessions[idx] = updated;
    _sync((api) => api.put('/api/schedule/${s.id}', scheduleToApi(updated)));
    notifyListeners();
  }

  void rescheduleOccurrence(String sessionId, String originalDate, String newDate, String newTime) {
    final idx = _sessions.indexWhere((s) => s.id == sessionId);
    if (idx < 0) return;
    final s = _sessions[idx];
    final nextOverrides = Map<String, SessionOverride>.from(s.overrides);
    final existing = nextOverrides[originalDate];
    nextOverrides[originalDate] = SessionOverride(
      status: existing?.status,
      date: newDate,
      time: newTime,
      durationMinutes: existing?.durationMinutes,
      cancelled: existing?.cancelled,
      at: existing?.at,
    );
    final updated = s.copyWith(overrides: nextOverrides);
    _sessions[idx] = updated;
    _sync((api) => api.put('/api/schedule/${s.id}', scheduleToApi(updated)));
    notifyListeners();
  }

  void cancelOccurrence(String sessionId, String originalDate) {
    final idx = _sessions.indexWhere((s) => s.id == sessionId);
    if (idx < 0) return;
    final s = _sessions[idx];
    final nextOverrides = Map<String, SessionOverride>.from(s.overrides);
    final existing = nextOverrides[originalDate];
    nextOverrides[originalDate] = SessionOverride(
      status: existing?.status,
      date: existing?.date,
      time: existing?.time,
      durationMinutes: existing?.durationMinutes,
      cancelled: true,
      at: existing?.at,
    );
    final updated = s.copyWith(overrides: nextOverrides);
    _sessions[idx] = updated;
    _sync((api) => api.put('/api/schedule/${s.id}', scheduleToApi(updated)));
    notifyListeners();
  }

  List<SessionOccurrence> occurrencesForRange(DateTime from, DateTime to, {DateTime? now}) {
    final out = <SessionOccurrence>[];
    for (final s in _sessions) {
      out.addAll(s.occurrencesBetween(from, to, now: now));
    }
    out.sort((a, b) => a.startDateTime.compareTo(b.startDateTime));
    return out;
  }

  List<SessionOccurrence> occurrencesForDay(DateTime day, {DateTime? now}) {
    final start = DateTime(day.year, day.month, day.day);
    final end = DateTime(day.year, day.month, day.day, 23, 59, 59);
    return occurrencesForRange(start, end, now: now);
  }

  // ───────────── Seed data ─────────────

  void _seed() {
    final now = DateTime.now();
    DateTime ago(int days) => now.subtract(Duration(days: days));

    _user = null;

    _notifications.addAll([
      AppNotification(
        id: 'n1',
        title: 'Weekly goal almost there',
        body: 'You are 2 practice sets away from your weekly target.',
        time: now.subtract(const Duration(hours: 2)),
      ),
      AppNotification(
        id: 'n2',
        title: 'Papers scanned',
        body: '32 of 35 Midterm 1 papers were graded. 3 need your review.',
        time: now.subtract(const Duration(hours: 5)),
      ),
      AppNotification(
        id: 'n3',
        title: 'New: flashcards from chat',
        body: 'Tap "Make Flashcards" in any study chat to save key ideas.',
        time: ago(1),
        read: true,
      ),
    ]);

    // Student library
    _docs.addAll([
      LibraryDoc(
        id: 'd1',
        title: 'Physics 101 — Waves & Optics',
        subject: 'Physics',
        pages: 128,
        kind: DocKind.pdf,
        addedAt: ago(2),
        summary:
            'Wave motion, superposition, interference, diffraction and the '
            'basics of geometric optics.',
        topics: const ['Waves', 'Interference', 'Diffraction', 'Optics'],
      ),
      LibraryDoc(
        id: 'd2',
        title: 'Calculus II — Integration Notes',
        subject: 'Mathematics',
        pages: 64,
        kind: DocKind.note,
        addedAt: ago(6),
        summary:
            'Techniques of integration: substitution, parts, partial '
            'fractions and improper integrals.',
        topics: const ['Integration', 'Substitution', 'Series'],
      ),
      LibraryDoc(
        id: 'd3',
        title: 'Cell Biology — Lecture Slides',
        subject: 'Biology',
        pages: 42,
        kind: DocKind.pdf,
        addedAt: ago(11),
        summary:
            'Cell structure, membrane transport, respiration and the cell '
            'cycle.',
        topics: const ['Cells', 'Mitochondria', 'Mitosis'],
      ),
    ]);

    _cards.addAll(const [
      Flashcard(
        id: 'f1',
        front: 'What does the principle of superposition state?',
        back:
            'When two waves overlap, the resulting displacement is the sum '
            'of the individual displacements at each point.',
        source: 'Physics 101 · Ch. 4',
      ),
      Flashcard(
        id: 'f2',
        front: 'Wave speed equation',
        back: 'v = f λ — speed equals frequency times wavelength.',
        source: 'Physics 101 · Ch. 4',
      ),
      Flashcard(
        id: 'f3',
        front: 'Which organelle produces most of the cell’s ATP?',
        back: 'The mitochondrion, through aerobic respiration.',
        source: 'Cell Biology · Slide 12',
        mastered: true,
      ),
      Flashcard(
        id: 'f4',
        front: 'Integration by parts formula',
        back: '∫ u dv = u v − ∫ v du',
        source: 'Calculus II · p. 21',
      ),
    ]);

    // Student history (a few days of practice so streak / topics have data)
    McqQuestion q(String id) => QuestionBank.all.firstWhere((e) => e.id == id);
    _attempts.addAll([
      QuizAttempt(
        id: 'a3',
        title: 'Waves Practice',
        kind: AttemptKind.practice,
        date: now.subtract(const Duration(hours: 3)),
        questions: [q('p1'), q('p2'), q('p3'), q('p4')],
        answers: const [0, 2, 0, 1],
        durationSeconds: 210,
      ),
      QuizAttempt(
        id: 'a2',
        title: 'Algebra Quick Quiz',
        kind: AttemptKind.practice,
        date: ago(1),
        questions: [q('m1'), q('m2'), q('m3'), q('m5')],
        answers: const [1, 1, 2, 2],
        durationSeconds: 180,
      ),
      QuizAttempt(
        id: 'a1',
        title: 'Cells Mock Test',
        kind: AttemptKind.test,
        date: ago(2),
        questions: [q('b1'), q('b2'), q('b4'), q('b5')],
        answers: const [2, 1, 2, 1],
        durationSeconds: 600,
      ),
    ]);

    // Teacher classes. Marks come from graded papers, never from the roster.
    List<ClassStudent> roster(String prefix, List<String> names) => [
      for (var i = 0; i < names.length; i++)
        ClassStudent(id: '$prefix$i', name: names[i]),
    ];

    final physicsA = ClassRoom(
      id: 'c1',
      name: 'Physics 101',
      subject: 'Physics',
      section: 'Section A',
      room: 'Room 204',
      schedule: 'Mon · Wed · Fri  09:00',
      students: roster('s1_', const [
        'Jane Doe',
        'Alex Smith',
        'Claire Vance',
        'David Miller',
        'Priya Nair',
        'Omar Haddad',
        'Sofia Rossi',
        'Liam Chen',
      ]),
    );
    final physicsB = ClassRoom(
      id: 'c2',
      name: 'Physics 101',
      subject: 'Physics',
      section: 'Section B',
      room: 'Room 206',
      schedule: 'Tue · Thu  11:00',
      students: roster('s2_', const [
        'Hannah Brooks',
        'Mateo Silva',
        'Yuki Tanaka',
        'Noah Williams',
        'Amara Okafor',
        'Ethan Park',
      ]),
    );
    final adv = ClassRoom(
      id: 'c3',
      name: 'Advanced Mechanics',
      subject: 'Physics',
      section: 'Honors',
      room: 'Lab 2',
      schedule: 'Wed · Fri  14:00',
      students: roster('s3_', const [
        'Isabella Moretti',
        'Kwame Mensah',
        'Zoe Lambert',
        'Rahul Verma',
      ]),
    );
    _classes.addAll([physicsA, physicsB, adv]);

    // Lesson plan
    _lessons.add(
      LessonPlan(
        id: 'l1',
        title: 'Introduction to Standing Waves',
        subject: 'Physics',
        grade: 'Grade 11',
        durationMinutes: 50,
        classId: 'c1',
        createdAt: ago(3),
        objectives: const [
          'Describe how standing waves form from superposition.',
          'Identify nodes and antinodes on a string.',
          'Relate harmonic number to wavelength and frequency.',
        ],
        sections: const [
          LessonSection(
            title: 'Hook · Guitar string demo',
            minutes: 8,
            body:
                'Pluck a string and ask what the pattern looks like when it '
                'vibrates. Capture predictions on the board.',
          ),
          LessonSection(
            title: 'Direct instruction',
            minutes: 15,
            body:
                'Superposition of two counter-propagating waves; nodes and '
                'antinodes; fundamental and higher harmonics.',
          ),
          LessonSection(
            title: 'Guided practice',
            minutes: 17,
            body:
                'Pairs sketch the first three harmonics and compute '
                'wavelengths for a 1.2 m string.',
          ),
          LessonSection(
            title: 'Exit ticket',
            minutes: 10,
            body:
                'Three questions checking nodes, antinodes and harmonic '
                'relationships.',
          ),
        ],
      ),
    );

    // Exams — one needing review with scanned papers, one draft
    final wavesQs = examQuestionsFrom([
      q('p1'),
      q('p2'),
      q('p3'),
      q('p4'),
      q('p5'),
      q('p6'),
      q('p7'),
      q('p8'),
      q('p2'),
      q('p1'),
    ]);
    final names = [
      for (final c in [physicsA]) ...c.students.map((s) => s.name),
      'Hannah Brooks',
      'Mateo Silva',
      'Yuki Tanaka',
      'Noah Williams',
    ];
    final subs = <Submission>[];
    for (var i = 0; i < names.length; i++) {
      final answers = <int?>[];
      final flagged = <int>{};
      for (var j = 0; j < wavesQs.length; j++) {
        final right = (i * 7 + j * 3) % 10 < (9 - i % 4);
        answers.add(right ? wavesQs[j].correct : (wavesQs[j].correct + 1) % 4);
        if ((i + j) % 11 == 0 && i % 3 == 0) flagged.add(j);
      }
      subs.add(
        Submission(
          id: 'sub$i',
          studentName: names[i],
          answers: answers,
          flagged: flagged,
        ),
      );
    }
    _exams.addAll([
      Exam(
        id: 'e1',
        title: 'Midterm 1: Acoustics & Waves',
        classId: 'c1',
        subject: 'Physics',
        questions: wavesQs,
        status: ExamStatus.grading,
        submissions: subs,
        createdAt: ago(5),
      ),
      Exam(
        id: 'e2',
        title: 'Kinematics Quiz',
        classId: 'c2',
        subject: 'Physics',
        questions: examQuestionsFrom(
          QuestionBank.pick(subject: 'Physics', count: 6, seed: 7),
        ),
        status: ExamStatus.draft,
        createdAt: ago(1),
      ),
    ]);

    String dateFmt(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    final todayStr = dateFmt(now);
    final yesterdayStr = dateFmt(now.subtract(const Duration(days: 1)));
    final tomorrowStr = dateFmt(now.add(const Duration(days: 1)));

    _sessions.addAll([
      StudySession(
        id: 'sch_seed_1',
        subject: 'Physics',
        title: 'Kinematics & Dynamics Practice',
        notes: 'Review Newton’s laws and solve 10 MCQs from chapter 3.',
        startDate: yesterdayStr,
        startTime: '10:00',
        durationMinutes: 60,
        repeat: RepeatRule.weekly,
        weekdays: [1, 3, 5],
        reminderMinutes: 15,
        overrides: {
          yesterdayStr: SessionOverride(
            status: OccurrenceStatus.completed,
            at: now.subtract(const Duration(days: 1)),
          ),
        },
        createdAt: ago(7),
      ),
      StudySession(
        id: 'sch_seed_2',
        subject: 'Maths',
        title: 'Calculus Derivatives Drill',
        notes: 'Chain rule, product rule, and implicit differentiation.',
        startDate: todayStr,
        startTime: '16:00',
        durationMinutes: 45,
        repeat: RepeatRule.daily,
        reminderMinutes: 15,
        createdAt: ago(3),
      ),
      StudySession(
        id: 'sch_seed_3',
        subject: 'Biology',
        title: 'Cellular Respiration Flashcards',
        notes: 'Review spaced repetition deck before test.',
        startDate: tomorrowStr,
        startTime: '14:30',
        durationMinutes: 30,
        repeat: RepeatRule.none,
        reminderMinutes: 10,
        createdAt: ago(1),
      ),
    ]);
  }
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
    : super(notifier: state);

  /// Rebuilds the caller whenever the state changes.
  static AppState of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'No AppScope found in context');
    return scope!.notifier!;
  }

  /// Reads the state without subscribing (use inside callbacks).
  static AppState read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'No AppScope found in context');
    return scope!.notifier!;
  }
}
