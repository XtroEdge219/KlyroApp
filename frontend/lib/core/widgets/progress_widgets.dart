import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../theme/app_theme.dart';
import 'glass.dart';
import 'ios_widgets.dart';

/// Glass tile for the "My progress" dashboard: an icon, a headline value and
/// label on the left, an optional visual (ring, flame) on the right, and an
/// optional footer (progress bar) along the bottom.
class ProgressCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String value;
  final String label;
  final Widget? visual;
  final Widget? footer;
  final VoidCallback? onTap;

  const ProgressCard({
    super.key,
    required this.icon,
    required this.color,
    required this.value,
    required this.label,
    this.visual,
    this.footer,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final card = Semantics(
      container: true,
      label: '$label: $value',
      excludeSemantics: true,
      button: onTap != null,
      child: GlassSurface(
        radius: AppRadius.card,
        padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(icon, size: 18, color: color),
                      const SizedBox(height: AppSpacing.md),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          value,
                          maxLines: 1,
                          style: AppTypography.largeTitle.copyWith(
                            fontSize: 30,
                            height: 1.05,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.caption.copyWith(fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
                if (visual != null) ...[const SizedBox(width: 8), visual!],
              ],
            ),
            if (footer != null) ...[
              const SizedBox(height: AppSpacing.md),
              footer!,
            ],
          ],
        ),
      ),
    );
    return onTap == null ? card : AppTap(onTap: onTap, child: card);
  }
}

/// Circular progress ring with a gradient stroke and a centred label.
class ProgressRing extends StatelessWidget {
  /// 0..1.
  final double progress;
  final String label;
  final Color color;
  final double size;
  final double strokeWidth;

  const ProgressRing({
    super.key,
    required this.progress,
    required this.label,
    required this.color,
    this.size = 64,
    this.strokeWidth = 7.0,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: progress.clamp(0.0, 1.0)),
        duration: const Duration(milliseconds: 800),
        curve: Curves.easeOutCubic,
        builder: (context, t, _) => CustomPaint(
          painter: _RingPainter(t, color, AppColors.inkSoft, strokeWidth),
          child: Center(
            child: Text(
              label,
              style: AppTypography.headline.copyWith(fontSize: 15),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double t;
  final Color color;
  final Color track;
  final double stroke;
  _RingPainter(this.t, this.color, this.track, [this.stroke = 7.0]);

  @override
  void paint(Canvas canvas, Size size) {
    final arc = (Offset.zero & size).deflate(stroke / 2);
    canvas.drawArc(
      arc,
      0,
      math.pi * 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = track,
    );
    if (t <= 0) return;
    canvas.drawArc(
      arc,
      -math.pi / 2,
      math.pi * 2 * t,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = stroke
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.t != t || old.color != color || old.track != track;
}

/// A bar made of small rounded segments, filled up to [progress] (0..1).
class SegmentedBar extends StatelessWidget {
  final double progress;
  final int segments;
  final Color from;
  final Color to;
  final double height;

  const SegmentedBar({
    super.key,
    required this.progress,
    required this.from,
    required this.to,
    this.segments = 20,
    this.height = 10,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: progress.clamp(0.0, 1.0)),
      duration: const Duration(milliseconds: 800),
      curve: Curves.easeOutCubic,
      builder: (context, t, _) {
        final lit = t * segments;
        return SizedBox(
          height: height,
          child: Row(
            children: [
              for (var i = 0; i < segments; i++) ...[
                if (i > 0) const SizedBox(width: 2),
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: i < lit
                          ? Color.lerp(from, to, i / (segments - 1))
                          : AppColors.inkSoft,
                      borderRadius: BorderRadius.circular(2),
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Seven pills showing progress toward a weekly streak goal.
class WeekDots extends StatelessWidget {
  final int filled;
  final Color color;
  const WeekDots({super.key, required this.filled, required this.color});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var i = 0; i < 7; i++) ...[
          if (i > 0) const SizedBox(width: 4),
          Expanded(
            child: AnimatedContainer(
              duration: Duration(milliseconds: 300 + i * 70),
              curve: Curves.easeOut,
              height: 6,
              decoration: BoxDecoration(
                color: i < filled ? color : AppColors.inkSoft,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// A glowing flame for the streak card.
class FlameGlyph extends StatelessWidget {
  final bool lit;
  const FlameGlyph({super.key, required this.lit});

  @override
  Widget build(BuildContext context) {
    final colors = lit
        ? const [Color(0xFFFFC23C), Color(0xFFFF6A1F)]
        : [AppColors.textMuted, AppColors.textMuted];
    return SizedBox(
      width: 56,
      height: 56,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (lit)
            DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    const Color(0xFFFF8A2B).withValues(alpha: 0.38),
                    const Color(0x00FF8A2B),
                  ],
                ),
              ),
              child: const SizedBox.expand(),
            ),
          ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (r) => LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: colors,
            ).createShader(r),
            child: const Icon(CupertinoIcons.flame_fill, size: 44),
          ),
        ],
      ),
    );
  }
}
