import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../../../core/services/quiz/mcq_generation.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/glass.dart';
import '../../../core/widgets/ios_widgets.dart';

String optionLetter(int i) => String.fromCharCode(65 + i);

String formatQuizDate(DateTime d) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}

String formatQuizDuration(int seconds) {
  if (seconds <= 0) return 'Not timed';
  final m = seconds ~/ 60;
  final s = seconds % 60;
  if (m == 0) return '${s}s';
  if (s == 0) return '$m min';
  return '$m min ${s}s';
}

Color scoreColor(int percent) {
  if (percent >= 75) return AppColors.primary;
  if (percent >= 50) return AppColors.warning;
  return AppColors.error;
}

AppTone difficultyTone(int d) => switch (d) {
  1 => AppTone.success,
  3 => AppTone.danger,
  _ => AppTone.warning,
};

String difficultyName(int d) => difficultyLabel(d);

/// Frosted container used for grouped content on the quiz screens.
class QuizGlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? tint;

  const QuizGlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpacing.standard),
    this.tint,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: GlassSurface(padding: padding, tint: tint, child: child),
    );
  }
}

enum OptionVisual { idle, selected, correct, wrong, dimmed }

/// One answer choice. The same tile is used while answering (idle/selected)
/// and when reviewing (correct/wrong/dimmed).
class QuizOptionTile extends StatelessWidget {
  final int index;
  final String text;
  final OptionVisual visual;
  final VoidCallback? onTap;

  const QuizOptionTile({
    super.key,
    required this.index,
    required this.text,
    required this.visual,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final letter = optionLetter(index);
    final (bg, border, badgeBg, badgeFg, icon) = switch (visual) {
      OptionVisual.idle => (
        AppColors.glass,
        AppColors.glassEdge,
        AppColors.surfaceContainerLow,
        AppColors.textSecondary,
        null,
      ),
      OptionVisual.selected => (
        AppColors.softMint,
        AppColors.primary,
        AppColors.primary,
        CupertinoColors.white,
        null,
      ),
      OptionVisual.correct => (
        AppColors.successBg,
        AppColors.primary,
        AppColors.primary,
        CupertinoColors.white,
        CupertinoIcons.checkmark_circle_fill,
      ),
      OptionVisual.wrong => (
        AppColors.errorBg,
        AppColors.error,
        AppColors.error,
        CupertinoColors.white,
        CupertinoIcons.xmark_circle_fill,
      ),
      OptionVisual.dimmed => (
        AppColors.glass,
        AppColors.glassEdge,
        AppColors.surfaceContainerLow,
        AppColors.textMuted,
        null,
      ),
    };
    final emphasised =
        visual == OptionVisual.selected ||
        visual == OptionVisual.correct ||
        visual == OptionVisual.wrong;
    return Semantics(
      button: onTap != null,
      selected: visual == OptionVisual.selected,
      label: 'Option $letter: $text',
      child: AppTap(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.md,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(AppRadius.button),
            border: Border.all(color: border, width: emphasised ? 1.5 : 1),
          ),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: badgeBg,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  letter,
                  style: AppTypography.bodySecondary.copyWith(
                    fontWeight: FontWeight.w700,
                    color: badgeFg,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  text,
                  style: AppTypography.body.copyWith(
                    color: visual == OptionVisual.dimmed
                        ? AppColors.textMuted
                        : AppColors.textPrimary,
                  ),
                ),
              ),
              if (icon != null) ...[
                const SizedBox(width: AppSpacing.sm),
                Icon(
                  icon,
                  size: 22,
                  color: visual == OptionVisual.correct
                      ? AppColors.primary
                      : AppColors.error,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class QuizScoreRing extends StatelessWidget {
  final int percent;
  final double size;

  const QuizScoreRing({super.key, required this.percent, this.size = 104});

  @override
  Widget build(BuildContext context) {
    final color = scoreColor(percent);
    return Semantics(
      label: 'Score $percent percent',
      child: SizedBox(
        width: size,
        height: size,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: percent / 100),
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeOutCubic,
          builder: (context, v, _) => CustomPaint(
            painter: _RingPainter(progress: v, color: color),
            child: Center(
              child: Text(
                '$percent%',
                style: AppTypography.title1.copyWith(color: color),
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
  final Color color;

  _RingPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 10.0;
    final arcRect = (Offset.zero & size).deflate(stroke / 2);
    canvas.drawArc(
      arcRect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = AppColors.surfaceContainer,
    );
    if (progress <= 0) return;
    canvas.drawArc(
      arcRect,
      -math.pi / 2,
      math.pi * 2 * progress.clamp(0.0, 1.0),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress || old.color != color;
}
