import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../../core/data/study_targets.dart';
import '../../core/data/subject_catalog.dart';
import '../../core/services/perf/render_budget.dart';
import '../../core/services/permissions/device_permissions.dart';
import '../../core/services/reminders/reminder_permission.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/ios_widgets.dart';
import '../../core/widgets/glass.dart';
import '../../core/widgets/permissions_art.dart';
import '../../models/models.dart';
import '../auth/auth_screens.dart';
import '../shared/permission_prompts.dart';
import '../student/subjects_screen.dart';

/// Everything collected while onboarding; turned into a [UserProfile] at the end.
class OnboardingData {
  UserRole role = UserRole.student;
  String name = '';
  String email = '';
  String level = 'Undergraduate';
  Set<String> subjects = {'Physics', 'Mathematics'};
  String goal = 'Exam preparation';
  int dailyGoalMinutes = StudyTarget.fallback;
  String institution = '';
  String department = '';
  bool camera = false;
  bool notifications = false;

  static final RegExp emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');

  /// "jane.doe@school.edu" → "Jane Doe"
  static String nameFromEmail(String email) {
    final local = email.split('@').first;
    final parts = local
        .split(RegExp(r'[._\-+]+'))
        .where((p) => p.isNotEmpty)
        .map((p) => p[0].toUpperCase() + p.substring(1))
        .toList();
    return parts.isEmpty ? 'Student' : parts.join(' ');
  }

  /// An account's own name, email and role, plus what was answered here.
  UserProfile applyTo(UserProfile account) => role == UserRole.teacher
      ? account.copyWith(
          affiliation: department.trim().isEmpty
              ? 'Faculty'
              : department.trim(),
          institution: institution.trim(),
          subjects: subjects.toList(),
        )
      : account.copyWith(
          affiliation: level,
          institution: institution.trim(),
          subjects: subjects.toList(),
          studyGoal: goal,
          dailyGoalMinutes: dailyGoalMinutes,
        );

  UserProfile toProfile() {
    final displayName = name.trim().isNotEmpty
        ? name.trim()
        : nameFromEmail(email);
    if (role == UserRole.teacher) {
      return UserProfile(
        name: displayName,
        email: email.trim(),
        role: role,
        affiliation: department.trim().isEmpty ? 'Faculty' : department.trim(),
        institution: institution.trim(),
        subjects: subjects.toList(),
      );
    }
    return UserProfile(
      name: displayName,
      email: email.trim(),
      role: role,
      affiliation: level,
      institution: institution.trim(),
      subjects: subjects.toList(),
      studyGoal: goal,
      dailyGoalMinutes: dailyGoalMinutes,
    );
  }
}

/// Last step of creating an account: saves the onboarding answers on it, opens
/// the session and queues the free-trial page ahead of the home screen.
///
/// [account] is the server's profile (null in the offline demo). An account
/// that already carries answers (Google found an existing one) is signed in
/// as it is, never overwritten.
void completeSignUp(
  BuildContext context,
  OnboardingData data, {
  UserProfile? account,
}) {
  final state = AppScope.read(context);
  final answered =
      account != null &&
      (account.affiliation.isNotEmpty ||
          account.subjects.isNotEmpty ||
          account.studyGoal.isNotEmpty);
  if (answered) {
    state.signIn(account, newAccount: true);
    return;
  }
  state.updateSettings(
    (s) => s.copyWith(
      cameraPermission: data.camera,
      notificationPermission: data.notifications,
      studyReminders: data.notifications,
      pushNotifications: data.notifications,
    ),
  );
  state.signIn(
    account == null ? data.toProfile() : data.applyTo(account),
    pushProfile: true,
    newAccount: true,
  );
  if (data.notifications) unawaited(askForReminders(state));
}

/// Hosts the onboarding screens in their own navigator so iOS push/back
/// gestures work. Finishing signs the user in through [AppState]; the root
/// gate then swaps this whole flow for the role-specific tab shell.
class OnboardingFlow extends StatefulWidget {
  /// Dev deep link: `splash` (default), `welcome`, `role`, `studies`, `auth` (sign in), `signup`,
  /// `forgot`, `verify`.
  final String initialStep;

  const OnboardingFlow({super.key, this.initialStep = 'splash'});

  @override
  State<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends State<OnboardingFlow> {
  final OnboardingData _data = OnboardingData();

  Widget _screenFor(String step) {
    switch (step) {
      case 'welcome':
        return WelcomeScreen(data: _data);
      case 'role':
        return RoleSelectionScreen(data: _data);
      case 'studies':
        return PersonalizationScreen(data: _data);
      case 'permissions':
        return PermissionsScreen(data: _data);
      case 'auth':
      case 'signin':
        return SignInScreen(data: _data);
      case 'signup':
        return SignUpScreen(data: _data);
      case 'forgot':
        return ForgotPasswordScreen(data: _data);
      case 'verify':
        return VerifyCodeScreen(data: _data, purpose: VerifyPurpose.signUp);
      default:
        return SplashScreen(
          onDone: (context) => Navigator.of(context).pushReplacement(
            PageRouteBuilder<void>(
              transitionDuration: RenderBudget.lite
                  ? Duration.zero
                  : const Duration(milliseconds: 350),
              pageBuilder: (_, _, _) => WelcomeScreen(data: _data),
              transitionsBuilder: (_, anim, _, child) =>
                  FadeTransition(opacity: anim, child: child),
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Navigator(
      onGenerateRoute: (_) => CupertinoPageRoute<void>(
        builder: (_) => _screenFor(widget.initialStep),
      ),
    );
  }
}

// ───────────────────────── Splash ─────────────────────────

/// Launch screen: the logo and the name only, for [duration], then [onDone].
class SplashScreen extends StatefulWidget {
  /// How long the splash stays up, counted from its first painted frame.
  static const duration = Duration(seconds: 5);

  final void Function(BuildContext context)? onDone;
  const SplashScreen({super.key, this.onDone});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  Timer? _timer;
  static const double _logo = 96;
  static const double _halo = 156;

  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  )..forward();

  Animation<double> _curve(double from, double to, Curve curve) =>
      CurvedAnimation(
        parent: _intro,
        curve: Interval(from, to, curve: curve),
      );

  late final Animation<double> _haloIn = _curve(0, 0.55, Curves.easeOutCubic);
  late final Animation<double> _logoIn = _curve(0.1, 0.65, Curves.easeOutBack);
  late final Animation<double> _logoFade = _curve(0.1, 0.5, Curves.easeOut);
  late final Animation<double> _sheen = _curve(0.5, 1, Curves.easeInOut);
  late final Animation<double> _nameIn = _curve(
    0.35,
    0.85,
    Curves.easeOutCubic,
  );

  @override
  void initState() {
    super.initState();
    // On the web the HTML boot screen has already played this intro.
    if (kIsWeb) _intro.value = 1;
    // Count the splash time from the first painted frame, not from build: on
    // slow devices the first frame can arrive after the old timer had already
    // fired, so the logo was never seen and the welcome page appeared at once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _timer = Timer(SplashScreen.duration, () {
        if (mounted) widget.onDone?.call(context);
      });
    });
  }

  bool _logoRequested = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Start decoding the logo at once, so the tile never shows up empty
    // (only its shadow) while the asset is still loading.
    if (!_logoRequested) {
      _logoRequested = true;
      precacheImage(const AssetImage(AppLogoWidget.asset), context);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _intro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: _halo,
              height: _halo,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // Glass plate the mark rests on.
                  FadeTransition(
                    opacity: _haloIn,
                    child: ScaleTransition(
                      scale: Tween<double>(begin: 0.7, end: 1).animate(_haloIn),
                      child: const GlassSurface(
                        radius: 46,
                        blur: 24,
                        child: SizedBox(width: _halo, height: _halo),
                      ),
                    ),
                  ),
                  FadeTransition(
                    opacity: _logoFade,
                    child: ScaleTransition(
                      scale: Tween<double>(begin: 0.6, end: 1).animate(_logoIn),
                      child: Stack(
                        children: [
                          const AppLogoWidget(size: _logo),
                          // One-time specular sweep across the tile.
                          Positioned.fill(
                            child: IgnorePointer(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(
                                  _logo * 0.235,
                                ),
                                child: AnimatedBuilder(
                                  animation: _sheen,
                                  builder: (_, _) => Transform.translate(
                                    offset: Offset(
                                      (_sheen.value * 2 - 1) * _logo * 1.1,
                                      0,
                                    ),
                                    child: Transform(
                                      transform: Matrix4.skewX(-0.35),
                                      child: FractionallySizedBox(
                                        widthFactor: 0.28,
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              colors: [
                                                const Color(0x00FFFFFF),
                                                const Color(0xFFFFFFFF)
                                                    .withValues(alpha: 0.38),
                                                const Color(0x00FFFFFF),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            FadeTransition(
              opacity: _nameIn,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.4),
                  end: Offset.zero,
                ).animate(_nameIn),
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: 'Study',
                        style: TextStyle(
                          fontWeight: FontWeight.w500,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      TextSpan(
                        text: 'Buddy',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: AppColors.primaryDark,
                        ),
                      ),
                    ],
                  ),
                  style: AppTypography.largeTitle.copyWith(
                    fontSize: 36,
                    letterSpacing: -1,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────── Welcome ─────────────────────────

class WelcomeScreen extends StatelessWidget {
  final OnboardingData data;
  const WelcomeScreen({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.xl,
              AppSpacing.xxl,
              AppSpacing.xl,
              AppSpacing.xl,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight:
                    constraints.maxHeight - AppSpacing.xxl - AppSpacing.xl,
              ),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppLogoWidget(size: 56),
                    const SizedBox(height: AppSpacing.xxl),
                    Text(
                      'Welcome to\nStudyBuddy',
                      style: AppTypography.largeTitle.copyWith(
                        fontSize: 38,
                        height: 1.1,
                        letterSpacing: -1,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      'An AI study companion for students and a grading studio for teachers.',
                      style: AppTypography.body.copyWith(
                        color: AppColors.textSecondary,
                        fontSize: 17,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xxl),
                    const _Feature(
                      icon: CupertinoIcons.doc_text_search,
                      title: 'Answers from your notes',
                      body: 'Ask questions and get citations back to your own material.',
                    ),
                    const _Feature(
                      icon: CupertinoIcons.function,
                      title: 'Worked solutions',
                      body: 'Step-by-step maths, then practice problems to match.',
                    ),
                    const _Feature(
                      icon: CupertinoIcons.printer,
                      title: 'Exams without the marking',
                      body: 'Build multi-set papers, print OMR sheets and review scans.',
                    ),
                    const Spacer(),
                    const SizedBox(height: AppSpacing.xl),
                    AppButton(
                      label: 'Get started',
                      onPressed: () =>
                          pushPage(context, RoleSelectionScreen(data: data)),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    AppButton(
                      label: 'I already have an account',
                      style: AppButtonStyle.plain,
                      onPressed: () =>
                          pushPage(context, SignInScreen(data: data)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Feature extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;

  const _Feature({required this.icon, required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.standard),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppIconBadge(icon: icon, size: 40),
          const SizedBox(width: AppSpacing.standard),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppTypography.headline),
                const SizedBox(height: 2),
                Text(body, style: AppTypography.bodySecondary),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── Role ─────────────────────────

class RoleSelectionScreen extends StatefulWidget {
  final OnboardingData data;
  const RoleSelectionScreen({super.key, required this.data});

  @override
  State<RoleSelectionScreen> createState() => _RoleSelectionScreenState();
}

class _RoleSelectionScreenState extends State<RoleSelectionScreen> {
  @override
  Widget build(BuildContext context) {
    final role = widget.data.role;
    return AppPage(
      title: 'Your role',
      previousPageTitle: 'Back',
      largeTitle: false,
      bottom: _StepBar(
        step: 1,
        onPressed: () =>
            pushPage(context, PersonalizationScreen(data: widget.data)),
      ),
      children: [
        const _StepProgress(step: 1),
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.xl),
          child: Text(
            'We tailor the tools to how you use StudyBuddy. You can switch later from your profile.',
            style: AppTypography.bodySecondary,
          ),
        ),
        _RoleCard(
          selected: role == UserRole.student,
          icon: CupertinoIcons.book_fill,
          title: "I'm a student",
          subtitle: 'Upload notes, chat with them, solve problems, practise MCQs and take mock tests.',
          onTap: () => setState(() => widget.data.role = UserRole.student),
        ),
        const SizedBox(height: AppSpacing.md),
        _RoleCard(
          selected: role == UserRole.teacher,
          icon: CupertinoIcons.person_2_fill,
          title: "I'm a teacher",
          subtitle: 'Plan lessons, generate multi-set exams, print OMR sheets and review graded scans.',
          onTap: () => setState(() => widget.data.role = UserRole.teacher),
        ),
      ],
    );
  }
}

class _RoleCard extends StatelessWidget {
  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _RoleCard({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: title,
      child: AppTap(
        onTap: onTap,
        pressedOpacity: 0.8,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.all(AppSpacing.standard),
          decoration: BoxDecoration(
            color: AppColors.glass,
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(
              color: selected ? AppColors.primary : AppColors.glassEdge,
              width: selected ? 2 : 1,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppIconBadge(icon: icon, size: 44),
              const SizedBox(width: AppSpacing.standard),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: AppTypography.headline),
                    const SizedBox(height: 4),
                    Text(subtitle, style: AppTypography.bodySecondary),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Icon(
                selected
                    ? CupertinoIcons.checkmark_circle_fill
                    : CupertinoIcons.circle,
                size: 24,
                color: selected ? AppColors.primary : AppColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────────────────── Shared onboarding chrome ─────────────────────────

/// Number of numbered onboarding steps (role, studies, permissions).
const _onboardingSteps = 3;

/// Thin segmented bar at the top of a step: filled up to and including [step].
class _StepProgress extends StatelessWidget {
  final int step;
  const _StepProgress({required this.step});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.standard),
      child: Semantics(
        label: 'Step $step of $_onboardingSteps',
        child: Row(
          children: [
            for (var i = 1; i <= _onboardingSteps; i++) ...[
              if (i > 1) const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  height: 4,
                  decoration: BoxDecoration(
                    color: i <= step ? AppColors.primary : AppColors.glassEdge,
                    borderRadius: BorderRadius.circular(AppRadius.full),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Compact "n of 3" pill with a mini progress bar, for a navigation bar.
class _StepChip extends StatelessWidget {
  final int step;
  const _StepChip({required this.step});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Step $step of $_onboardingSteps',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs + 2,
          ),
          decoration: BoxDecoration(
            color: AppColors.glassStrong,
            borderRadius: BorderRadius.circular(AppRadius.full),
            border: Border.all(color: AppColors.glassBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$step of $_onboardingSteps',
                style: AppTypography.caption.copyWith(
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              SizedBox(
                width: 28,
                height: 4,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.full),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: AppColors.glassEdge),
                      FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: step / _onboardingSteps,
                        child: const ColoredBox(color: AppColors.primary),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Round progress ring ("2/3") that sits beside the main button.
class _StepRing extends StatelessWidget {
  final int step;
  const _StepRing({required this.step});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Step $step of $_onboardingSteps',
      child: ExcludeSemantics(
        child: Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: AppColors.glassStrong,
            border: Border.all(color: AppColors.glassBorder),
          ),
          child: CustomPaint(
            painter: _RingPainter(
              progress: step / _onboardingSteps,
              track: AppColors.glassEdge,
            ),
            child: Center(
              child: Text(
                '$step/$_onboardingSteps',
                style: AppTypography.caption.copyWith(
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress;
  final Color track;
  const _RingPainter({required this.progress, required this.track});

  @override
  void paint(Canvas canvas, Size size) {
    const w = 4.0;
    final rect = (Offset.zero & size).deflate(w / 2 + 3);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, 6.2832, false, p..color = track);
    canvas.drawArc(
      rect,
      -1.5708,
      6.2832 * progress,
      false,
      p..color = AppColors.primary,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress || old.track != track;
}

/// Bottom bar of a step: a progress ring beside the main button.
class _StepBar extends StatelessWidget {
  final int step;
  final VoidCallback? onPressed;
  const _StepBar({required this.step, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _StepRing(step: step),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: AppButton(
            label: 'Continue',
            icon: CupertinoIcons.chevron_right,
            iconAfter: true,
            onPressed: onPressed,
          ),
        ),
      ],
    );
  }
}

/// Small upper-case label above a block that is not an [AppSection].
class _BlockLabel extends StatelessWidget {
  final String text;
  final String? trailing;
  const _BlockLabel(this.text, {this.trailing});

  @override
  Widget build(BuildContext context) {
    final style = AppTypography.caption.copyWith(
      letterSpacing: 0.4,
      fontWeight: FontWeight.w600,
    );
    return Padding(
      padding: const EdgeInsets.only(left: 4, right: 4, bottom: AppSpacing.sm),
      child: Row(
        children: [
          Expanded(child: Text(text.toUpperCase(), style: style)),
          if (trailing != null)
            Text(
              trailing!,
              style: style.copyWith(
                color: AppColors.primaryDark,
                letterSpacing: 0,
              ),
            ),
        ],
      ),
    );
  }
}

/// One single-choice row: tinted icon, title and a check that fills in.
class _ChoiceRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final bool selected;
  final VoidCallback onTap;

  const _ChoiceRow({
    required this.icon,
    required this.title,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: AppTap(
        onTap: onTap,
        pressedOpacity: 0.7,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.standard,
            vertical: AppSpacing.md,
          ),
          color: selected
              ? AppColors.primary.withValues(alpha: 0.09)
              : const Color(0x00000000),
          child: Row(
            children: [
              AppIconBadge(
                icon: icon,
                size: 32,
                color: selected ? AppColors.primary : AppColors.textSecondary,
                background: selected
                    ? AppColors.primary.withValues(alpha: 0.14)
                    : AppColors.inkSoft,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  title,
                  style: AppTypography.body.copyWith(
                    fontSize: 16,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? AppColors.primary : const Color(0x00000000),
                  border: Border.all(
                    color: selected
                        ? AppColors.primary
                        : AppColors.textMuted.withValues(alpha: 0.6),
                    width: 1.5,
                  ),
                ),
                child: selected
                    ? const Icon(
                        CupertinoIcons.checkmark_alt,
                        size: 15,
                        color: Color(0xFFFFFFFF),
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pill in the daily-target row.
class _TargetOption extends StatelessWidget {
  final int minutes;
  final bool selected;
  final VoidCallback onTap;

  const _TargetOption({
    required this.minutes,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: AppTap(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 44,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: selected ? AppColors.primary : AppColors.glassStrong,
            borderRadius: BorderRadius.circular(AppRadius.full),
            border: Border.all(
              color: selected ? AppColors.primary : AppColors.glassBorder,
            ),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              StudyTarget.label(minutes),
              style: AppTypography.bodySecondary.copyWith(
                fontWeight: FontWeight.w600,
                color: selected ? const Color(0xFFFFFFFF) : AppColors.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ───────────────────────── Personalisation ─────────────────────────

class PersonalizationScreen extends StatefulWidget {
  final OnboardingData data;
  const PersonalizationScreen({super.key, required this.data});

  @override
  State<PersonalizationScreen> createState() => _PersonalizationScreenState();
}

class _PersonalizationScreenState extends State<PersonalizationScreen> {
  static const _levels = [
    'High school',
    'Undergraduate',
    'Graduate',
  ];
  static const _levelIcons = {
    'High school': CupertinoIcons.book_fill,
    'Undergraduate': CupertinoIcons.building_2_fill,
    'Graduate': CupertinoIcons.rosette,
  };
  static const _goals = [
    'Exam preparation',
    'Daily revision',
    'Deep understanding',
  ];
  static const _goalIcons = {
    'Exam preparation': CupertinoIcons.scope,
    'Daily revision': CupertinoIcons.calendar,
    'Deep understanding': CupertinoIcons.lightbulb_fill,
  };
  /// The subjects most taught in international curricula (Cambridge IGCSE,
  /// O / A Level, IB, AP).
  static const _subjects = [
    'Mathematics',
    'Physics',
    'Chemistry',
    'Biology',
    'Computer Science',
    'English Language',
    'English Literature',
    'Economics',
    'Business Studies',
    'Accounting',
    'Geography',
    'History',
    'Psychology',
    'Sociology',
    'Art & Design',
  ];

  late final TextEditingController _institution = TextEditingController(
    text: widget.data.institution,
  );
  late final TextEditingController _department = TextEditingController(
    text: widget.data.department,
  );

  @override
  void initState() {
    super.initState();
    if (!_levels.contains(widget.data.level)) {
      widget.data.level = _levels[1];
    }
    if (!StudyTarget.options.contains(widget.data.dailyGoalMinutes)) {
      widget.data.dailyGoalMinutes = StudyTarget.fallback;
    }
  }

  @override
  void dispose() {
    _institution.dispose();
    _department.dispose();
    super.dispose();
  }

  bool get _isTeacher => widget.data.role == UserRole.teacher;

  Future<void> _addSubject() async {
    final data = widget.data;
    final raw = await showSubjectNameSheet(
      context,
      title: 'New subject',
      actionLabel: 'Add subject',
      validate: (s) =>
          SubjectCatalog.validate(s, [..._subjects, ...data.subjects]) ??
          (data.subjects.length >= SubjectCatalog.maxSubjects
              ? 'You can keep up to ${SubjectCatalog.maxSubjects} subjects.'
              : null),
    );
    if (raw == null || !mounted) return;
    setState(() => data.subjects.add(SubjectCatalog.canonical(raw)));
  }

  void _next() {
    widget.data
      ..institution = _institution.text.trim()
      ..department = _department.text.trim();
    pushPage(context, PermissionsScreen(data: widget.data));
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final picked = data.subjects.length;
    return AppPage(
      title: _isTeacher ? 'Your classroom' : 'Your studies',
      largeTitle: false,
      bottom: _StepBar(step: 2, onPressed: picked == 0 ? null : _next),
      children: [
        const _StepProgress(step: 2),
        Text(
          _isTeacher
              ? 'Used to set up your first classes and exam headers.'
              : 'We adjust question difficulty and explanation depth to your level.',
          style: AppTypography.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.xl),
        if (_isTeacher) ...[
          AppTextField(
            label: 'School or institution',
            placeholder: 'Enter your school or college name',
            controller: _institution,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: AppSpacing.standard),
          AppTextField(
            label: 'Department',
            placeholder: 'Enter your department (e.g. Science)',
            controller: _department,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
          ),
          const SizedBox(height: AppSpacing.xl),
        ] else ...[
          AppSection(
            header: 'Academic level',
            children: [
              for (final level in _levels)
                _ChoiceRow(
                  icon: _levelIcons[level]!,
                  title: level,
                  selected: data.level == level,
                  onTap: () => setState(() => data.level = level),
                ),
            ],
          ),
          AppSection(
            header: 'Main goal',
            children: [
              for (final goal in _goals)
                _ChoiceRow(
                  icon: _goalIcons[goal]!,
                  title: goal,
                  selected: data.goal == goal,
                  onTap: () => setState(() => data.goal = goal),
                ),
            ],
          ),
        ],
        _BlockLabel(
          _isTeacher ? 'Subjects you teach' : 'Focus subjects',
          trailing: picked == 0 ? null : '$picked selected',
        ),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final s in [
              ..._subjects,
              // Subjects typed in below stay on the list.
              for (final c in data.subjects)
                if (!_subjects.contains(c)) c,
            ])
              Semantics(
                button: true,
                selected: data.subjects.contains(s),
                child: AppChip(
                  label: s,
                  selected: data.subjects.contains(s),
                  onTap: () => setState(() {
                    if (!data.subjects.remove(s)) data.subjects.add(s);
                  }),
                ),
              ),
            AppChip(
              label: 'Add',
              icon: CupertinoIcons.plus_circle,
              onTap: _addSubject,
            ),
          ],
        ),
        if (picked == 0)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              'Pick at least one subject.',
              style: AppTypography.caption.copyWith(color: AppColors.error),
            ),
          ),
        if (!_isTeacher) ...[
          const SizedBox(height: AppSpacing.xl),
          const _BlockLabel('Daily study target'),
          GlassSurface(
            padding: const EdgeInsets.all(AppSpacing.standard),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    for (final m in StudyTarget.options) ...[
                      if (m != StudyTarget.options.first)
                        const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: _TargetOption(
                          minutes: m,
                          selected: data.dailyGoalMinutes == m,
                          onTap: () =>
                              setState(() => data.dailyGoalMinutes = m),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(
                        CupertinoIcons.clock,
                        size: 14,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${StudyTarget.weekly(data.dailyGoalMinutes)}. '
                        'You can change this any time in Profile.',
                        style: AppTypography.caption,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

// ───────────────────────── Permissions ─────────────────────────

class PermissionsScreen extends StatefulWidget {
  final OnboardingData data;
  const PermissionsScreen({super.key, required this.data});

  @override
  State<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionsScreenState extends State<PermissionsScreen> {
  /// The last onboarding question; the account is created next.
  void _next() => pushPage(context, SignUpScreen(data: widget.data));

  /// Turning a switch on shows the system prompt right away; it stays off
  /// (with an explanation) when the user refuses.
  bool _asking = false;

  Future<void> _toggle(DevicePermission permission, bool on) async {
    final data = widget.data;
    void apply(bool v) => setState(() {
      switch (permission) {
        case DevicePermission.camera:
          data.camera = v;
        case DevicePermission.notifications:
          data.notifications = v;
        case DevicePermission.microphone:
          // Asked the first time voice input is used, not during onboarding.
          break;
      }
    });
    if (!on) return apply(false);
    if (_asking) return;
    _asking = true;
    try {
      final granted = await askForPermission(context, permission);
      if (mounted) apply(granted);
    } finally {
      _asking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    return AppPage(
      title: 'Permissions',
      largeTitle: false,
      trailing: const _StepChip(step: 3),
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppButton(
            label: 'Continue',
            icon: CupertinoIcons.arrow_right,
            iconAfter: true,
            onPressed: _next,
          ),
          const SizedBox(height: AppSpacing.xs),
          AppButton(
            label: 'Skip for now',
            style: AppButtonStyle.plain,
            onPressed: () {
              data
                ..camera = false
                ..notifications = false;
              _next();
            },
          ),
        ],
      ),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.standard,
            AppSpacing.sm,
            AppSpacing.standard,
            0,
          ),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              Text(
                'StudyBuddy can scan paper notes and OMR sheets, and remind you when it is time to review.',
                style: AppTypography.bodySecondary,
              ),
              const SizedBox(height: AppSpacing.xl),
              AppSection(
                margin: const EdgeInsets.only(bottom: AppSpacing.md),
                children: [
                  AppSwitchRow(
                    icon: CupertinoIcons.camera_fill,
                    title: 'Camera',
                    subtitle: 'Scan notes, equations and OMR answer sheets.',
                    value: data.camera,
                    onChanged: (v) => _toggle(DevicePermission.camera, v),
                  ),
                  AppSwitchRow(
                    icon: CupertinoIcons.bell_fill,
                    iconColor: AppColors.warning,
                    title: 'Notifications',
                    subtitle: 'Spaced-repetition reminders and exam updates.',
                    value: data.notifications,
                    onChanged: (v) =>
                        _toggle(DevicePermission.notifications, v),
                  ),
                ],
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      CupertinoIcons.lock_fill,
                      size: 13,
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      'You can change these any time in Profile → Privacy.',
                      style: AppTypography.caption.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ]),
          ),
        ),
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.standard,
              vertical: AppSpacing.lg,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: PermissionsArt(width: 200),
                ),
                const SizedBox(height: AppSpacing.lg),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.standard,
                    vertical: AppSpacing.sm,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.glassStrong,
                    borderRadius: BorderRadius.circular(AppRadius.full),
                    border: Border.all(color: AppColors.glassBorder),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        CupertinoIcons.shield_fill,
                        size: 14,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Flexible(
                        child: Text(
                          'You’re in control • Used only when you scan or study',
                          textAlign: TextAlign.center,
                          style: AppTypography.caption.copyWith(
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
