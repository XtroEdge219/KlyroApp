import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../theme/app_theme.dart';

/// Onboarding illustration for the permissions step: a phone scanning a page
/// (camera), an AI badge on the page and a reminder bell. Brand-green with
/// neutrals from the theme tokens, so it follows light and dark mode.
class PermissionsArt extends StatelessWidget {
  final double width;
  const PermissionsArt({super.key, this.width = 240});

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox(
        width: width,
        height: width * 220 / 240,
        child: CustomPaint(
          painter: _PermissionsArtPainter(
            paper: AppColors.dark
                ? const Color(0xFF26332D)
                : const Color(0xFFFFFFFF),
            ink: AppColors.textMuted,
          ),
        ),
      ),
    );
  }
}

class _PermissionsArtPainter extends CustomPainter {
  final Color paper;
  final Color ink;
  const _PermissionsArtPainter({required this.paper, required this.ink});

  static const _green = AppColors.primary;
  static const _amber = Color(0xFFF5B301);
  static const _bezel = Color(0xFF1E2A2B);
  static const _rim = Color(0xFF8ED6C3);

  @override
  void paint(Canvas canvas, Size size) {
    // Designed on a 240 x 220 grid.
    canvas.save();
    canvas.scale(size.width / 240);

    Paint fill(Color c) => Paint()..color = c;
    Paint stroke(Color c, double w) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // ── Page behind the phone, tilted ──
    canvas.save();
    canvas.translate(150, 98);
    canvas.rotate(5 * math.pi / 180);
    final page = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: 104, height: 144),
      const Radius.circular(8),
    );
    canvas.drawShadow(Path()..addRRect(page), const Color(0x55000000), 6, false);
    canvas.drawRRect(page, fill(paper));
    canvas.drawRRect(page, stroke(ink.withValues(alpha: 0.45), 1.2));
    // Folded corner.
    final fold = Path()
      ..moveTo(26, -72)
      ..lineTo(52, -46)
      ..lineTo(34, -46)
      ..quadraticBezierTo(26, -46, 26, -54)
      ..close();
    canvas.drawPath(fold, fill(_green.withValues(alpha: 0.22)));
    canvas.drawPath(fold, stroke(ink.withValues(alpha: 0.4), 1));
    // Heading lines and a small diagram.
    for (var i = 0; i < 3; i++) {
      canvas.drawLine(
        Offset(-14, -58.0 + i * 7),
        Offset(i == 1 ? 12 : 22, -58.0 + i * 7),
        stroke(ink.withValues(alpha: 0.5), 1.4),
      );
    }
    canvas.drawCircle(const Offset(6, -14), 15, stroke(_green, 1.4));
    canvas.drawCircle(const Offset(-8, -8), 13, stroke(_green, 1.4));
    for (var i = 0; i < 4; i++) {
      canvas.drawLine(
        Offset(-14, 18.0 + i * 7),
        Offset(i.isEven ? 36 : 24, 18.0 + i * 7),
        stroke(ink.withValues(alpha: 0.4), 1.4),
      );
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-14, 50, 36, 8),
        const Radius.circular(3),
      ),
      fill(_green.withValues(alpha: 0.35)),
    );
    canvas.restore();

    // ── Phone ──
    final phone = RRect.fromRectAndRadius(
      const Rect.fromLTWH(30, 22, 92, 178),
      const Radius.circular(18),
    );
    canvas.drawShadow(Path()..addRRect(phone), const Color(0x66000000), 10, false);
    canvas.drawRRect(phone, fill(_bezel));
    canvas.drawRRect(phone, stroke(_rim, 3.5));
    // Notch.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(60, 28, 32, 6),
        const Radius.circular(3),
      ),
      fill(const Color(0xFF0B1213)),
    );
    // Viewfinder.
    final screen = RRect.fromRectAndRadius(
      const Rect.fromLTWH(37, 40, 78, 112),
      const Radius.circular(8),
    );
    canvas.drawRRect(screen, fill(const Color(0xFF8E9A9C)));
    // The page being scanned.
    final scanned = RRect.fromRectAndRadius(
      const Rect.fromLTWH(50, 62, 52, 66),
      const Radius.circular(3),
    );
    canvas.drawRRect(scanned, fill(const Color(0xFFF4F8F7)));
    for (var i = 0; i < 4; i++) {
      canvas.drawLine(
        Offset(56, 96.0 + i * 6),
        Offset(i.isEven ? 94 : 84, 96.0 + i * 6),
        stroke(const Color(0xFF9AA8A6), 1.2),
      );
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(56, 68, 18, 12),
        const Radius.circular(2),
      ),
      fill(_green.withValues(alpha: 0.35)),
    );
    // Corner brackets.
    final b = stroke(_green, 3);
    const l = 9.0;
    for (final c in const [
      Offset(46, 58),
      Offset(106, 58),
      Offset(46, 134),
      Offset(106, 134),
    ]) {
      final dx = c.dx < 76 ? 1.0 : -1.0;
      final dy = c.dy < 96 ? 1.0 : -1.0;
      canvas.drawPath(
        Path()
          ..moveTo(c.dx, c.dy + dy * l)
          ..lineTo(c.dx, c.dy)
          ..lineTo(c.dx + dx * l, c.dy),
        b,
      );
    }
    // Success badge.
    canvas.drawCircle(const Offset(76, 100), 14, fill(_green));
    canvas.drawCircle(const Offset(76, 100), 14, stroke(const Color(0xFFFFFFFF), 2));
    canvas.drawPath(
      Path()
        ..moveTo(69, 100)
        ..lineTo(74.5, 105.5)
        ..lineTo(84, 94.5),
      stroke(const Color(0xFFFFFFFF), 3),
    );
    // Camera controls.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(37, 152, 78, 42),
        const Radius.circular(8),
      ),
      fill(const Color(0xFF263233)),
    );
    canvas.drawCircle(const Offset(76, 173), 12, stroke(const Color(0xFFFFFFFF), 2.5));
    canvas.drawCircle(const Offset(76, 173), 8, fill(const Color(0xFFFFFFFF)));
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(46, 166, 14, 14),
        const Radius.circular(3),
      ),
      fill(const Color(0xFF7F8C8E)),
    );
    canvas.drawCircle(const Offset(106, 173), 5, stroke(const Color(0xFFB8C4C6), 1.5));

    // ── AI badge: scalloped seal ──
    const ai = Offset(138, 104);
    final seal = Path();
    const petals = 10;
    for (var i = 0; i < 360; i += 4) {
      final a = i * math.pi / 180;
      final r = 16 + 2.2 * math.cos(petals * a);
      final p = ai + Offset(math.cos(a), math.sin(a)) * r;
      i == 0 ? seal.moveTo(p.dx, p.dy) : seal.lineTo(p.dx, p.dy);
    }
    seal.close();
    canvas.drawShadow(seal, const Color(0x55000000), 4, false);
    canvas.drawPath(seal, fill(_green));
    final ai1 = TextPainter(
      text: const TextSpan(
        text: 'AI',
        style: TextStyle(
          color: Color(0xFFFFFFFF),
          fontSize: 14,
          fontWeight: FontWeight.w800,
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    ai1.paint(canvas, ai - Offset(ai1.width / 2, ai1.height / 2));

    // ── Reminder bell with a soft glow ──
    const c = Offset(200, 134);
    canvas.drawCircle(
      c,
      26,
      Paint()
        ..shader = RadialGradient(
          colors: [_amber.withValues(alpha: 0.42), _amber.withValues(alpha: 0)],
        ).createShader(Rect.fromCircle(center: c, radius: 26)),
    );
    canvas.drawCircle(c, 21, fill(paper));
    canvas.drawCircle(c, 21, stroke(_amber.withValues(alpha: 0.55), 1.2));
    final bell = Path()
      ..moveTo(c.dx - 11, c.dy + 8)
      ..lineTo(c.dx - 8, c.dy + 5)
      ..cubicTo(c.dx - 8, c.dy - 1, c.dx - 9, c.dy - 3, c.dx - 9, c.dy - 5)
      ..cubicTo(c.dx - 9, c.dy - 15, c.dx + 9, c.dy - 15, c.dx + 9, c.dy - 5)
      ..cubicTo(c.dx + 9, c.dy - 3, c.dx + 8, c.dy - 1, c.dx + 8, c.dy + 5)
      ..lineTo(c.dx + 11, c.dy + 8)
      ..close();
    canvas.drawPath(bell, fill(_amber));
    canvas.drawPath(bell, stroke(const Color(0xFFC98F00), 1));
    canvas.drawCircle(c + const Offset(0, 11.5), 3, fill(const Color(0xFFC98F00)));
    canvas.drawCircle(c + const Offset(0, -15), 2, fill(_amber));
    // Sparks.
    final spark = stroke(_amber, 2);
    canvas.drawLine(const Offset(224, 100), const Offset(230, 94), spark);
    canvas.drawLine(const Offset(230, 112), const Offset(237, 110), spark);
    canvas.drawLine(const Offset(214, 94), const Offset(216, 86), spark);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_PermissionsArtPainter old) =>
      old.paper != paper || old.ink != ink;
}
