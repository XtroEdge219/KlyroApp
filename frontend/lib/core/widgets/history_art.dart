import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../theme/app_theme.dart';

/// Empty-state illustration: a ring-bound notebook with a "history" clock,
/// a second page peeking out behind it. Drawn from theme tokens so it works
/// in light and dark mode.
class HistoryArt extends StatelessWidget {
  final double size;
  const HistoryArt({super.key, this.size = 128});

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: _HistoryArtPainter(AppColors.textMuted)),
      ),
    );
  }
}

class _HistoryArtPainter extends CustomPainter {
  final Color ink;
  const _HistoryArtPainter(this.ink);

  @override
  void paint(Canvas canvas, Size size) {
    // Design on a 120 x 120 grid.
    final k = size.width / 120;
    canvas.save();
    canvas.scale(k);

    Paint fill(double a) => Paint()..color = ink.withValues(alpha: a);
    Paint line(double a, double w) => Paint()
      ..color = ink.withValues(alpha: a)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Page behind, tilted.
    canvas.save();
    canvas.translate(64, 60);
    canvas.rotate(9 * math.pi / 180);
    final back = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: 78, height: 96),
      const Radius.circular(14),
    );
    canvas.drawRRect(back, fill(0.10));
    canvas.drawRRect(back, line(0.16, 1));
    canvas.restore();

    // Notebook cover.
    final cover = RRect.fromRectAndRadius(
      const Rect.fromLTWH(20, 12, 80, 96),
      const Radius.circular(14),
    );
    canvas.drawShadow(
      Path()..addRRect(cover),
      const Color(0x66000000),
      6,
      false,
    );
    canvas.drawRRect(cover, fill(0.26));
    canvas.drawRRect(cover, line(0.30, 1));

    // Binding rings, crossing the left edge.
    for (var i = 0; i < 5; i++) {
      final y = 30.0 + i * 15;
      canvas.drawLine(Offset(12, y), Offset(27, y), line(0.55, 3));
    }

    // History glyph: an anticlockwise arrow around clock hands.
    const c = Offset(64, 60);
    const r = 19.0;
    const start = 225 * math.pi / 180;
    const sweep = 300 * math.pi / 180;
    final glyph = line(0.9, 3);
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      start,
      sweep,
      false,
      glyph,
    );
    // Arrow head at the start of the arc, pointing back along the curve.
    final tip = c + Offset(math.cos(start), math.sin(start)) * r;
    final back0 = Offset(math.sin(start), -math.cos(start)); // reverse tangent
    for (final turn in const [0.75, -0.75]) {
      final a = math.atan2(back0.dy, back0.dx) + math.pi + turn;
      canvas.drawLine(tip, tip + Offset(math.cos(a), math.sin(a)) * 8, glyph);
    }
    canvas.drawLine(c, c + const Offset(0, -10), glyph);
    canvas.drawLine(c, c + const Offset(7, 5), glyph);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_HistoryArtPainter old) => old.ink != ink;
}
