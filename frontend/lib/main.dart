import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/cupertino.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/navigation/tab_scaffolds.dart';
import 'core/services/api/api_client.dart';
import 'core/services/api/auth_backend.dart';
import 'core/services/api/error_copy.dart';
import 'core/services/error_reporter.dart';
import 'core/services/perf/render_budget.dart';
import 'core/services/quiz/quiz_services.dart';
import 'core/services/reminders/reminder_scheduler.dart';
import 'core/services/quiz/saved_quiz_store.dart';
import 'core/services/papers/paper_store.dart';
import 'core/state/app_state.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/glass.dart';
import 'core/widgets/app_loader.dart';
import 'core/widgets/ios_widgets.dart' show showAppAlert;
import 'models/models.dart';
import 'screens/onboarding/onboarding_screens.dart';
import 'screens/shared/subscription_screens.dart';
import 'screens/student/scan_recovery_host.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final api = ApiClient();
  ErrorReporter.install(api);
  RenderBudget.watch();
  runApp(StudyBuddyApp(api: api));
}

class StudyBuddyApp extends StatefulWidget {
  /// Server connection. Without one (tests, previews) the app runs fully
  /// offline with demo accounts and seed data.
  final ApiClient? api;
  const StudyBuddyApp({super.key, this.api});

  @override
  State<StudyBuddyApp> createState() => _StudyBuddyAppState();
}

class _StudyBuddyAppState extends State<StudyBuddyApp>
    with WidgetsBindingObserver {
  static const _appearanceKey = 'appearance_v1';
  late final AppState _state;
  // AI always goes through the built-in model; the app has no custom-model UI.
  late final QuizServices _quizServices = QuizServices(
    api: widget.api,
    customAllowed: () => false,
  );
  late final ReminderScheduler _reminders = ReminderScheduler(_state);

  AppearanceMode _lastMode = AppearanceMode.system;

  static const _autoQuizKey = 'auto_practice_quiz_v1';
  bool _lastAutoQuiz = const AppSettings().autoPracticeQuiz;

  bool _wantsDark() => switch (_state.settings.appearance) {
    AppearanceMode.dark => true,
    AppearanceMode.light => false,
    AppearanceMode.system =>
      PlatformDispatcher.instance.platformBrightness == Brightness.dark,
  };

  @override
  void didChangePlatformBrightness() => _applyBrightness();

  /// Coming back to the app: pick up renewals, cancellations and refunds.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _state.signedIn) {
      unawaited(_state.subscription.refresh());
      unawaited(_reminders.refresh());
    }
  }

  void _onState() {
    final mode = _state.settings.appearance;
    if (mode != _lastMode) {
      _lastMode = mode;
      _saveAppearance(mode);
    }
    final autoQuiz = _state.settings.autoPracticeQuiz;
    if (autoQuiz != _lastAutoQuiz) {
      _lastAutoQuiz = autoQuiz;
      _saveAutoQuiz(autoQuiz);
    }
    _applyBrightness();
  }

  /// Colours are resolved through [AppColors.dark], so flipping it needs every
  /// widget to rebuild (including const subtrees) rather than only the theme
  /// consumers.
  void _applyBrightness() {
    final dark = _wantsDark();
    if (dark == AppColors.dark) return;
    AppColors.dark = dark;
    WidgetsBinding.instance.reassembleApplication();
  }

  Future<void> _restoreAppearance() async {
    if (Uri.base.queryParameters.containsKey('appearance')) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final name = prefs.getString(_appearanceKey);
      final mode = AppearanceMode.values.where((m) => m.name == name);
      if (mode.isEmpty || !mounted) return;
      _lastMode = mode.first;
      _state.updateSettings((s) => s.copyWith(appearance: mode.first));
    } catch (_) {
      // Storage unavailable: keep following the system setting.
    }
  }

  Future<void> _saveAppearance(AppearanceMode mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_appearanceKey, mode.name);
    } catch (_) {}
  }

  /// "Auto generate › Practice Quiz" is also kept on the account; this copy
  /// covers the launch before the account loads and the offline demo.
  Future<void> _restoreAutoQuiz() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool(_autoQuizKey);
      if (saved == null || !mounted) return;
      _lastAutoQuiz = saved;
      _state.restoreDeviceSettings((s) => s.copyWith(autoPracticeQuiz: saved));
    } catch (_) {}
  }

  Future<void> _saveAutoQuiz(bool on) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_autoQuizKey, on);
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    final api = widget.api;
    _state = AppState(
      api: api,
      auth: api == null ? null : RemoteAuthBackend(api),
    );
    WidgetsBinding.instance.addObserver(this);
    _state.addListener(_onState);
    _reminders.start();
    AppColors.dark = _wantsDark();
    _restoreAppearance();
    _restoreAutoQuiz();
    // Dev deep link for web: `/?step=main&role=teacher` skips onboarding.
    final params = Uri.base.queryParameters;
    if (api == null) {
      _state.attachQuizStore(PrefsSavedQuizStore());
      _state.attachPaperStore(PrefsPaperStore());
    } else if (params['step'] != 'main') {
      // Signed-in accounts keep their data on the server.
      _state.restoreSession();
    }
    final forced = AppearanceMode.values.where(
      (m) => m.name == params['appearance'],
    );
    if (forced.isNotEmpty) {
      _lastMode = forced.first;
      _state.updateSettings((s) => s.copyWith(appearance: forced.first));
      AppColors.dark = _wantsDark();
    }
    if (params['step'] == 'main') {
      _state.signIn(
        params['role'] == 'teacher'
            ? const UserProfile(
                name: 'Prof. Marcus Vance',
                email: 'marcus.vance@northfield.edu',
                role: UserRole.teacher,
                affiliation: 'Physics Dept',
                institution: 'Northfield Academy',
                subjects: ['Physics'],
              )
            : const UserProfile(
                name: 'Jane Doe',
                email: 'jane.doe@oxford.edu',
                role: UserRole.student,
                affiliation: 'Undergraduate · Year 2',
                institution: 'Oxford',
                subjects: ['Physics', 'Mathematics'],
                studyGoal: 'Exam preparation',
              ),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _state.removeListener(_onState);
    _reminders.dispose();
    _state.dispose();
    _quizServices.aiSettings.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: _state,
      child: QuizServicesScope(
        services: _quizServices,
        child: CupertinoApp(
          title: 'StudyBuddy',
          debugShowCheckedModeBanner: false,
          theme: appCupertinoTheme,
          builder: (context, child) {
            // On wide displays (web / desktop / tablet) keep the phone-style
            // column centred instead of stretching across the window.
            return ColoredBox(
              color: AppColors.dark
                  ? const Color(0xFF040806)
                  : const Color(0xFFE9EEF3),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 430),
                  child: AppBackdrop(
                    child: ClipRect(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Positioned.fill(
                            child: child ?? const SizedBox.shrink(),
                          ),
                          const _SyncBanner(),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
          home: const _RootGate(),
        ),
      ),
    );
  }
}

/// Opens on the launch splash (logo + name for [SplashScreen.duration]; a saved
/// session restores behind it), then shows onboarding until a user is signed
/// in, then the role's tab shell.
class _RootGate extends StatefulWidget {
  const _RootGate();

  @override
  State<_RootGate> createState() => _RootGateState();
}

class _RootGateState extends State<_RootGate> {
  /// Dev deep link (`/?step=…`); it skips the launch splash.
  static final String? _step = Uri.base.queryParameters['step'];

  bool _splash = _step == null;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: RenderBudget.lite
          ? Duration.zero
          : const Duration(milliseconds: 350),
      layoutBuilder: (current, previous) =>
          Stack(fit: StackFit.expand, children: [...previous, ?current]),
      child: _splash
          ? SplashScreen(
              key: const ValueKey('launch-splash'),
              onDone: (_) => setState(() => _splash = false),
            )
          : KeyedSubtree(
              key: const ValueKey('app'),
              child: _app(AppScope.of(context)),
            ),
    );
  }

  /// An admin suspended the account while it was signed in (or at launch):
  /// the user lands on Welcome, and this says why, once.
  void _announceSuspension(AppState state) {
    final notice = state.accountNotice;
    if (notice == null) return;
    state.clearAccountNotice();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showAppAlert(
        context,
        title: ErrorCopy.accountSuspendedTitle,
        message: notice,
      );
    });
  }

  Widget _app(AppState state) {
    final user = state.user;
    if (user == null && state.restoring) {
      return const AppLoadingScreen();
    }
    if (user == null) {
      _announceSuspension(state);
      // The splash already played at launch; after sign-out go straight to
      // the welcome page.
      return OnboardingFlow(
        key: const ValueKey('onboarding'),
        initialStep: _step ?? 'welcome',
      );
    }
    if (state.trialOfferPending) {
      // Brand-new account: onboarding → sign-up → free-trial page → home.
      final sub = state.subscription;
      if (!sub.loaded) return const AppLoadingScreen();
      if (sub.canStartTrial) {
        return const TrialOfferScreen(key: ValueKey('trial-offer'));
      }
      // Nothing to offer (the plan says no trial): go straight in.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => state.dismissTrialOffer(),
      );
    }
    return TrialEndedPromptHost(
      child: user.role == UserRole.teacher
          ? const TeacherMainTabScaffold(key: ValueKey('teacher-shell'))
          : const ScanRecoveryHost(
              child: StudentMainTabScaffold(key: ValueKey('student-shell')),
            ),
    );
  }
}

/// Thin notice shown when changes could not be saved to the server.
class _SyncBanner extends StatelessWidget {
  const _SyncBanner();

  @override
  Widget build(BuildContext context) {
    final message = AppScope.of(context).syncError;
    if (message == null) return const SizedBox.shrink();
    return Positioned(
      left: 12,
      right: 12,
      bottom: MediaQuery.paddingOf(context).bottom + 76,
      child: IgnorePointer(
        child: Semantics(
          liveRegion: true,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.error,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                'Changes not saved: $message',
                style: const TextStyle(
                  color: Color(0xFFFFFFFF),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
