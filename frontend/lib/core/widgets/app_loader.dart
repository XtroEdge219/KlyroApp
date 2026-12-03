import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../theme/app_theme.dart';
import 'common_widgets.dart';
import 'glass.dart';

/// The app's activity indicator: a hairline track with a brand-green arc that
/// fades into a tail as it turns. Use it everywhere instead of the stock
/// iOS spinner. [color] defaults to the brand green; buttons pass their
/// foreground so it stays readable on any fill.
///
/// With reduced motion on, the arc stays put and gently pulses instead of
/// rotating.
class AppSpinner extends StatefulWidget {
  final double size;
  final Color? color;

  const AppSpinner({super.key, this.size = 22, this.color});

  @override
  State<AppSpinner> createState() => _AppSpinnerState();
}

class _AppSpinnerState extends State<AppSpinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1000),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? AppColors.primary;
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final stroke = math.max(2.5, widget.size * 0.12);
    return Semantics(
      label: 'Loading',
      excludeSemantics: true,
      child: RepaintBoundary(
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: AnimatedBuilder(
            animation: _c,
            builder: (_, _) {
              final t = _c.value;
              final painter = CustomPaint(
                painter: _ArcPainter(
                  color: color,
                  stroke: stroke,
                  turns: reduced ? 0 : t,
                ),
              );
              if (!reduced) return painter;
              // Ease 0 → 1 → 0 so the pulse is soft, not a blink.
              final pulse = 0.55 + 0.45 * math.sin(t * math.pi);
              return Opacity(opacity: pulse, child: painter);
            },
          ),
        ),
      ),
    );
  }
}

class _ArcPainter extends CustomPainter {
  final Color color;
  final double stroke;
  final double turns;

  const _ArcPainter({
    required this.color,
    required this.stroke,
    required this.turns,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final arcRect = rect.deflate(stroke / 2);
    canvas.drawArc(
      arcRect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = color.withValues(alpha: 0.18),
    );

    const sweep = math.pi * 1.4;
    final start = turns * math.pi * 2 - math.pi / 2;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(start);
    canvas.translate(-size.width / 2, -size.height / 2);
    canvas.drawArc(
      arcRect,
      0,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..shader = SweepGradient(
          startAngle: 0,
          endAngle: sweep,
          colors: [color.withValues(alpha: 0.2), color],
          // The tail stays visible; the round cap at the head is opaque.
          stops: const [0.0, 1.0],
        ).createShader(rect),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ArcPainter old) =>
      old.turns != turns || old.color != color || old.stroke != stroke;
}

/// A loading block for the middle of a list or card: the spinner with an
/// optional one-line caption underneath.
class AppLoader extends StatelessWidget {
  final String? label;
  final double size;

  const AppLoader({super.key, this.label, this.size = 28});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppSpinner(size: size),
          if (label != null) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              label!,
              textAlign: TextAlign.center,
              style: AppTypography.footnote,
            ),
          ],
        ],
      ),
    );
  }
}

/// Full-screen loading state shown while the app starts or restores a
/// session. Mirrors the HTML boot screen in `web/index.html` (glass plate,
/// logo tile) so the hand-over from boot to app is seamless, and adds the
/// spinner underneath.
class AppLoadingScreen extends StatefulWidget {
  final String? label;
  const AppLoadingScreen({super.key, this.label});

  @override
  State<AppLoadingScreen> createState() => _AppLoadingScreenState();
}

class _AppLoadingScreenState extends State<AppLoadingScreen>
    with SingleTickerProviderStateMixin {
  static const double _logo = 96;
  static const double _plate = 156;

  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final scale = reduced
        ? const AlwaysStoppedAnimation<double>(1)
        : Tween<double>(
            begin: 1,
            end: 1.045,
          ).animate(CurvedAnimation(parent: _breath, curve: Curves.easeInOut));
    return GlassScaffold(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: _plate,
              height: _plate,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  const GlassSurface(
                    radius: 46,
                    blur: 24,
                    child: SizedBox(width: _plate, height: _plate),
                  ),
                  ScaleTransition(
                    scale: scale,
                    child: const AppLogoWidget(size: _logo),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'StudyBuddy',
              style: AppTypography.largeTitle.copyWith(
                fontSize: 34,
                letterSpacing: -0.8,
              ),
            ),
            const SizedBox(height: 32),
            const AppSpinner(size: 36),
            if (widget.label != null) ...[
              const SizedBox(height: AppSpacing.md),
              Semantics(
                liveRegion: true,
                child: Text(widget.label!, style: AppTypography.footnote),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
