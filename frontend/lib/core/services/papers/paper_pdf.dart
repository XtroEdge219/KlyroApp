/// Printable PDFs of question papers, answer keys, question sets and a
/// student's marked answers: A4, section per question type, numbered
/// questions with marks, page numbers.
library;

import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter/services.dart' show rootBundle;
import 'package:syncfusion_flutter_pdf/pdf.dart';

import 'question_models.dart';

/// The bundled DejaVu Sans faces (Unicode and maths symbols print correctly).
class PdfFontData {
  final List<int> regular;
  final List<int> bold;
  const PdfFontData(this.regular, this.bold);

  static Future<PdfFontData>? _cached;

  static Future<PdfFontData> load() => _cached ??= () async {
    final r = await rootBundle.load('assets/fonts/DejaVuSans.ttf');
    final b = await rootBundle.load('assets/fonts/DejaVuSans-Bold.ttf');
    return PdfFontData(r.buffer.asUint8List(), b.buffer.asUint8List());
  }();
}

/// Who the PDF is for decides what it shows.
enum PdfKind {
  /// Questions only, with a candidate line (for printing and sitting).
  paper,

  /// Answers and marking notes only.
  answerKey,

  /// Questions with their answers underneath (revision copy).
  withAnswers,

  /// A student's answers next to the right / AI answers, with marks.
  report,
}

class PaperPdf {
  PaperPdf._();

  /// Swappable in tests.
  static Future<PdfFontData> Function() fonts = PdfFontData.load;

  /// The teacher's question paper.
  static Future<Uint8List> questionPaper(QuestionPaper p) =>
      _build(_Doc.fromPaper(p, PdfKind.paper));

  /// The paper's answer key (a separate file to keep away from students).
  static Future<Uint8List> answerKey(QuestionPaper p) =>
      _build(_Doc.fromPaper(p, PdfKind.answerKey));

  /// A student's question set, with answers when [answers].
  static Future<Uint8List> questionSet(QuestionSet s, {bool answers = true}) =>
      _build(_Doc.fromSet(s, answers ? PdfKind.withAnswers : PdfKind.paper));

  /// A student's submitted answers compared with the right answers.
  static Future<Uint8List> report(QuestionSet s) =>
      _build(_Doc.fromSet(s, PdfKind.report));

  /// "Physics Unit 3 - Answer key.pdf" (characters files cannot hold removed).
  static String fileName(String title, [String suffix = '']) {
    final base = title
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final name = base.isEmpty ? 'Questions' : base;
    final clipped = name.length > 80 ? name.substring(0, 80).trim() : name;
    return '$clipped${suffix.isEmpty ? '' : ' - $suffix'}.pdf';
  }

  static Future<Uint8List> _build(_Doc d) async {
    final data = await fonts();
    final w = _Writer(data, d);
    try {
      w.write();
      return Uint8List.fromList(await w.doc.save());
    } finally {
      w.doc.dispose();
    }
  }
}

/// What goes on the pages, independent of where it came from.
class _Doc {
  final PdfKind kind;
  final String school;
  final String title;
  final List<String> meta;
  final int? minutes;
  final String instructions;
  final List<QuestionItem> items;
  final Map<String, StudentAnswer> answers;
  final Map<String, AnswerMark> marks;
  final String footer;

  /// Name / roll no. / date line (printed papers only).
  final bool candidate;

  const _Doc({
    required this.kind,
    this.school = '',
    required this.title,
    this.meta = const [],
    this.minutes,
    this.instructions = '',
    required this.items,
    this.answers = const {},
    this.marks = const {},
    required this.footer,
    this.candidate = false,
  });

  factory _Doc.fromPaper(QuestionPaper p, PdfKind kind) => _Doc(
    kind: kind,
    school: p.schoolName,
    title: p.title,
    meta: [
      if (p.subject.isNotEmpty) p.subject,
      if (p.grade.isNotEmpty) p.grade,
      if (p.chapter.isNotEmpty) p.chapter,
    ],
    minutes: p.durationMinutes > 0 ? p.durationMinutes : null,
    instructions: kind == PdfKind.paper ? p.instructions : '',
    items: _ordered(p.items),
    footer: kind == PdfKind.answerKey ? '${p.title} · Answer key' : p.title,
    candidate: kind == PdfKind.paper,
  );

  factory _Doc.fromSet(QuestionSet s, PdfKind kind) => _Doc(
    kind: kind,
    title: s.title,
    meta: [
      if (s.subject.isNotEmpty) s.subject,
      if (s.sourceNames.isNotEmpty) 'From ${s.sourceNames.join(', ')}',
    ],
    items: _ordered(s.items),
    answers: s.studentAnswers,
    marks: s.evaluation,
    footer: kind == PdfKind.report ? '${s.title} · My answers' : s.title,
  );

  static List<QuestionItem> _ordered(List<QuestionItem> items) => [
    for (final t in QuestionType.values) ...ofType(items, t),
  ];

  int get total => items.fold(0, (s, q) => s + q.effectiveMarks);
}

/// Lays text out top to bottom, starting a new page when a block does not fit.
class _Writer {
  final _Doc d;
  final PdfDocument doc = PdfDocument();
  late final PdfTrueTypeFont body, bodyBold, small, smallBold, h1, h2, tiny;
  late PdfPage page;
  late double width;
  late double height;
  double y = 0;

  static final ink = PdfColor(17, 24, 39);
  static final muted = PdfColor(75, 85, 99);
  static final faint = PdfColor(156, 163, 175);
  static final rule = PdfColor(209, 213, 219);
  static final fill = PdfColor(243, 244, 246);
  static final brand = PdfColor(0, 107, 44);
  static final brandFill = PdfColor(232, 245, 236);
  static final bad = PdfColor(185, 28, 28);
  static final badFill = PdfColor(254, 242, 242);
  static final partly = PdfColor(161, 98, 7);
  static final partlyFill = PdfColor(254, 249, 231);

  static const _gap = 8.0;
  static const _num = 26.0; // question number column
  static const _marksCol = 40.0;

  _Writer(PdfFontData f, this.d) {
    body = PdfTrueTypeFont(f.regular, 10.5);
    bodyBold = PdfTrueTypeFont(f.bold, 10.5);
    small = PdfTrueTypeFont(f.regular, 9);
    smallBold = PdfTrueTypeFont(f.bold, 9);
    h1 = PdfTrueTypeFont(f.bold, 17);
    h2 = PdfTrueTypeFont(f.bold, 12);
    tiny = PdfTrueTypeFont(f.regular, 8);
  }

  PdfBrush _b(PdfColor c) => PdfSolidBrush(c);
  PdfPen _p(PdfColor c, [double w = 0.6]) => PdfPen(c, width: w);

  void write() {
    doc.documentInformation.title = d.title;
    doc.documentInformation.creator = 'StudyBuddy';
    doc.pageSettings.size = PdfPageSize.a4;
    doc.pageSettings.margins.left = 54;
    doc.pageSettings.margins.right = 54;
    doc.pageSettings.margins.top = 48;
    doc.pageSettings.margins.bottom = 20;
    _footer();
    _newPage();
    _header();
    if (d.kind == PdfKind.report) _summary();
    var section = 0;
    for (final t in QuestionType.values) {
      final qs = ofType(d.items, t);
      if (qs.isEmpty) continue;
      _section(section++, t, qs);
      var n = 0;
      if (d.kind == PdfKind.answerKey && t == QuestionType.mcq) {
        _quickKey(qs);
      }
      for (final q in qs) {
        n++;
        switch (d.kind) {
          case PdfKind.paper:
            _question(n, q);
          case PdfKind.withAnswers:
            _question(n, q, showCorrect: true);
            if (!q.isMcq) _answerBox('Answer', q.answer, brandFill, brand);
          case PdfKind.answerKey:
            _keyEntry(n, q);
          case PdfKind.report:
            _reportEntry(n, q);
        }
        y += _gap + 4;
      }
      y += _gap;
    }
    if (d.items.isEmpty) {
      _text('No questions yet.', body, color: muted);
    }
  }

  // ---- page furniture -----------------------------------------------------

  void _footer() {
    final size = doc.pageSettings.size;
    final w = size.width - 108;
    final el = PdfPageTemplateElement(Rect.fromLTWH(0, 0, w, 28));
    el.graphics.drawLine(_p(rule, 0.5), const Offset(0, 4), Offset(w, 4));
    el.graphics.drawString(
      _oneLine(d.footer, 70),
      tiny,
      brush: _b(faint),
      bounds: Rect.fromLTWH(0, 9, w * 0.7, 12),
    );
    final field = PdfCompositeField(
      font: tiny,
      brush: _b(faint),
      text: 'Page {0} of {1}',
      fields: <PdfAutomaticField>[
        PdfPageNumberField(font: tiny, brush: _b(faint)),
        PdfPageCountField(font: tiny, brush: _b(faint)),
      ],
    );
    field.bounds = Rect.fromLTWH(0, 9, w, 12);
    field.stringFormat = PdfStringFormat(alignment: PdfTextAlignment.right);
    field.draw(el.graphics);
    doc.template.bottom = el;
  }

  void _newPage() {
    page = doc.pages.add();
    final s = page.getClientSize();
    width = s.width;
    height = s.height;
    y = 0;
  }

  double _room() => height - y;

  /// Starts a new page unless [h] points fit (blocks taller than a page are
  /// split by [_text] instead).
  void _ensure(double h) {
    if (h > _room() && y > 0 && h < height * 0.9) _newPage();
  }

  static PdfStringFormat _fmt([PdfTextAlignment align = PdfTextAlignment.left]) =>
      PdfStringFormat(
        alignment: align,
        lineSpacing: 1.5,
        wordWrap: PdfWordWrapType.word,
      );

  /// Height [s] takes when wrapped to [w] (same format it is drawn with).
  double _measure(String s, PdfFont f, double w) =>
      f.measureString(s, layoutArea: Size(w, 0), format: _fmt()).height;

  /// Draws wrapped text at [x] (relative to the left margin), flowing onto
  /// new pages when it is longer than what is left of this one.
  void _text(
    String s,
    PdfFont f, {
    double x = 0,
    double? w,
    PdfColor? color,
    double after = 0,
    PdfTextAlignment align = PdfTextAlignment.left,
  }) {
    final text = _clean(s);
    final ww = w ?? width - x;
    final h = _measure(text, f, ww);
    _ensure(h);
    if (h <= _room()) {
      page.graphics.drawString(
        text,
        f,
        brush: _b(color ?? ink),
        bounds: Rect.fromLTWH(x, y, ww, h + 4),
        format: _fmt(align),
      );
      y += h + after;
      return;
    }
    final res = PdfTextElement(
      text: text,
      font: f,
      brush: _b(color ?? ink),
      format: _fmt(align),
    ).draw(
      page: page,
      bounds: Rect.fromLTWH(x, y, ww, _room()),
      format: PdfLayoutFormat(
        layoutType: PdfLayoutType.paginate,
        breakType: PdfLayoutBreakType.fitPage,
        paginateBounds: Rect.fromLTWH(x, 0, ww, height),
      ),
    );
    if (res != null) {
      page = res.page;
      y = res.bounds.bottom + after;
    }
  }

  static String _clean(String s) => s
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll('\t', '    ')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();

  static String _oneLine(String s, int max) {
    final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length > max ? '${t.substring(0, max - 1)}…' : t;
  }

  // ---- header -------------------------------------------------------------

  void _header() {
    if (d.school.trim().isNotEmpty) {
      _text(d.school.trim().toUpperCase(), smallBold,
          color: muted, align: PdfTextAlignment.center, after: 6);
    }
    _text(d.title, h1, align: PdfTextAlignment.center, after: 4);
    if (d.meta.isNotEmpty) {
      _text(d.meta.join('  ·  '), small,
          color: muted, align: PdfTextAlignment.center, after: 4);
    }
    final badge = switch (d.kind) {
      PdfKind.answerKey => 'ANSWER KEY',
      PdfKind.withAnswers => 'QUESTIONS WITH ANSWERS',
      PdfKind.report => 'MY ANSWERS · MARKED',
      PdfKind.paper => '',
    };
    if (badge.isNotEmpty) {
      y += 4;
      final bw = smallBold.measureString(badge).width + 20;
      final r = Rect.fromLTWH((width - bw) / 2, y, bw, 16);
      page.graphics.drawRectangle(brush: _b(brandFill), bounds: r);
      page.graphics.drawString(
        badge,
        smallBold,
        brush: _b(brand),
        bounds: r,
        format: PdfStringFormat(
          alignment: PdfTextAlignment.center,
          lineAlignment: PdfVerticalAlignment.middle,
        ),
      );
      y += 20;
    }
    y += 6;
    page.graphics.drawLine(_p(ink, 1.2), Offset(0, y), Offset(width, y));
    y += 6;
    final left = d.minutes == null ? '' : 'Time allowed: ${_duration(d.minutes!)}';
    final right = 'Total marks: ${d.total}';
    page.graphics.drawString(left, bodyBold,
        brush: _b(ink), bounds: Rect.fromLTWH(0, y, width / 2, 14));
    page.graphics.drawString(right, bodyBold,
        brush: _b(ink),
        bounds: Rect.fromLTWH(width / 2, y, width / 2, 14),
        format: PdfStringFormat(alignment: PdfTextAlignment.right));
    y += 18;
    page.graphics.drawLine(_p(ink, 0.5), Offset(0, y), Offset(width, y));
    y += 12;
    if (d.candidate) {
      _candidateLine();
    }
    if (d.instructions.trim().isNotEmpty) _instructions();
    y += 4;
  }

  static String _duration(int m) {
    if (m < 60) return '$m minutes';
    final h = m ~/ 60;
    final r = m % 60;
    final hs = '$h hour${h == 1 ? '' : 's'}';
    return r == 0 ? hs : '$hs $r minutes';
  }

  void _candidateLine() {
    final fields = ['Name', 'Roll no.', 'Date'];
    final cw = width / fields.length;
    for (var i = 0; i < fields.length; i++) {
      final x = i * cw;
      page.graphics.drawString('${fields[i]}:', small,
          brush: _b(muted), bounds: Rect.fromLTWH(x, y, cw, 12));
      final lx = x + small.measureString('${fields[i]}: ').width;
      page.graphics.drawLine(
          _p(faint, 0.5), Offset(lx, y + 11), Offset(x + cw - 14, y + 11));
    }
    y += 26;
  }

  void _instructions() {
    const pad = 10.0;
    final text = _clean(d.instructions);
    final inner = width - pad * 2;
    final h = _measure('Instructions', smallBold, inner) +
        4 +
        _measure(text, small, inner);
    _ensure(h + pad * 2);
    page.graphics.drawRectangle(
      pen: _p(rule, 0.5),
      brush: _b(fill),
      bounds: Rect.fromLTWH(0, y, width, h + pad * 2),
    );
    final top = y;
    y += pad;
    _text('Instructions', smallBold, x: pad, w: inner, color: ink, after: 4);
    _text(text, small, x: pad, w: inner, color: muted);
    y = top + h + pad * 2 + 10;
  }

  void _summary() {
    final scored = d.items.fold<double>(0, (s, q) {
      final a = d.answers[q.id];
      if (q.isMcq) return s + (a?.choice == q.correct ? q.effectiveMarks : 0);
      return s + (d.marks[q.id]?.marks ?? 0);
    });
    final mcqs = ofType(d.items, QuestionType.mcq);
    final right = mcqs.where((q) => d.answers[q.id]?.choice == q.correct).length;
    final pct = d.total == 0 ? 0 : (scored / d.total * 100).round();
    const h = 52.0;
    _ensure(h + 12);
    page.graphics.drawRectangle(
      pen: _p(brand, 0.6),
      brush: _b(brandFill),
      bounds: Rect.fromLTWH(0, y, width, h),
    );
    page.graphics.drawString('Score', small,
        brush: _b(brand), bounds: Rect.fromLTWH(12, y + 9, 200, 12));
    page.graphics.drawString(
        '${formatMarks(scored)} / ${d.total}  ($pct%)', h2,
        brush: _b(ink), bounds: Rect.fromLTWH(12, y + 24, 260, 18));
    final parts = [
      if (mcqs.isNotEmpty) 'MCQs: $right of ${mcqs.length} correct',
      if (d.items.any((q) => !q.isMcq))
        'Written answers: ${formatMarks(d.marks.values.fold(0.0, (s, m) => s + m.marks))} / ${d.items.where((q) => !q.isMcq).fold(0, (s, q) => s + q.effectiveMarks)}',
    ];
    page.graphics.drawString(parts.join('\n'), small,
        brush: _b(muted),
        bounds: Rect.fromLTWH(width / 2, y + 12, width / 2 - 12, 32),
        format: PdfStringFormat(alignment: PdfTextAlignment.right, lineSpacing: 3));
    y += h + 14;
  }

  // ---- sections and questions --------------------------------------------

  void _section(int index, QuestionType t, List<QuestionItem> qs) {
    final letter = String.fromCharCode(65 + index);
    final marks = qs.fold(0, (s, q) => s + q.effectiveMarks);
    final each = qs.first.effectiveMarks;
    final same = qs.every((q) => q.effectiveMarks == each);
    final label = same
        ? '${qs.length} × $each = $marks mark${marks == 1 ? '' : 's'}'
        : '$marks marks';
    _ensure(70);
    page.graphics.drawString('Section $letter  ·  ${t.sectionTitle}', h2,
        brush: _b(ink), bounds: Rect.fromLTWH(0, y, width - 140, 16));
    page.graphics.drawString(label, small,
        brush: _b(muted),
        bounds: Rect.fromLTWH(width - 140, y + 2, 140, 14),
        format: PdfStringFormat(alignment: PdfTextAlignment.right));
    y += 18;
    page.graphics.drawLine(_p(brand, 1.4), Offset(0, y), Offset(48, y));
    page.graphics.drawLine(_p(rule, 0.5), Offset(48, y), Offset(width, y));
    y += 12;
  }

  String _optLabel(int i) => '(${String.fromCharCode(97 + i)})';

  /// Option columns that fit the longest option on one line.
  int _optColumns(QuestionItem q, double w) {
    var widest = 0.0;
    for (var i = 0; i < q.options.length; i++) {
      // Measured as wide as it can print: bold, with a tick.
      final s = '${_optLabel(i)} ${_clean(q.options[i])}  ✓';
      if (s.contains('\n')) return 1;
      final m = bodyBold.measureString(s).width;
      if (m > widest) widest = m;
    }
    if (widest <= w / 4 - 10) return 4;
    if (widest <= w / 2 - 12) return 2;
    return 1;
  }

  /// Height of the options block; draws it when [draw].
  double _options(QuestionItem q, double x, double w,
      {bool draw = false, bool showCorrect = false, int? chosen}) {
    final cols = _optColumns(q, w);
    final cw = w / cols;
    var h = 0.0;
    var rowH = 0.0;
    for (var i = 0; i < q.options.length; i++) {
      final col = i % cols;
      if (col == 0 && i > 0) {
        h += rowH + 3;
        rowH = 0;
      }
      final right = showCorrect && i == q.correct;
      final wrong = chosen != null && chosen == i && i != q.correct;
      final mark = right ? '  ✓' : wrong ? '  ✗' : '';
      final s = '${_optLabel(i)} ${_clean(q.options[i])}$mark';
      final f = right ? bodyBold : body;
      final oh = _measure(s, f, cw - 8);
      if (draw) {
        page.graphics.drawString(s, f,
            brush: _b(right ? brand : wrong ? bad : ink),
            bounds: Rect.fromLTWH(x + col * cw, y + h, cw - 8, oh + 4),
            format: _fmt());
      }
      if (oh > rowH) rowH = oh;
    }
    return h + rowH;
  }

  /// "12." and the question, with "[2]" on the right; MCQ options below.
  void _question(int n, QuestionItem q,
      {bool showCorrect = false, int? chosen, String marks = ''}) {
    final tx = _num;
    final tw = width - _num - _marksCol;
    final text = _clean(q.text);
    final th = _measure(text, body, tw);
    final oh = q.isMcq ? _options(q, tx, width - tx) + 6 : 0.0;
    _ensure(th + oh);
    page.graphics.drawString('$n.', bodyBold,
        brush: _b(ink), bounds: Rect.fromLTWH(0, y, _num, 14));
    page.graphics.drawString(
        marks.isEmpty ? '[${q.effectiveMarks}]' : marks, small,
        brush: _b(muted),
        bounds: Rect.fromLTWH(width - _marksCol, y + 1, _marksCol, 12),
        format: PdfStringFormat(alignment: PdfTextAlignment.right));
    _text(text, body, x: tx, w: tw);
    if (q.isMcq) {
      y += 6;
      final h = _options(q, tx, width - tx);
      _ensure(h);
      _options(q, tx, width - tx,
          draw: true, showCorrect: showCorrect, chosen: chosen);
      y += h;
    }
  }

  /// A tinted box with a small heading, flowing across pages if long.
  void _answerBox(String label, String text, PdfColor bg, PdfColor accent,
      {String trailing = ''}) {
    const pad = 8.0;
    final x = _num;
    final inner = width - x - pad * 2;
    final body0 = text.trim().isEmpty ? '—' : _clean(text);
    final h = 12 + 3 + _measure(body0, small, inner);
    y += 6;
    _ensure(h + pad * 2);
    if (h + pad * 2 <= _room()) {
      page.graphics.drawRectangle(
          brush: _b(bg), bounds: Rect.fromLTWH(x, y, width - x, h + pad * 2));
      page.graphics.drawRectangle(
          brush: _b(accent), bounds: Rect.fromLTWH(x, y, 2, h + pad * 2));
    }
    y += pad;
    page.graphics.drawString(label, smallBold,
        brush: _b(accent), bounds: Rect.fromLTWH(x + pad, y, inner, 12));
    if (trailing.isNotEmpty) {
      page.graphics.drawString(trailing, smallBold,
          brush: _b(accent),
          bounds: Rect.fromLTWH(x + pad, y, inner, 12),
          format: PdfStringFormat(alignment: PdfTextAlignment.right));
    }
    y += 15;
    _text(body0, small, x: x + pad, w: inner, color: ink);
    y += pad;
  }

  // ---- answer key ---------------------------------------------------------

  /// A compact grid: "1  b    2  d    3  a …".
  void _quickKey(List<QuestionItem> qs) {
    const cols = 8;
    final cw = width / cols;
    _text('Quick key', smallBold, color: muted, after: 4);
    for (var i = 0; i < qs.length; i += cols) {
      _ensure(18);
      for (var c = 0; c < cols && i + c < qs.length; c++) {
        final q = qs[i + c];
        final r = Rect.fromLTWH(c * cw, y, cw - 4, 16);
        page.graphics.drawRectangle(brush: _b(fill), bounds: r);
        page.graphics.drawString(
            '${i + c + 1}.  ${String.fromCharCode(97 + q.correct)}', smallBold,
            brush: _b(ink),
            bounds: r,
            format: PdfStringFormat(
                alignment: PdfTextAlignment.center,
                lineAlignment: PdfVerticalAlignment.middle));
      }
      y += 20;
    }
    y += 10;
  }

  void _keyEntry(int n, QuestionItem q) {
    final tx = _num;
    final tw = width - _num - _marksCol;
    final lead = _clean(q.text);
    _ensure(_measure(lead, small, tw) + 60);
    page.graphics.drawString('$n.', bodyBold,
        brush: _b(ink), bounds: Rect.fromLTWH(0, y, _num, 14));
    page.graphics.drawString('[${q.effectiveMarks}]', small,
        brush: _b(muted),
        bounds: Rect.fromLTWH(width - _marksCol, y + 1, _marksCol, 12),
        format: PdfStringFormat(alignment: PdfTextAlignment.right));
    _text(lead, small, x: tx, w: tw, color: muted, after: 4);
    if (q.isMcq) {
      _text('${_optLabel(q.correct)} ${q.correctOption}', bodyBold,
          x: tx, w: tw, color: brand);
      if (q.explanation.isNotEmpty) {
        y += 2;
        _text(q.explanation, small, x: tx, w: tw, color: muted);
      }
    } else {
      _text(q.answer.trim().isEmpty ? 'No model answer yet.' : q.answer, body,
          x: tx, w: width - tx, color: q.answer.trim().isEmpty ? faint : ink);
      if (q.explanation.isNotEmpty) {
        y += 3;
        _text('Marking: ${q.explanation}', small,
            x: tx, w: width - tx, color: muted);
      }
    }
  }

  // ---- student report ----------------------------------------------------

  void _reportEntry(int n, QuestionItem q) {
    final a = d.answers[q.id];
    if (q.isMcq) {
      final got = a?.choice == q.correct ? q.effectiveMarks : 0;
      _question(n, q,
          showCorrect: true,
          chosen: a?.choice,
          marks: '$got/${q.effectiveMarks}');
      if (a?.choice == null) {
        y += 3;
        _text('Not answered', small, x: _num, color: bad);
      }
      return;
    }
    final m = d.marks[q.id];
    _question(n, q,
        marks: m == null
            ? '–/${q.effectiveMarks}'
            : '${formatMarks(m.marks)}/${q.effectiveMarks}');
    final full = m != null && m.marks >= q.effectiveMarks;
    final some = m != null && m.marks > 0 && !full;
    _answerBox('Your answer', a?.text ?? '',
        full ? brandFill : some ? partlyFill : badFill,
        full ? brand : some ? partly : bad,
        trailing: m == null ? 'Not marked' : '${formatMarks(m.marks)} / ${q.effectiveMarks}');
    if (m != null && m.feedback.isNotEmpty) {
      y += 2;
      _text(m.feedback, small, x: _num + 8, color: muted);
    }
    _answerBox('AI answer', q.answer, fill, brand);
  }
}
