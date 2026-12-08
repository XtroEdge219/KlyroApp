import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../theme/app_theme.dart';

/// Line icons for study topics, drawn as vector paths on a 24-unit grid
/// (2-unit round strokes, like the Lucide set). [TopicGlyph.of] picks one from
/// the topic name; the first glyph whose keyword appears in it wins, so more
/// specific glyphs come first ("Thermodynamics" is heat, not mechanics).
enum TopicGlyph {
  heat(Color(0xFFEA580C), ['thermo', 'heat', 'temperature']),
  gear(Color(0xFF475569), [
    'mechanic',
    'kinematic',
    'dynamic',
    'force',
    'motion',
    'momentum',
    'gravit',
    'machine',
  ]),
  bolt(Color(0xFFD97706), ['electric', 'circuit', 'current', 'voltage']),
  magnet(Color(0xFFE11D48), ['magnet']),
  battery(Color(0xFF16A34A), ['energy', 'power']),
  waves(Color(0xFF0284C7), ['wave', 'sound', 'acoustic', 'oscillat', 'vibrat']),
  eye(Color(0xFF7C3AED), ['optic', 'light', 'lens', 'reflect', 'refract']),
  atom(Color(0xFF0D9488), [
    'modern physics',
    'atom',
    'nuclear',
    'quantum',
    'radioactiv',
    'physics',
  ]),
  triangle(Color(0xFF4F46E5), ['geometr', 'trigonom', 'triangle', 'angle']),
  chart(Color(0xFF0891B2), ['statistic', 'probabil', 'graph']),
  sigma(Color(0xFF2563EB), [
    'algebra',
    'calculus',
    'integra',
    'differentia',
    'sequence',
    'series',
    'logarithm',
    'equation',
    'fraction',
    'number',
    'math',
  ]),
  dna(Color(0xFFDB2777), [
    'genetic',
    'dna',
    'evolution',
    'heredit',
    'biomolecul',
  ]),
  leaf(Color(0xFF16A34A), ['plant', 'photosynth', 'ecolog', 'environment']),
  heart(Color(0xFFE11D48), [
    'human',
    'respirat',
    'heart',
    'body',
    'health',
    'circulat',
    'digest',
  ]),
  cell(Color(0xFF0D9488), ['cell', 'microb', 'biolog']),
  flask(Color(0xFF7C3AED), ['chemi', 'reaction', 'acid', 'molecul', 'organic']),
  database(Color(0xFF0D9488), ['database', 'data structure']),
  network(Color(0xFF0284C7), ['network', 'internet']),
  shield(Color(0xFF16A34A), ['secur', 'cyber', 'encrypt']),
  chip(Color(0xFF475569), [
    'binary',
    'boolean',
    'logic',
    'architecture',
    'operating',
    'hardware',
  ]),
  code(Color(0xFF2563EB), ['program', 'algorithm', 'code', 'software']),
  book(Color(0xFF16A34A), []);

  /// Stroke colour in light mode; [TopicIcon] lightens it in dark mode.
  final Color color;
  final List<String> keywords;

  const TopicGlyph(this.color, this.keywords);

  static TopicGlyph of(String topic) {
    final t = topic.toLowerCase();
    for (final g in values) {
      if (g.keywords.any(t.contains)) return g;
    }
    return book;
  }
}

/// A topic's icon on a softly tinted rounded tile (decorative: the topic name
/// is always written next to it).
class TopicIcon extends StatelessWidget {
  final String topic;
  final double size;

  const TopicIcon(this.topic, {super.key, this.size = 32});

  @override
  Widget build(BuildContext context) {
    final glyph = TopicGlyph.of(topic);
    final dark = AppColors.dark;
    final ink = dark
        ? Color.lerp(glyph.color, const Color(0xFFFFFFFF), 0.3)!
        : glyph.color;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * 0.2),
        decoration: BoxDecoration(
          color: glyph.color.withValues(alpha: dark ? 0.22 : 0.12),
          borderRadius: BorderRadius.circular(size * 0.3),
        ),
        child: CustomPaint(painter: TopicGlyphPainter(glyph, ink)),
      ),
    );
  }
}

class TopicGlyphPainter extends CustomPainter {
  final TopicGlyph glyph;
  final Color color;

  const TopicGlyphPainter(this.glyph, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.shortestSide / 24;
    canvas.save();
    canvas.translate((size.width - 24 * k) / 2, (size.height - 24 * k) / 2);
    canvas.scale(k);

    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final thin = Paint.from(p)..strokeWidth = 1.6;
    final fill = Paint()..color = color;
    const c = Offset(12, 12);

    Path poly(List<double> xy, {bool close = false}) {
      final path = Path()..moveTo(xy[0], xy[1]);
      for (var i = 2; i < xy.length; i += 2) {
        path.lineTo(xy[i], xy[i + 1]);
      }
      if (close) path.close();
      return path;
    }

    void line(double x1, double y1, double x2, double y2, [Paint? paint]) =>
        canvas.drawLine(Offset(x1, y1), Offset(x2, y2), paint ?? p);

    switch (glyph) {
      case TopicGlyph.gear:
        final teeth = Paint.from(p)
          ..strokeWidth = 3.2
          ..strokeCap = StrokeCap.butt;
        for (var i = 0; i < 8; i++) {
          final d = Offset(
            math.cos(i * math.pi / 4),
            math.sin(i * math.pi / 4),
          );
          canvas.drawLine(c + d * 6.4, c + d * 9.8, teeth);
        }
        canvas.drawCircle(c, 6.6, p);
        canvas.drawCircle(c, 2.6, p);
      case TopicGlyph.bolt:
        canvas.drawPath(
          poly([13, 2, 3, 14, 12, 14, 11, 22, 21, 10, 12, 10], close: true),
          p,
        );
      case TopicGlyph.battery:
        canvas.drawRRect(
          RRect.fromLTRBR(2, 7, 18, 17, const Radius.circular(2.5)),
          p,
        );
        line(21.5, 10.5, 21.5, 13.5);
        canvas.drawPath(poly([11, 9, 8, 12, 12, 12, 9, 15]), thin);
      case TopicGlyph.waves:
        for (final y in [6.5, 12.0, 17.5]) {
          final path = Path()..moveTo(2, y);
          for (var x = 2.5; x <= 22; x += 0.5) {
            path.lineTo(x, y - 1.6 * math.sin((x - 2) / 10 * 2 * math.pi));
          }
          canvas.drawPath(path, p);
        }
      case TopicGlyph.eye:
        canvas.drawPath(
          Path()
            ..moveTo(2, 12)
            ..quadraticBezierTo(12, 2, 22, 12)
            ..quadraticBezierTo(12, 22, 2, 12)
            ..close(),
          p,
        );
        canvas.drawCircle(c, 3, p);
      case TopicGlyph.heat:
        canvas.drawPath(
          Path()
            ..moveTo(14, 14.8)
            ..lineTo(14, 4.5)
            ..arcToPoint(
              const Offset(10, 4.5),
              radius: const Radius.circular(2),
              clockwise: false,
            )
            ..lineTo(10, 14.8)
            ..arcToPoint(
              const Offset(14, 14.8),
              radius: const Radius.circular(3.5),
              largeArc: true,
              clockwise: false,
            ),
          p,
        );
        line(12, 9, 12, 15, thin);
      case TopicGlyph.magnet:
        canvas.drawPath(
          Path()
            ..moveTo(4, 3)
            ..lineTo(4, 12)
            ..arcToPoint(
              const Offset(20, 12),
              radius: const Radius.circular(8),
              clockwise: false,
            )
            ..lineTo(20, 3)
            ..moveTo(9, 3)
            ..lineTo(9, 12)
            ..arcToPoint(
              const Offset(15, 12),
              radius: const Radius.circular(3),
              clockwise: false,
            )
            ..lineTo(15, 3),
          p,
        );
        line(4, 3, 9, 3);
        line(15, 3, 20, 3);
        line(4, 7.5, 9, 7.5);
        line(15, 7.5, 20, 7.5);
      case TopicGlyph.atom:
        for (final a in [0.0, math.pi / 3, 2 * math.pi / 3]) {
          canvas.save();
          canvas.translate(12, 12);
          canvas.rotate(a);
          canvas.drawOval(
            Rect.fromCenter(center: Offset.zero, width: 21, height: 8),
            thin,
          );
          canvas.restore();
        }
        canvas.drawCircle(c, 1.8, fill);
      case TopicGlyph.triangle:
        canvas.drawPath(poly([4, 20, 4, 4, 20, 20], close: true), p);
        canvas.drawPath(poly([4, 15, 9, 15, 9, 20]), thin);
      case TopicGlyph.chart:
        canvas.drawPath(poly([3, 3, 3, 21, 21, 21]), p);
        line(8, 17, 8, 12);
        line(13, 17, 13, 6);
        line(18, 17, 18, 9.5);
      case TopicGlyph.sigma:
        canvas.drawPath(
          poly([18, 7, 18, 4, 6, 4, 12, 12, 6, 20, 18, 20, 18, 17]),
          p,
        );
      case TopicGlyph.dna:
        final a = Path()..moveTo(12, 2);
        final b = Path()..moveTo(12, 2);
        double x(double y) => 5 * math.sin((y - 2) / 20 * 2 * math.pi);
        for (var y = 2.5; y <= 22; y += 0.5) {
          a.lineTo(12 + x(y), y);
          b.lineTo(12 - x(y), y);
        }
        canvas.drawPath(a, p);
        canvas.drawPath(b, p);
        for (final y in [5.0, 7.0, 9.0, 15.0, 17.0, 19.0]) {
          final w = x(y).abs() - 1.4;
          if (w > 0) line(12 - w, y, 12 + w, y, thin);
        }
      case TopicGlyph.leaf:
        canvas.drawPath(
          Path()
            ..moveTo(5, 19)
            ..quadraticBezierTo(3, 4, 20, 4)
            ..quadraticBezierTo(20, 21, 5, 19)
            ..close(),
          p,
        );
        line(3, 21, 14, 10);
      case TopicGlyph.heart:
        canvas.drawPath(
          Path()
            ..moveTo(12, 20.5)
            ..cubicTo(5, 15.5, 2, 12, 2, 8.5)
            ..cubicTo(2, 5.5, 4.5, 3.5, 7, 3.5)
            ..cubicTo(9, 3.5, 11, 5, 12, 6.5)
            ..cubicTo(13, 5, 15, 3.5, 17, 3.5)
            ..cubicTo(19.5, 3.5, 22, 5.5, 22, 8.5)
            ..cubicTo(22, 12, 19, 15.5, 12, 20.5)
            ..close(),
          p,
        );
        canvas.drawPath(
          poly([5, 11.5, 8.5, 11.5, 10.5, 8.5, 13, 14.5, 15, 11.5, 19, 11.5]),
          thin,
        );
      case TopicGlyph.cell:
        canvas.drawCircle(c, 9.5, p);
        canvas.drawCircle(const Offset(10, 10.5), 3, p);
        canvas.drawCircle(const Offset(16, 15.5), 1.3, fill);
        canvas.drawCircle(const Offset(15.5, 7.5), 1, fill);
        canvas.drawCircle(const Offset(8.5, 16.5), 1, fill);
      case TopicGlyph.flask:
        canvas.drawPath(
          Path()
            ..moveTo(9.5, 3)
            ..lineTo(9.5, 9.5)
            ..lineTo(4.3, 18.4)
            ..quadraticBezierTo(3.5, 21, 6, 21)
            ..lineTo(18, 21)
            ..quadraticBezierTo(20.5, 21, 19.7, 18.4)
            ..lineTo(14.5, 9.5)
            ..lineTo(14.5, 3),
          p,
        );
        line(8, 3, 16, 3);
        line(6.6, 15, 17.4, 15, thin);
      case TopicGlyph.database:
        canvas.drawOval(Rect.fromLTRB(3, 2, 21, 8), p);
        line(3, 5, 3, 19);
        line(21, 5, 21, 19);
        canvas.drawArc(Rect.fromLTRB(3, 9, 21, 15), 0, math.pi, false, p);
        canvas.drawArc(Rect.fromLTRB(3, 16, 21, 22), 0, math.pi, false, p);
      case TopicGlyph.network:
        canvas.drawCircle(const Offset(12, 5), 2.5, p);
        canvas.drawCircle(const Offset(5, 19), 2.5, p);
        canvas.drawCircle(const Offset(19, 19), 2.5, p);
        line(12, 7.5, 12, 12);
        canvas.drawPath(poly([5, 16.5, 5, 12, 19, 12, 19, 16.5]), p);
      case TopicGlyph.shield:
        canvas.drawPath(
          Path()
            ..moveTo(12, 2.5)
            ..cubicTo(14.5, 4.5, 17, 5, 20, 5)
            ..lineTo(20, 13)
            ..cubicTo(20, 18, 16, 20.5, 12, 22)
            ..cubicTo(8, 20.5, 4, 18, 4, 13)
            ..lineTo(4, 5)
            ..cubicTo(7, 5, 9.5, 4.5, 12, 2.5)
            ..close(),
          p,
        );
        canvas.drawPath(poly([9, 12, 11, 14, 15, 10]), p);
      case TopicGlyph.chip:
        canvas.drawRRect(
          RRect.fromLTRBR(5, 5, 19, 19, const Radius.circular(2)),
          p,
        );
        canvas.drawRRect(
          RRect.fromLTRBR(9, 9, 15, 15, const Radius.circular(1)),
          thin,
        );
        for (final v in [9.0, 15.0]) {
          line(v, 2, v, 5);
          line(v, 19, v, 22);
          line(2, v, 5, v);
          line(19, v, 22, v);
        }
      case TopicGlyph.code:
        canvas.drawPath(poly([8, 7, 3, 12, 8, 17]), p);
        canvas.drawPath(poly([16, 7, 21, 12, 16, 17]), p);
        line(14, 5, 10, 19);
      case TopicGlyph.book:
        canvas.drawPath(
          Path()
            ..moveTo(2, 4)
            ..lineTo(8, 4)
            ..quadraticBezierTo(12, 4, 12, 8)
            ..lineTo(12, 21)
            ..quadraticBezierTo(12, 18, 9, 18)
            ..lineTo(2, 18)
            ..close()
            ..moveTo(22, 4)
            ..lineTo(16, 4)
            ..quadraticBezierTo(12, 4, 12, 8)
            ..lineTo(12, 21)
            ..quadraticBezierTo(12, 18, 15, 18)
            ..lineTo(22, 18)
            ..close(),
          p,
        );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(TopicGlyphPainter old) =>
      old.glyph != glyph || old.color != color;
}
