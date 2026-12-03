import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' show Colors;
import 'package:flutter/services.dart';

import '../../core/services/api/api_client.dart';
import '../../core/services/auth/apple_auth.dart';
import '../../core/services/auth/google_auth.dart';
import '../../core/services/auth/google_web_button.dart';
import '../../core/services/perf/render_budget.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_loader.dart';
import '../../core/widgets/glass.dart';
import '../../core/widgets/ios_widgets.dart';
import '../../models/models.dart';
import '../onboarding/onboarding_screens.dart';
import '../shared/legal.dart';

// ───────────────────────── Shared building blocks ─────────────────────────

/// Tells the user why a request failed (no-op when the screen is gone).
Future<void> _showApiError(
  BuildContext context,
  ApiException e, {
  String title = 'Something went wrong',
}) {
  if (!context.mounted) return Future.value();
  return showAppAlert(context, title: title, message: e.message);
}

Route<void> _route(Widget page) => AppPageRoute<void>(builder: (_) => page);

/// Page chrome shared by every authorization screen: glass backdrop, an
/// icon tile, a large title, and a frosted form card with room for footer
/// links underneath. Scrolls when the keyboard is up.
class AuthScaffold extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final List<Widget> form;
  final List<Widget> footer;
  final bool showBack;

  const AuthScaffold({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.form,
    this.footer = const [],
    this.showBack = true,
  });

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      navigationBar: showBack
          ? CupertinoNavigationBar(
              backgroundColor: const Color(0x00000000),
              border: null,
              leading: glassLeading(context, null, true),
              automaticallyImplyLeading: false,
            )
          : null,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => FocusScope.of(context).unfocus(),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(
                AppSpacing.xl,
                showBack ? 52 : AppSpacing.xl,
                AppSpacing.xl,
                AppSpacing.xl,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight:
                      constraints.maxHeight -
                      (showBack ? 52 : AppSpacing.xl) -
                      AppSpacing.xl,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _AuthIconTile(icon: icon),
                    const SizedBox(height: AppSpacing.lg),
                    Text(
                      title,
                      style: AppTypography.largeTitle.copyWith(
                        fontSize: 32,
                        height: 1.1,
                        letterSpacing: -0.9,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      subtitle,
                      style: AppTypography.body.copyWith(
                        color: AppColors.textSecondary,
                        fontSize: 16,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    GlassSurface(
                      radius: AppRadius.sheet,
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: form,
                      ),
                    ),
                    if (footer.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.xl),
                      ...footer,
                    ],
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

class _AuthIconTile extends StatelessWidget {
  final IconData icon;
  const _AuthIconTile({required this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2CC067), AppColors.primaryDark],
        ),
        border: Border.all(color: const Color(0x66FFFFFF)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x4016A34A),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Icon(icon, size: 28, color: Colors.white),
    );
  }
}

/// Centred, tappable text link used under the form card.
class _AuthLink extends StatelessWidget {
  final String lead;
  final String action;
  final VoidCallback onTap;
  const _AuthLink({
    required this.lead,
    required this.action,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$lead $action',
      child: AppTap(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
          child: Center(
            child: Text.rich(
              TextSpan(
                text: '$lead ',
                style: AppTypography.bodySecondary,
                children: [
                  TextSpan(
                    text: action,
                    style: AppTypography.bodySecondary.copyWith(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}

class _FieldIcon extends StatelessWidget {
  final IconData icon;
  const _FieldIcon(this.icon);

  @override
  Widget build(BuildContext context) =>
      Icon(icon, size: 18, color: AppColors.textMuted);
}

class _EyeButton extends StatelessWidget {
  final bool obscured;
  final VoidCallback onTap;
  const _EyeButton({required this.obscured, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size(36, 36),
      onPressed: onTap,
      child: Icon(
        obscured ? CupertinoIcons.eye_slash : CupertinoIcons.eye,
        size: 20,
        color: AppColors.textMuted,
        semanticLabel: obscured ? 'Show password' : 'Hide password',
      ),
    );
  }
}

class _OrDivider extends StatelessWidget {
  final String label;
  const _OrDivider(this.label);

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Expanded(child: AppHairline()),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          child: Text(label, style: AppTypography.caption),
        ),
        const Expanded(child: AppHairline()),
      ],
    );
  }
}

// ───────────────────────── Social sign-in (Apple / Google) ─────────────────────────

/// Official-style "Sign in with Apple" and "Sign in with Google" buttons.
/// [verb] is "Sign in" or "Sign up".
///
/// Google is real when the app talks to the server ([AuthBackend.isRemote]): the
/// ID token goes to the API, which signs in, links or creates the account. On
/// web Google's own rendered button replaces ours (the only way to get a token
/// there). Apple, and both providers in the offline demo, are simulated.
/// [signingIn] false means the user already picked a role on the sign-up path.
class _SocialButtons extends StatefulWidget {
  final String verb;
  final OnboardingData data;
  final bool signingIn;
  const _SocialButtons({
    required this.verb,
    required this.data,
    required this.signingIn,
  });

  @override
  State<_SocialButtons> createState() => _SocialButtonsState();
}

class _SocialButtonsState extends State<_SocialButtons> {
  StreamSubscription<String>? _webTokens;
  bool _busy = false;
  bool _webReady = false;
  String? _webError;

  GoogleAuth get _google => GoogleAuth.instance;

  @override
  void initState() {
    super.initState();
    if (_google.usesRenderedButton && _google.isConfigured) {
      _webTokens = _google.idTokens.listen(
        _finishGoogle,
        onError: (Object e) => _alert(
          'Couldn’t sign in with Google',
          e is GoogleAuthException ? e.message : 'Try again in a moment.',
        ),
      );
      _google.prepare().then(
        (_) {
          if (mounted) setState(() => _webReady = true);
        },
        onError: (Object e) {
          _webError = e is GoogleAuthException ? e.message : null;
        },
      );
    }
  }

  @override
  void dispose() {
    _webTokens?.cancel();
    super.dispose();
  }

  Future<void> _alert(String title, String message) {
    if (!mounted) return Future.value();
    return showAppAlert(context, title: title, message: message);
  }

  Future<void> _onApple() async {
    if (_busy) return;
    final app = AppScope.read(context);
    if (!app.auth.isRemote) return _simulate('Apple');
    if (!await AppleAuth.instance.isAvailable()) {
      if (!mounted) return;
      await _alert(
        'Sign in with Apple isn’t available here',
        'It works on iPhone, iPad and Mac. Use your email and password, or continue with Google.',
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final credential = await AppleAuth.instance.authenticate();
      if (credential == null || !mounted) return; // cancelled
      await _finishSocial(
        'Apple',
        (role) => app.auth.signInWithApple(
          credential.identityToken,
          credential.nonce,
          name: credential.name,
          role: role,
        ),
      );
    } on AppleAuthException catch (e) {
      await _alert('Couldn’t sign in with Apple', e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _onGoogle() async {
    if (_busy) return;
    final app = AppScope.read(context);
    if (!app.auth.isRemote) return _simulate('Google');
    if (!_google.isConfigured) {
      await _alert(
        'Google sign-in isn’t available yet',
        'Use your email and password for now.',
      );
      return;
    }
    if (_google.usesRenderedButton) {
      // Web signs in through Google's own button; ours only shows while it loads.
      await _alert(
        'Google sign-in is loading',
        _webError ?? 'Give it a second and tap the Google button again.',
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final token = await _google.authenticate();
      if (token == null || !mounted) return; // cancelled
      await _finishGoogle(token);
    } on GoogleAuthException catch (e) {
      await _alert('Couldn’t sign in with Google', e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _finishGoogle(String token) {
    if (!mounted) return Future.value();
    final app = AppScope.read(context);
    setState(() => _busy = true);
    return _finishSocial(
      'Google',
      (role) => app.auth.signInWithGoogle(token, role: role),
    ).whenComplete(() {
      if (mounted) setState(() => _busy = false);
    });
  }

  /// Trades a provider credential for a StudyBuddy session. [signIn] makes the
  /// server call; it is repeated with a role when the address is new.
  Future<void> _finishSocial(
    String provider,
    Future<UserProfile?> Function(UserRole? role) signIn,
  ) async {
    if (!mounted) return;
    final app = AppScope.read(context);
    try {
      UserProfile? profile;
      var created = false;
      try {
        profile = await signIn(widget.signingIn ? null : widget.data.role);
      } on ApiException catch (e) {
        if (e.code != 'role_required') rethrow;
        // First time this address is seen: ask what they are, then create it.
        final role = await _askRole(e.body['email'] as String?, provider);
        if (role == null || !mounted) return;
        profile = await signIn(role);
        created = true;
      }
      if (!mounted) return;
      widget.data.role = profile?.role ?? widget.data.role;
      if (widget.signingIn) {
        // No onboarding answers on this path; a new account still gets the trial page.
        app.signIn(profile ?? widget.data.toProfile(), newAccount: created);
      } else {
        completeSignUp(context, widget.data, account: profile);
      }
    } on ApiException catch (e) {
      await _alert('Couldn’t sign in with $provider', e.message);
    }
  }

  Future<UserRole?> _askRole(String? email, String provider) async {
    final pick = await showAppActionSheet(
      context,
      title: 'Create your StudyBuddy account',
      message: email == null
          ? 'There’s no account for this $provider address yet. How will you use StudyBuddy?'
          : 'There’s no account for $email yet. How will you use StudyBuddy?',
      actions: const ['I’m a student', 'I’m a teacher'],
    );
    return switch (pick) {
      0 => UserRole.student,
      1 => UserRole.teacher,
      _ => null,
    };
  }

  /// Offline demo: fill in a sample account and carry on.
  Future<void> _simulate(String provider) async {
    final data = widget.data
      ..email = provider == 'Apple'
          ? 'jane.doe@icloud.com'
          : 'jane.doe@gmail.com'
      ..name = 'Jane Doe';
    await showAppAlert(
      context,
      title: 'Demo sign-in',
      message:
          '$provider sign-in is simulated in this demo. We filled in a sample account so you can continue.',
    );
    if (!mounted) return;
    if (widget.signingIn) {
      AppScope.read(context).signIn(data.toProfile());
    } else {
      completeSignUp(context, data);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppColors.dark;
    // While busy the styled button (with its spinner) stands in for Google's.
    final showGoogleOwnButton =
        _google.usesRenderedButton &&
        _google.isConfigured &&
        _webReady &&
        !_busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SocialButton(
          label: '${widget.verb} with Apple',
          background: dark ? Colors.white : const Color(0xFF000000),
          foreground: dark ? Colors.black : Colors.white,
          glyph: _BrandGlyph.apple(color: dark ? Colors.black : Colors.white),
          onTap: _onApple,
        ),
        const SizedBox(height: AppSpacing.md),
        if (showGoogleOwnButton)
          _GoogleRenderedButton(signUp: !widget.signingIn)
        else
          _SocialButton(
            label: '${widget.verb} with Google',
            background: dark ? const Color(0xFF131314) : Colors.white,
            foreground: dark
                ? const Color(0xFFE3E3E3)
                : const Color(0xFF1F1F1F),
            border: dark ? const Color(0xFF8E918F) : const Color(0xFF747775),
            glyph: _busy
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: Center(child: AppSpinner(size: 18)),
                  )
                : const _BrandGlyph.google(),
            onTap: _onGoogle,
          ),
      ],
    );
  }
}

/// Fully rounded ends for the Apple / Google buttons (half of their 50 px height).
const double _socialRadius = 25;

/// Google's own button (web). Google caps it at 40 px, so it is scaled up
/// 1.25x to the 50 px row of the other buttons and clipped to the same corners.
class _GoogleRenderedButton extends StatelessWidget {
  static const double _scale = 1.25;
  final bool signUp;
  const _GoogleRenderedButton({required this.signUp});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 50,
      child: LayoutBuilder(
        builder: (context, c) {
          final inner = (c.maxWidth / _scale).clamp(200, 400).floorToDouble();
          return Center(
            child: SizedBox(
              width: inner * _scale,
              height: 50,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(_socialRadius),
                    child: Center(
                      child: Transform.scale(
                        scale: _scale,
                        child: SizedBox(
                          width: inner,
                          height: 40,
                          child: googleWebButton(width: inner, signUp: signUp),
                        ),
                      ),
                    ),
                  ),
                  // Google's square-cornered outline is clipped away; redraw it
                  // as a pill.
                  IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(_socialRadius),
                        border: Border.all(color: const Color(0xFFDADCE0)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SocialButton extends StatelessWidget {
  final String label;
  final Color background;
  final Color foreground;
  final Color? border;
  final Widget glyph;
  final VoidCallback onTap;

  const _SocialButton({
    required this.label,
    required this.background,
    required this.foreground,
    required this.glyph,
    required this.onTap,
    this.border,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: AppTap(
        onTap: onTap,
        pressedOpacity: 0.8,
        child: Container(
          height: 50,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(_socialRadius),
            border: border == null ? null : Border.all(color: border!),
            boxShadow: const [
              BoxShadow(
                color: Color(0x1A111827),
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Align(alignment: Alignment.centerLeft, child: glyph),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 30),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.button.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w600,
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

/// Vector brand marks drawn from SVG path data (24x24 Apple, 18x18 Google).
class _BrandGlyph extends StatelessWidget {
  final Color? _appleColor;
  final double _viewBox;

  const _BrandGlyph.apple({required Color color})
    : _appleColor = color,
      _viewBox = 24;

  const _BrandGlyph.google() : _appleColor = null, _viewBox = 18;

  static const double _size = 22;

  @override
  Widget build(BuildContext context) {
    final paths = _appleColor != null
        ? [_GlyphPath(_applePath, _appleColor)]
        : _googlePaths;
    return ExcludeSemantics(
      child: CustomPaint(
        size: const Size(_size, _size),
        painter: _GlyphPainter(paths, _viewBox),
      ),
    );
  }
}

class _GlyphPath {
  final String data;
  final Color color;
  const _GlyphPath(this.data, this.color);
}

const String _applePath =
    'M12.152 6.896c-.948 0-2.415-1.078-3.96-1.04-2.04.027-3.91 1.183-4.961 3.014-2.117 3.675-.546 9.103 1.519 12.09 1.013 1.454 2.208 3.09 3.792 3.039 1.52-.065 2.09-.987 3.935-.987 1.831 0 2.35.987 3.96.948 1.637-.026 2.676-1.48 3.676-2.948 1.156-1.688 1.636-3.325 1.662-3.415-.039-.013-3.182-1.221-3.22-4.857-.026-3.04 2.48-4.494 2.597-4.559-1.429-2.09-3.623-2.324-4.39-2.376-2-.156-3.675 1.09-4.61 1.09zM15.53 3.83c.843-1.012 1.4-2.427 1.245-3.83-1.207.052-2.662.805-3.532 1.818-.78.896-1.454 2.338-1.273 3.714 1.338.104 2.715-.688 3.559-1.701';

const List<_GlyphPath> _googlePaths = [
  _GlyphPath(
    'M17.64 9.2045c0-.6381-.0573-1.2518-.1636-1.8409H9v3.4814h4.8436c-.2086 1.125-.8427 2.0782-1.7959 2.7164v2.2581h2.9087c1.7018-1.5668 2.6836-3.874 2.6836-6.615z',
    Color(0xFF4285F4),
  ),
  _GlyphPath(
    'M9 18c2.43 0 4.4673-.8059 5.9564-2.1805l-2.9087-2.2581c-.8059.54-1.8368.8591-3.0477.8591-2.3441 0-4.3282-1.5832-5.036-3.7105H.9574v2.3318C2.4382 15.9832 5.4818 18 9 18z',
    Color(0xFF34A853),
  ),
  _GlyphPath(
    'M3.964 10.71c-.18-.54-.2822-1.1168-.2822-1.71s.1023-1.17.2823-1.71V4.9582H.9573C.3477 6.1732 0 7.5477 0 9s.3477 2.8268.9573 4.0418L3.964 10.71z',
    Color(0xFFFBBC05),
  ),
  _GlyphPath(
    'M9 3.5795c1.3214 0 2.5077.4541 3.4405 1.3459l2.5813-2.5814C13.4632.8918 11.426 0 9 0 5.4818 0 2.4382 2.0168.9573 4.9582L3.964 7.29C4.6718 5.1627 6.6559 3.5795 9 3.5795z',
    Color(0xFFEA4335),
  ),
];

class _GlyphPainter extends CustomPainter {
  final List<_GlyphPath> paths;
  final double viewBox;
  _GlyphPainter(this.paths, this.viewBox);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / viewBox, size.height / viewBox);
    for (final p in paths) {
      canvas.drawPath(
        _parseSvgPath(p.data),
        Paint()
          ..color = p.color
          ..isAntiAlias = true,
      );
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.paths != paths || old.viewBox != viewBox;
}

final RegExp _svgToken = RegExp(
  r'[MmLlHhVvCcSsZz]|-?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?',
);

/// Minimal SVG path-data parser (M L H V C S Z, absolute and relative),
/// enough for the brand marks above.
Path _parseSvgPath(String d) {
  final tokens = _svgToken.allMatches(d).map((m) => m[0]!).toList();
  final path = Path();
  var i = 0;
  var cmd = 'M';
  double x = 0, y = 0, startX = 0, startY = 0;
  double lastCx = 0, lastCy = 0; // last cubic control point
  var lastWasCubic = false;

  double next() => double.parse(tokens[i++]);
  bool isCmd(String t) => RegExp(r'^[A-Za-z]$').hasMatch(t);

  while (i < tokens.length) {
    if (isCmd(tokens[i])) cmd = tokens[i++];
    final rel = cmd == cmd.toLowerCase();
    switch (cmd.toUpperCase()) {
      case 'M':
        final nx = next() + (rel ? x : 0), ny = next() + (rel ? y : 0);
        path.moveTo(nx, ny);
        x = startX = nx;
        y = startY = ny;
        cmd = rel ? 'l' : 'L'; // implicit repeats are line-tos
        lastWasCubic = false;
      case 'L':
        x = next() + (rel ? x : 0);
        y = next() + (rel ? y : 0);
        path.lineTo(x, y);
        lastWasCubic = false;
      case 'H':
        x = next() + (rel ? x : 0);
        path.lineTo(x, y);
        lastWasCubic = false;
      case 'V':
        y = next() + (rel ? y : 0);
        path.lineTo(x, y);
        lastWasCubic = false;
      case 'C':
        final x1 = next() + (rel ? x : 0), y1 = next() + (rel ? y : 0);
        final x2 = next() + (rel ? x : 0), y2 = next() + (rel ? y : 0);
        final nx = next() + (rel ? x : 0), ny = next() + (rel ? y : 0);
        path.cubicTo(x1, y1, x2, y2, nx, ny);
        lastCx = x2;
        lastCy = y2;
        x = nx;
        y = ny;
        lastWasCubic = true;
      case 'S':
        final x1 = lastWasCubic ? 2 * x - lastCx : x;
        final y1 = lastWasCubic ? 2 * y - lastCy : y;
        final x2 = next() + (rel ? x : 0), y2 = next() + (rel ? y : 0);
        final nx = next() + (rel ? x : 0), ny = next() + (rel ? y : 0);
        path.cubicTo(x1, y1, x2, y2, nx, ny);
        lastCx = x2;
        lastCy = y2;
        x = nx;
        y = ny;
        lastWasCubic = true;
      case 'Z':
        path.close();
        x = startX;
        y = startY;
        lastWasCubic = false;
      default:
        i++; // unsupported command: skip rather than loop forever
    }
  }
  return path;
}

// ───────────────────────── Password strength ─────────────────────────

enum _Strength { empty, weak, fair, good, strong }

_Strength _strengthOf(String pw) {
  if (pw.isEmpty) return _Strength.empty;
  var score = 0;
  if (pw.length >= 8) score++;
  if (pw.length >= 12) score++;
  if (RegExp(r'[a-z]').hasMatch(pw) && RegExp(r'[A-Z]').hasMatch(pw)) score++;
  if (RegExp(r'\d').hasMatch(pw)) score++;
  if (RegExp(r'[^A-Za-z0-9]').hasMatch(pw)) score++;
  if (score <= 1) return _Strength.weak;
  if (score == 2) return _Strength.fair;
  if (score == 3) return _Strength.good;
  return _Strength.strong;
}

class _StrengthMeter extends StatelessWidget {
  final String password;
  const _StrengthMeter({required this.password});

  @override
  Widget build(BuildContext context) {
    final s = _strengthOf(password);
    final filled = switch (s) {
      _Strength.empty => 0,
      _Strength.weak => 1,
      _Strength.fair => 2,
      _Strength.good => 3,
      _Strength.strong => 4,
    };
    final color = switch (s) {
      _Strength.empty => AppColors.textMuted,
      _Strength.weak => AppColors.error,
      _Strength.fair => AppColors.warning,
      _Strength.good => AppColors.accentGreen,
      _Strength.strong => AppColors.primary,
    };
    final label = switch (s) {
      _Strength.empty => 'Use 8+ characters with a number or symbol',
      _Strength.weak => 'Weak',
      _Strength.fair => 'Fair',
      _Strength.good => 'Good',
      _Strength.strong => 'Strong',
    };
    return Semantics(
      label: 'Password strength: $label',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              for (var i = 0; i < 4; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    height: 4,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2),
                      color: i < filled ? color : AppColors.inkSoft,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: AppTypography.caption.copyWith(
              color: s == _Strength.empty ? AppColors.textSecondary : color,
              fontWeight: s == _Strength.empty
                  ? FontWeight.w400
                  : FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── Sign in ─────────────────────────

class SignInScreen extends StatefulWidget {
  final OnboardingData data;
  const SignInScreen({super.key, required this.data});

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  late final TextEditingController _email = TextEditingController(
    text: widget.data.email,
  );
  final TextEditingController _password = TextEditingController();
  final FocusNode _emailFocus = FocusNode();
  final FocusNode _passwordFocus = FocusNode();
  bool _obscure = true;
  bool _submitted = false;
  bool _loading = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _emailFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  String? get _emailError {
    if (!_submitted) return null;
    final v = _email.text.trim();
    if (v.isEmpty) return 'Enter your email address';
    if (!OnboardingData.emailPattern.hasMatch(v)) {
      return 'That email address doesn’t look right';
    }
    return null;
  }

  String? get _passwordError =>
      _submitted && _password.text.isEmpty ? 'Enter your password' : null;

  Future<void> _submit() async {
    if (_loading) return;
    FocusScope.of(context).unfocus();
    setState(() => _submitted = true);
    if (_emailError != null || _passwordError != null) return;
    widget.data.email = _email.text.trim();
    final state = AppScope.read(context);
    setState(() => _loading = true);
    try {
      // Demo backend: any well-formed credentials work (profile is null).
      final profile = await state.auth.signIn(
        widget.data.email,
        _password.text,
      );
      if (!mounted) return;
      state.signIn(profile ?? widget.data.toProfile());
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      if (e.code == 'email_not_verified') {
        pushPage(
          context,
          VerifyCodeScreen(
            data: widget.data,
            purpose: VerifyPurpose.signUp,
            devCode: e.devCode,
          ),
        );
        return;
      }
      await _showApiError(context, e, title: 'Couldn’t sign in');
    }
  }

  @override
  Widget build(BuildContext context) {
    void refresh(String _) {
      if (_submitted) setState(() {});
    }

    return AuthScaffold(
      icon: CupertinoIcons.lock_shield_fill,
      title: 'Welcome back',
      subtitle: 'Sign in to pick up your notes, lessons and progress.',
      form: [
        // A real account already has its role; only the demo needs a choice.
        if (!AppScope.of(context).auth.isRemote) ...[
          AppSegmented<UserRole>(
            options: const {
              UserRole.student: 'Student',
              UserRole.teacher: 'Teacher',
            },
            value: widget.data.role,
            onChanged: (r) => setState(() => widget.data.role = r),
          ),
          const SizedBox(height: AppSpacing.standard),
        ],
        AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppTextField(
                label: 'Email',
                placeholder: 'name@school.edu',
                controller: _email,
                focusNode: _emailFocus,
                errorText: _emailError,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                prefix: const _FieldIcon(CupertinoIcons.mail),
                onChanged: refresh,
                onSubmitted: (_) => _passwordFocus.requestFocus(),
              ),
              const SizedBox(height: AppSpacing.standard),
              AppTextField(
                label: 'Password',
                placeholder: 'Your password',
                controller: _password,
                focusNode: _passwordFocus,
                obscure: _obscure,
                errorText: _passwordError,
                textInputAction: TextInputAction.done,
                prefix: const _FieldIcon(CupertinoIcons.lock),
                suffix: _EyeButton(
                  obscured: _obscure,
                  onTap: () => setState(() => _obscure = !_obscure),
                ),
                onChanged: refresh,
                onSubmitted: (_) => _submit(),
              ),
            ],
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(44, 44),
            onPressed: () =>
                pushPage(context, ForgotPasswordScreen(data: widget.data)),
            child: Text(
              'Forgot password?',
              style: AppTypography.bodySecondary.copyWith(
                color: AppColors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        AppButton(label: 'Sign in', loading: _loading, onPressed: _submit),
        const SizedBox(height: AppSpacing.lg),
        const _OrDivider('or'),
        const SizedBox(height: AppSpacing.lg),
        _SocialButtons(verb: 'Sign in', data: widget.data, signingIn: true),
      ],
      footer: [
        _AuthLink(
          lead: 'New to StudyBuddy?',
          action: 'Create an account',
          onTap: () =>
              pushPage(context, RoleSelectionScreen(data: widget.data)),
        ),
        if (!AppScope.of(context).auth.isRemote)
          Center(
            child: Text(
              'Demo build: any valid email and password signs you in.',
              textAlign: TextAlign.center,
              style: AppTypography.caption,
            ),
          ),
      ],
    );
  }
}

// ───────────────────────── Sign up ─────────────────────────

class SignUpScreen extends StatefulWidget {
  final OnboardingData data;
  const SignUpScreen({super.key, required this.data});

  @override
  State<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends State<SignUpScreen> {
  late final TextEditingController _name = TextEditingController(
    text: widget.data.name,
  );
  late final TextEditingController _email = TextEditingController(
    text: widget.data.email,
  );
  final TextEditingController _password = TextEditingController();
  final TextEditingController _confirm = TextEditingController();
  final FocusNode _nameFocus = FocusNode();
  final FocusNode _emailFocus = FocusNode();
  final FocusNode _passwordFocus = FocusNode();
  final FocusNode _confirmFocus = FocusNode();
  late final TapGestureRecognizer _termsTap = TapGestureRecognizer()
    ..onTap = () => _showLegal(terms: true);
  late final TapGestureRecognizer _privacyTap = TapGestureRecognizer()
    ..onTap = () => _showLegal(terms: false);
  bool _obscure = true;
  bool _submitted = false;
  bool _loading = false;
  bool _agreed = false;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    _nameFocus.dispose();
    _emailFocus.dispose();
    _passwordFocus.dispose();
    _confirmFocus.dispose();
    _termsTap.dispose();
    _privacyTap.dispose();
    super.dispose();
  }

  String? get _nameError =>
      _submitted && _name.text.trim().isEmpty ? 'Enter your name' : null;

  String? get _emailError {
    if (!_submitted) return null;
    final v = _email.text.trim();
    if (v.isEmpty) return 'Enter your email address';
    if (!OnboardingData.emailPattern.hasMatch(v)) {
      return 'That email address doesn’t look right';
    }
    return null;
  }

  String? get _passwordError => _submitted && _password.text.length < 8
      ? 'Use at least 8 characters'
      : null;

  String? get _confirmError {
    if (!_submitted) return null;
    if (_confirm.text.isEmpty) return 'Re-enter your password';
    return _confirm.text == _password.text ? null : 'Passwords don’t match';
  }

  Future<void> _submit() async {
    if (_loading) return;
    FocusScope.of(context).unfocus();
    setState(() => _submitted = true);
    if (_nameError != null ||
        _emailError != null ||
        _passwordError != null ||
        _confirmError != null ||
        !_agreed) {
      return;
    }
    final data = widget.data
      ..name = _name.text.trim()
      ..email = _email.text.trim();
    setState(() => _loading = true);
    try {
      final devCode = await AppScope.read(context).auth.signUp(
        name: data.name,
        email: data.email,
        password: _password.text,
        role: data.role,
      );
      if (!mounted) return;
      setState(() => _loading = false);
      pushPage(
        context,
        VerifyCodeScreen(
          data: data,
          purpose: VerifyPurpose.signUp,
          devCode: devCode,
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      await _showApiError(context, e, title: 'Couldn’t create your account');
    }
  }

  void _showLegal({required bool terms}) =>
      showLegal(context, terms ? LegalDoc.terms : LegalDoc.privacy);

  @override
  Widget build(BuildContext context) {
    void refresh(String _) {
      if (_submitted || _password.text.isNotEmpty) setState(() {});
    }

    final termsError = _submitted && !_agreed;
    final linkStyle = AppTypography.bodySecondary.copyWith(
      color: AppColors.primary,
      fontWeight: FontWeight.w600,
    );

    return AuthScaffold(
      icon: CupertinoIcons.person_crop_circle_badge_plus,
      title: widget.data.role == UserRole.teacher
          ? 'Set up your classroom'
          : 'Create your account',
      subtitle: 'Your notes and progress stay private to your account.',
      form: [
        AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppTextField(
                label: 'Full name',
                placeholder: 'Jane Doe',
                controller: _name,
                focusNode: _nameFocus,
                errorText: _nameError,
                textInputAction: TextInputAction.next,
                textCapitalization: TextCapitalization.words,
                prefix: const _FieldIcon(CupertinoIcons.person),
                onChanged: refresh,
                onSubmitted: (_) => _emailFocus.requestFocus(),
              ),
              const SizedBox(height: AppSpacing.standard),
              AppTextField(
                label: 'Email',
                placeholder: 'name@school.edu',
                controller: _email,
                focusNode: _emailFocus,
                errorText: _emailError,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                prefix: const _FieldIcon(CupertinoIcons.mail),
                onChanged: refresh,
                onSubmitted: (_) => _passwordFocus.requestFocus(),
              ),
              const SizedBox(height: AppSpacing.standard),
              AppTextField(
                label: 'Password',
                placeholder: 'At least 8 characters',
                controller: _password,
                focusNode: _passwordFocus,
                obscure: _obscure,
                errorText: _passwordError,
                textInputAction: TextInputAction.next,
                prefix: const _FieldIcon(CupertinoIcons.lock),
                suffix: _EyeButton(
                  obscured: _obscure,
                  onTap: () => setState(() => _obscure = !_obscure),
                ),
                onChanged: refresh,
                onSubmitted: (_) => _confirmFocus.requestFocus(),
              ),
              const SizedBox(height: AppSpacing.md),
              _StrengthMeter(password: _password.text),
              const SizedBox(height: AppSpacing.standard),
              AppTextField(
                label: 'Confirm password',
                placeholder: 'Re-enter your password',
                controller: _confirm,
                focusNode: _confirmFocus,
                obscure: _obscure,
                errorText: _confirmError,
                textInputAction: TextInputAction.done,
                prefix: const _FieldIcon(CupertinoIcons.lock_rotation),
                onChanged: refresh,
                onSubmitted: (_) => _submit(),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.standard),
        Semantics(
          checked: _agreed,
          label: 'Agree to the Terms of Service and Privacy Policy',
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppTap(
                key: const ValueKey('terms-checkbox'),
                onTap: () => setState(() => _agreed = !_agreed),
                child: Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.md),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      color: _agreed
                          ? AppColors.primary
                          : AppColors.glassStrong,
                      border: Border.all(
                        color: _agreed
                            ? AppColors.primary
                            : termsError
                            ? AppColors.error
                            : AppColors.inkMedium,
                        width: 1.4,
                      ),
                    ),
                    child: _agreed
                        ? const Icon(
                            CupertinoIcons.checkmark,
                            size: 14,
                            color: Colors.white,
                          )
                        : null,
                  ),
                ),
              ),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: 'I agree to the ',
                    style: AppTypography.bodySecondary,
                    children: [
                      TextSpan(
                        text: 'Terms of Service',
                        style: linkStyle,
                        recognizer: _termsTap,
                      ),
                      const TextSpan(text: ' and '),
                      TextSpan(
                        text: 'Privacy Policy',
                        style: linkStyle,
                        recognizer: _privacyTap,
                      ),
                      const TextSpan(text: '.'),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        if (termsError) ...[
          const SizedBox(height: 6),
          Text(
            'Accept the terms to continue',
            style: AppTypography.caption.copyWith(color: AppColors.error),
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        AppButton(
          label: 'Create account',
          loading: _loading,
          onPressed: _submit,
        ),
        const SizedBox(height: AppSpacing.lg),
        const _OrDivider('or'),
        const SizedBox(height: AppSpacing.lg),
        _SocialButtons(verb: 'Sign up', data: widget.data, signingIn: false),
      ],
      footer: [
        _AuthLink(
          lead: 'Already have an account?',
          action: 'Sign in',
          onTap: () =>
              Navigator.of(context)
                  .pushReplacement(_route(SignInScreen(data: widget.data))),
        ),
      ],
    );
  }
}

// ───────────────────────── Forgot password ─────────────────────────

class ForgotPasswordScreen extends StatefulWidget {
  final OnboardingData data;
  const ForgotPasswordScreen({super.key, required this.data});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  late final TextEditingController _email = TextEditingController(
    text: widget.data.email,
  );
  bool _submitted = false;
  bool _loading = false;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  String? get _emailError {
    if (!_submitted) return null;
    final v = _email.text.trim();
    if (v.isEmpty) return 'Enter your email address';
    if (!OnboardingData.emailPattern.hasMatch(v)) {
      return 'That email address doesn’t look right';
    }
    return null;
  }

  Future<void> _submit() async {
    if (_loading) return;
    FocusScope.of(context).unfocus();
    setState(() => _submitted = true);
    if (_emailError != null) return;
    widget.data.email = _email.text.trim();
    setState(() => _loading = true);
    try {
      final devCode = await AppScope.read(context).auth
          .forgotPassword(widget.data.email);
      if (!mounted) return;
      setState(() => _loading = false);
      pushPage(
        context,
        VerifyCodeScreen(
          data: widget.data,
          purpose: VerifyPurpose.resetPassword,
          devCode: devCode,
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      await _showApiError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      icon: CupertinoIcons.lock_rotation,
      title: 'Forgot password?',
      subtitle: 'Enter the email you signed up with and we’ll send a 6-digit code to reset it.',
      form: [
        AppTextField(
          label: 'Email',
          placeholder: 'name@school.edu',
          controller: _email,
          errorText: _emailError,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.done,
          autofocus: true,
          prefix: const _FieldIcon(CupertinoIcons.mail),
          onChanged: (_) => _submitted ? setState(() {}) : null,
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: AppSpacing.lg),
        AppButton(
          label: 'Send reset code',
          icon: CupertinoIcons.paperplane_fill,
          loading: _loading,
          onPressed: _submit,
        ),
      ],
      footer: [
        _AuthLink(
          lead: 'Remembered it?',
          action: 'Back to sign in',
          onTap: () => Navigator.of(context).maybePop(),
        ),
      ],
    );
  }
}

// ───────────────────────── Verification code ─────────────────────────

enum VerifyPurpose { signUp, resetPassword }

class VerifyCodeScreen extends StatefulWidget {
  final OnboardingData data;
  final VerifyPurpose purpose;

  /// Code handed back by a local development server (never set in production).
  final String? devCode;
  const VerifyCodeScreen({
    super.key,
    required this.data,
    required this.purpose,
    this.devCode,
  });

  @override
  State<VerifyCodeScreen> createState() => _VerifyCodeScreenState();
}

class _VerifyCodeScreenState extends State<VerifyCodeScreen> {
  static const int _length = 6;
  static const int _resendSeconds = 30;

  final TextEditingController _code = TextEditingController();
  final FocusNode _focus = FocusNode();
  Timer? _ticker;
  int _secondsLeft = _resendSeconds;
  bool _loading = false;
  bool _showError = false;
  String _errorMessage = _incompleteMessage;
  late String? _devCode = widget.devCode;

  static const _incompleteMessage = 'Enter all 6 digits';

  @override
  void initState() {
    super.initState();
    _startCountdown();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _code.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _startCountdown() {
    _ticker?.cancel();
    setState(() => _secondsLeft = _resendSeconds);
    _ticker = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      setState(
        () => _secondsLeft = (_secondsLeft - 1).clamp(0, _resendSeconds),
      );
      if (_secondsLeft == 0) t.cancel();
    });
  }

  String get _maskedEmail {
    final email = widget.data.email.trim();
    if (email.isEmpty) return 'your email';
    final at = email.indexOf('@');
    if (at < 1) return email;
    return '${email[0]}•••${email.substring(at)}';
  }

  Future<void> _verify() async {
    if (_loading) return;
    if (_code.text.length < _length) {
      setState(() {
        _errorMessage = _incompleteMessage;
        _showError = true;
      });
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _showError = false;
    });
    final app = AppScope.read(context);
    final auth = app.auth;
    final email = widget.data.email.trim();
    try {
      switch (widget.purpose) {
        case VerifyPurpose.signUp:
          final profile = await auth.verifyEmail(email, _code.text);
          if (!mounted) return;
          // The code just signed them in (a real account) or the demo carries on:
          // either way the onboarding answers are already collected.
          _ticker?.cancel();
          completeSignUp(context, widget.data, account: profile);
          return;
        case VerifyPurpose.resetPassword:
          final token = await auth.verifyResetCode(email, _code.text);
          if (!mounted) return;
          setState(() => _loading = false);
          pushPage(
            context,
            ResetPasswordScreen(data: widget.data, resetToken: token),
          );
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _showError = e.code == 'invalid_code';
        _errorMessage = e.message;
      });
      if (e.code == 'invalid_code') {
        _code.clear();
      } else {
        await _showApiError(context, e);
      }
    }
  }

  Future<void> _resend() async {
    final reset = widget.purpose == VerifyPurpose.resetPassword;
    try {
      final devCode = await AppScope.read(context).auth
          .resendCode(widget.data.email.trim(), forReset: reset);
      if (!mounted) return;
      _code.clear();
      _startCountdown();
      setState(() => _devCode = devCode);
      AppToast.show(context, 'New code sent to $_maskedEmail');
    } on ApiException catch (e) {
      if (mounted) await _showApiError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final signUp = widget.purpose == VerifyPurpose.signUp;
    return AuthScaffold(
      icon: CupertinoIcons.mail_solid,
      title: 'Check your email',
      subtitle:
          'We sent a 6-digit ${signUp ? 'verification' : 'reset'} code to $_maskedEmail.',
      form: [
        _OtpField(
          controller: _code,
          focusNode: _focus,
          length: _length,
          error: _showError,
          onChanged: (v) {
            setState(() => _showError = false);
            if (v.length == _length) _verify();
          },
        ),
        if (_showError) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            _errorMessage,
            style: AppTypography.caption.copyWith(color: AppColors.error),
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        AppButton(
          label: signUp ? 'Verify email' : 'Verify code',
          loading: _loading,
          onPressed: _verify,
        ),
        const SizedBox(height: AppSpacing.md),
        Center(
          child: _secondsLeft > 0
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  child: Text(
                    'Resend code in 0:${_secondsLeft.toString().padLeft(2, '0')}',
                    style: AppTypography.bodySecondary,
                  ),
                )
              : CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(44, 44),
                  onPressed: _resend,
                  child: Text(
                    'Resend code',
                    style: AppTypography.bodySecondary.copyWith(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
        ),
      ],
      footer: [
        _AuthLink(
          lead: 'Wrong email?',
          action: 'Change it',
          onTap: () => Navigator.of(context).maybePop(),
        ),
        Center(
          child: Text(
            !AppScope.of(context).auth.isRemote
                ? 'Demo build: no email is sent. Any 6 digits will verify.'
                : _devCode != null
                ? 'Dev mode: email isn’t configured, so your code is $_devCode.'
                : 'Can’t find it? Check your spam folder.',
            textAlign: TextAlign.center,
            style: AppTypography.caption,
          ),
        ),
      ],
    );
  }
}

/// Six digit boxes backed by one invisible text field, so paste, autofill
/// and the numeric keyboard all behave.
class _OtpField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final int length;
  final bool error;
  final ValueChanged<String> onChanged;

  const _OtpField({
    required this.controller,
    required this.focusNode,
    required this.length,
    required this.error,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Verification code, $length digits',
      textField: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: focusNode.requestFocus,
        child: SizedBox(
          height: 56,
          child: Stack(
            children: [
              Positioned.fill(
                child: ListenableBuilder(
                  listenable: Listenable.merge([controller, focusNode]),
                  builder: (context, _) {
                    final text = controller.text;
                    return Row(
                      children: [
                        for (var i = 0; i < length; i++) ...[
                          if (i > 0) const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: _OtpBox(
                              char: i < text.length ? text[i] : '',
                              active:
                                  focusNode.hasFocus &&
                                  i == text.length.clamp(0, length - 1),
                              error: error,
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
              Positioned.fill(
                child: Opacity(
                  opacity: 0,
                  child: CupertinoTextField(
                    controller: controller,
                    focusNode: focusNode,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(length),
                    ],
                    showCursor: false,
                    enableInteractiveSelection: false,
                    decoration: null,
                    onChanged: onChanged,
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

class _OtpBox extends StatelessWidget {
  final String char;
  final bool active;
  final bool error;
  const _OtpBox({
    required this.char,
    required this.active,
    required this.error,
  });

  @override
  Widget build(BuildContext context) {
    final borderColor = error
        ? AppColors.error
        : active
        ? AppColors.primary
        : char.isNotEmpty
        ? const Color(0x4D16A34A)
        : AppColors.inkMedium;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.glassStrong,
        borderRadius: BorderRadius.circular(AppRadius.input),
        border: Border.all(
          color: borderColor,
          width: active || error ? 1.6 : 1,
        ),
        boxShadow: active
            ? const [
                BoxShadow(
                  color: Color(0x2616A34A),
                  blurRadius: 10,
                  offset: Offset(0, 3),
                ),
              ]
            : null,
      ),
      child: Text(
        char,
        style: AppTypography.title2.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }
}

// ───────────────────────── Reset password ─────────────────────────

class ResetPasswordScreen extends StatefulWidget {
  final OnboardingData data;

  /// Proof from the server that the emailed code was entered correctly.
  final String resetToken;
  const ResetPasswordScreen({
    super.key,
    required this.data,
    this.resetToken = 'demo',
  });

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  final TextEditingController _password = TextEditingController();
  final TextEditingController _confirm = TextEditingController();
  final FocusNode _confirmFocus = FocusNode();
  bool _obscure = true;
  bool _submitted = false;
  bool _loading = false;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    _confirmFocus.dispose();
    super.dispose();
  }

  String? get _passwordError => _submitted && _password.text.length < 8
      ? 'Use at least 8 characters'
      : null;

  String? get _confirmError {
    if (!_submitted) return null;
    if (_confirm.text.isEmpty) return 'Re-enter your new password';
    return _confirm.text == _password.text ? null : 'Passwords don’t match';
  }

  Future<void> _submit() async {
    if (_loading) return;
    FocusScope.of(context).unfocus();
    setState(() => _submitted = true);
    if (_passwordError != null || _confirmError != null) return;
    setState(() => _loading = true);
    try {
      await AppScope.read(context).auth
          .resetPassword(widget.resetToken, _password.text);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      await _showApiError(context, e, title: 'Couldn’t update your password');
      return;
    }
    if (!mounted) return;
    setState(() => _loading = false);
    Navigator.of(context).pushAndRemoveUntil(
      _route(
        AuthSuccessScreen(
          title: 'Password updated',
          message: 'Your password has been changed. Sign in with your new password to continue.',
          buttonLabel: 'Back to sign in',
          onContinue: (context) => Navigator.of(context).pushAndRemoveUntil(
            _route(SignInScreen(data: widget.data)),
            (r) => r.isFirst,
          ),
        ),
      ),
      (r) => r.isFirst,
    );
  }

  @override
  Widget build(BuildContext context) {
    void refresh(String _) => setState(() {});
    return AuthScaffold(
      icon: CupertinoIcons.shield_lefthalf_fill,
      title: 'Set a new password',
      subtitle: 'Choose something you haven’t used before.',
      form: [
        AppTextField(
          label: 'New password',
          placeholder: 'At least 8 characters',
          controller: _password,
          obscure: _obscure,
          errorText: _passwordError,
          textInputAction: TextInputAction.next,
          autofocus: true,
          prefix: const _FieldIcon(CupertinoIcons.lock),
          suffix: _EyeButton(
            obscured: _obscure,
            onTap: () => setState(() => _obscure = !_obscure),
          ),
          onChanged: refresh,
          onSubmitted: (_) => _confirmFocus.requestFocus(),
        ),
        const SizedBox(height: AppSpacing.md),
        _StrengthMeter(password: _password.text),
        const SizedBox(height: AppSpacing.standard),
        AppTextField(
          label: 'Confirm new password',
          placeholder: 'Re-enter your new password',
          controller: _confirm,
          focusNode: _confirmFocus,
          obscure: _obscure,
          errorText: _confirmError,
          textInputAction: TextInputAction.done,
          prefix: const _FieldIcon(CupertinoIcons.lock_rotation),
          onChanged: refresh,
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: AppSpacing.lg),
        AppButton(
          label: 'Update password',
          loading: _loading,
          onPressed: _submit,
        ),
      ],
    );
  }
}

// ───────────────────────── Success ─────────────────────────

class AuthSuccessScreen extends StatelessWidget {
  final String title;
  final String message;
  final String buttonLabel;
  final void Function(BuildContext context) onContinue;

  const AuthSuccessScreen({
    super.key,
    required this.title,
    required this.message,
    required this.buttonLabel,
    required this.onContinue,
  });

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            children: [
              const Spacer(flex: 3),
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xFF2CC067), AppColors.primaryDark],
                  ),
                  border: Border.all(color: const Color(0x80FFFFFF), width: 2),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x4D16A34A),
                      blurRadius: 30,
                      offset: Offset(0, 12),
                    ),
                  ],
                ),
                child: const Icon(
                  CupertinoIcons.checkmark_alt,
                  size: 48,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
              Text(
                title,
                textAlign: TextAlign.center,
                style: AppTypography.largeTitle.copyWith(
                  fontSize: 30,
                  letterSpacing: -0.8,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                message,
                textAlign: TextAlign.center,
                style: AppTypography.body.copyWith(
                  color: AppColors.textSecondary,
                  height: 1.4,
                ),
              ),
              const Spacer(flex: 4),
              AppButton(
                label: buttonLabel,
                onPressed: () => onContinue(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
