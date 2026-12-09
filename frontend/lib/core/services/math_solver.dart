import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import 'solver/scientific_calc.dart';

/// A tiny offline maths solver used by the "Solver" tab. It really solves the
/// supported problem types (linear and quadratic equations, polynomial
/// derivatives and integrals, circles, Pythagoras, basic kinematics,
/// percentages and plain arithmetic) and explains each step. Anything else
/// returns a friendly "not supported" result (the app can hand those to the AI).

class SolveStep {
  final String explanation;

  /// Readable unicode maths (x², ½, ∫, √, ±). Never LaTeX.
  final String expression;

  const SolveStep(this.explanation, this.expression);
}

class SolveResult {
  final bool solved;
  final String problem;
  final String title;

  /// Display topic, e.g. "Algebra", "Calculus", "Kinematics".
  final String topic;

  /// Question-bank subject used for "Practice similar".
  final String subject;

  /// Question-bank topic used to prioritise "Practice similar".
  final String practiceTopic;
  final List<SolveStep> steps;
  final String answer;

  /// Numeric solutions (used by [checkAnswer]).
  final List<double> values;

  /// Polynomial answer as parseable text (derivatives, integrals).
  final String? polyAnswer;

  /// Lower-case phrases accepted for non-numeric answers ("no solution").
  final List<String> altAnswers;

  /// The steps came from the AI, not the built-in engine (so they may be wrong
  /// and [checkAnswer] has nothing to compare against).
  final bool byAi;

  /// Friendly message when [solved] is false.
  final String message;
  final List<String> suggestions;

  const SolveResult({
    required this.problem,
    required this.title,
    required this.topic,
    required this.steps,
    required this.answer,
    this.subject = 'Mathematics',
    this.practiceTopic = 'Algebra',
    this.values = const [],
    this.polyAnswer,
    this.altAnswers = const [],
    this.byAi = false,
  }) : solved = true,
       message = '',
       suggestions = const [];

  /// The default [message]: the built-in solver did not recognise the
  /// problem (as opposed to working it out and finding it undefined).
  static const notUnderstood = "I can't solve that yet.";

  /// Not recognised at all, so the AI is the next thing to try.
  bool get notRecognised => !solved && message == notUnderstood;

  const SolveResult.unsupported(
    this.problem, {
    this.message = notUnderstood,
  }) : solved = false,
       title = 'Not supported yet',
       topic = '',
       subject = 'Mathematics',
       practiceTopic = 'Algebra',
       steps = const [],
       answer = '',
       values = const [],
       polyAnswer = null,
       altAnswers = const [],
       byAi = false,
       suggestions = MathSolver.examples;

  /// Plain text version for the clipboard.
  String get plainText {
    final b = StringBuffer()
      ..writeln(problem)
      ..writeln();
    for (var i = 0; i < steps.length; i++) {
      b.writeln('${i + 1}. ${steps[i].explanation}');
      if (steps[i].expression.isEmpty) continue;
      for (final line in steps[i].expression.split('\n')) {
        b.writeln('   $line');
      }
    }
    b
      ..writeln()
      ..writeln('Answer: $answer');
    if (byAi) b.writeln('(Solved by AI. Double-check the answer.)');
    return b.toString();
  }

  /// Compares what the student typed with the real answer.
  bool checkAnswer(String input) {
    if (!solved) return false;
    final t = MathSolver._normalize(input)
        .replaceAll(RegExp(r'[a-z][₁₂]'), '')
        .replaceAll(RegExp(r'\b[a-z][12]\s*(?==)'), '')
        .replaceAll(RegExp(r'\^-?\d+'), '');
    if (t.trim().isEmpty) return false;

    if (values.isNotEmpty) {
      final nums = MathSolver._extractNumbers(t);
      if (nums.isEmpty) return false;
      bool close(double a, double b) => (a - b).abs() <= 0.01 + 0.002 * b.abs();
      final uniqueExpected = <double>[];
      for (final v in values) {
        if (!uniqueExpected.any((e) => (e - v).abs() < 1e-9)) {
          uniqueExpected.add(v);
        }
      }
      final allFound = uniqueExpected.every(
        (e) => nums.any((n) => close(n, e)),
      );
      final noExtras = nums.every(
        (n) => uniqueExpected.any((e) => close(n, e)),
      );
      return allFound && noExtras;
    }

    if (polyAnswer != null) {
      var s = MathSolver._normalize(input);
      final eq = s.lastIndexOf('=');
      if (eq >= 0) s = s.substring(eq + 1);
      s = s.replaceAll(RegExp(r'\s*\+\s*c\s*$'), '');
      try {
        final expected = MathSolver._parsePoly(
          MathSolver._normalize(polyAnswer!),
        ).poly;
        final got = MathSolver._parsePoly(s).poly;
        return expected.equals(got);
      } catch (_) {
        return false;
      }
    }

    final lower = t.toLowerCase();
    return altAnswers.any(lower.contains);
  }
}

class _SolveError implements Exception {
  final String message;
  _SolveError(this.message);
}

// ───────────────────────── Polynomials ─────────────────────────

class _Poly {
  final Map<int, double> c;

  _Poly(Map<int, double> raw)
    : c = {
        for (final e in raw.entries)
          if (e.value.abs() > 1e-12) e.key: e.value,
      };

  factory _Poly.constant(double v) => _Poly({0: v});
  factory _Poly.x() => _Poly({1: 1});

  double coef(int n) => c[n] ?? 0;

  int get degree => c.isEmpty ? 0 : c.keys.reduce(math.max);
  bool get isConst => degree == 0;

  _Poly add(_Poly o) {
    final r = Map<int, double>.from(c);
    for (final e in o.c.entries) {
      r[e.key] = (r[e.key] ?? 0) + e.value;
    }
    return _Poly(r);
  }

  _Poly neg() => scale(-1);

  _Poly sub(_Poly o) => add(o.neg());

  _Poly scale(double k) =>
      _Poly({for (final e in c.entries) e.key: e.value * k});

  _Poly mul(_Poly o) {
    final r = <int, double>{};
    for (final a in c.entries) {
      for (final b in o.c.entries) {
        r[a.key + b.key] = (r[a.key + b.key] ?? 0) + a.value * b.value;
      }
    }
    return _Poly(r);
  }

  _Poly pow(int n) {
    var r = _Poly.constant(1);
    for (var i = 0; i < n; i++) {
      r = r.mul(this);
    }
    return r;
  }

  double eval(double x) {
    var s = 0.0;
    for (final e in c.entries) {
      s += e.value * math.pow(x, e.key);
    }
    return s;
  }

  bool equals(_Poly o) {
    final keys = {...c.keys, ...o.c.keys};
    return keys.every((k) => (coef(k) - o.coef(k)).abs() < 1e-6);
  }
}

// ───────────────────────── Parsing ─────────────────────────

class _Tok {
  /// n = number, i = identifier, o = operator, ( , ) = brackets
  final String k;
  final String s;
  final double n;
  const _Tok(this.k, this.s, [this.n = 0]);
}

bool _isDigit(String ch) {
  final u = ch.codeUnitAt(0);
  return u >= 48 && u <= 57;
}

List<_Tok> _lex(String s) {
  final out = <_Tok>[];
  var i = 0;
  while (i < s.length) {
    final ch = s[i];
    if (ch == ' ') {
      i++;
      continue;
    }
    if (_isDigit(ch) || (ch == '.' && i + 1 < s.length && _isDigit(s[i + 1]))) {
      var j = i;
      while (j < s.length && (_isDigit(s[j]) || s[j] == '.')) {
        j++;
      }
      final v = double.tryParse(s.substring(i, j));
      if (v == null) throw const FormatException('bad number');
      out.add(_Tok('n', '', v));
      i = j;
      continue;
    }
    final u = ch.codeUnitAt(0);
    if (u >= 97 && u <= 122) {
      if (s.startsWith('sqrt', i)) {
        out.add(const _Tok('i', 'sqrt'));
        i += 4;
      } else if (s.startsWith('pi', i)) {
        out.add(const _Tok('i', 'pi'));
        i += 2;
      } else {
        out.add(_Tok('i', ch));
        i++;
      }
      continue;
    }
    if (ch == '√') {
      out.add(const _Tok('i', 'sqrt'));
      i++;
      continue;
    }
    if ('+-*/^'.contains(ch)) {
      out.add(_Tok('o', ch));
      i++;
      continue;
    }
    if (ch == '(' || ch == '[') {
      out.add(const _Tok('(', '('));
      i++;
      continue;
    }
    if (ch == ')' || ch == ']') {
      out.add(const _Tok(')', ')'));
      i++;
      continue;
    }
    throw FormatException('Unexpected character $ch');
  }
  out.add(const _Tok('e', ''));
  return out;
}

class _Parser {
  final List<_Tok> toks;
  int i = 0;
  String? variable;

  _Parser(this.toks, this.variable);

  _Tok get peek => toks[i];

  _Poly parseAll() {
    final p = expr();
    if (peek.k != 'e') throw const FormatException('trailing input');
    return p;
  }

  _Poly expr() {
    var v = term();
    while (peek.k == 'o' && (peek.s == '+' || peek.s == '-')) {
      final op = peek.s;
      i++;
      final r = term();
      v = op == '+' ? v.add(r) : v.sub(r);
    }
    return v;
  }

  _Poly term() {
    var v = unary();
    while (true) {
      if (peek.k == 'o' && peek.s == '*') {
        i++;
        v = v.mul(unary());
      } else if (peek.k == 'o' && peek.s == '/') {
        i++;
        final d = unary();
        if (!d.isConst) {
          throw _SolveError(
            'I can only divide by plain numbers, not by an unknown.',
          );
        }
        if (d.coef(0).abs() < 1e-12) {
          throw _SolveError('That divides by zero, so it is undefined.');
        }
        v = v.scale(1 / d.coef(0));
      } else if (peek.k == 'i' || peek.k == '(') {
        v = v.mul(power());
      } else {
        return v;
      }
    }
  }

  _Poly unary() {
    if (peek.k == 'o' && peek.s == '-') {
      i++;
      return unary().neg();
    }
    if (peek.k == 'o' && peek.s == '+') {
      i++;
      return unary();
    }
    return power();
  }

  _Poly power() {
    final base = atom();
    if (peek.k == 'o' && peek.s == '^') {
      i++;
      final e = unary();
      if (!e.isConst) throw const FormatException('variable exponent');
      final ev = e.coef(0);
      if (base.isConst) {
        final r = math.pow(base.coef(0), ev).toDouble();
        if (r.isNaN || r.isInfinite) {
          throw _SolveError('That power is not a real number.');
        }
        return _Poly.constant(r);
      }
      if (ev != ev.roundToDouble() || ev < 0 || ev > 8) {
        throw const FormatException('exponent');
      }
      return base.pow(ev.round());
    }
    return base;
  }

  _Poly atom() {
    final t = peek;
    if (t.k == 'n') {
      i++;
      return _Poly.constant(t.n);
    }
    if (t.k == '(') {
      i++;
      final v = expr();
      if (peek.k != ')') throw const FormatException('missing )');
      i++;
      return v;
    }
    if (t.k == 'i') {
      i++;
      if (t.s == 'pi') return _Poly.constant(math.pi);
      if (t.s == 'sqrt') {
        final arg = power();
        if (!arg.isConst) throw const FormatException('sqrt of unknown');
        final x = arg.coef(0);
        if (x < 0) {
          throw _SolveError('That needs the square root of a negative number.');
        }
        return _Poly.constant(math.sqrt(x));
      }
      if (variable != null && variable != t.s) {
        throw _SolveError(
          'I can only handle one unknown at a time in demo mode.',
        );
      }
      variable = t.s;
      return _Poly.x();
    }
    throw const FormatException('unexpected token');
  }
}

// ───────────────────────── Formatting ─────────────────────────

const _supDigits = '⁰¹²³⁴⁵⁶⁷⁸⁹';
const _subDigits = '₀₁₂₃₄₅₆₇₈₉';

String _sup(int n) {
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '⁻' : '');
  for (final ch in s.split('')) {
    b.write(_supDigits[int.parse(ch)]);
  }
  return b.toString();
}

String _sub(int n) =>
    n.toString().split('').map((ch) => _subDigits[int.parse(ch)]).join();

/// Plain number, integer when possible, unicode minus.
String _fmt(double v, {int digits = 4}) {
  if (v.isNaN || v.isInfinite) return '∞';
  var r = v;
  if ((r - r.roundToDouble()).abs() < 1e-9) r = r.roundToDouble();
  String s;
  if (r == r.roundToDouble() && r.abs() < 1e15) {
    s = r.round().toString();
  } else {
    s = r.toStringAsFixed(digits);
    if (s.contains('.')) {
      s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    }
  }
  if (s == '-0') s = '0';
  return s.replaceFirst('-', '−');
}

({int n, int d})? _frac(double v, {int maxDen = 360}) {
  for (var d = 1; d <= maxDen; d++) {
    final n = (v * d).round();
    if ((v - n / d).abs() < 1e-9) return (n: n, d: d);
  }
  return null;
}

/// "5/3 ≈ 1.6667", "4", "−0.5".
String _fmtExact(double v) {
  final f = _frac(v);
  if (f != null && f.d > 1) {
    final sign = f.n < 0 ? '−' : '';
    return '$sign${f.n.abs()}/${f.d} ≈ ${_fmt(v)}';
  }
  return _fmt(v);
}

String _paren(double v) => v < 0 ? '(${_fmt(v)})' : _fmt(v);

String _termStr(double a, int d, String v, bool fractions) {
  final varPart = d == 0
      ? ''
      : d == 1
      ? v
      : '$v${_sup(d)}';
  if (fractions) {
    final f = _frac(a);
    if (f != null && f.d > 1) {
      if (d == 0) return '${f.n}/${f.d}';
      final num = f.n == 1 ? '' : '${f.n}';
      return '$num$varPart/${f.d}';
    }
  }
  if (d == 0) return _fmt(a);
  final coef = (a - 1).abs() < 1e-12 ? '' : _fmt(a);
  return '$coef$varPart';
}

String _polyStr(_Poly p, String v, {bool fractions = false}) {
  final degs = p.c.keys.toList()..sort((a, b) => b.compareTo(a));
  if (degs.isEmpty) return '0';
  final sb = StringBuffer();
  for (var i = 0; i < degs.length; i++) {
    final co = p.c[degs[i]]!;
    final neg = co < 0;
    final body = _termStr(co.abs(), degs[i], v, fractions);
    if (i == 0) {
      sb.write(neg ? '−$body' : body);
    } else {
      sb.write(neg ? ' − $body' : ' + $body');
    }
  }
  return sb.toString();
}

/// Makes a normalised input expression readable: x^2 → x², * → ×, - → −.
String _pretty(String s) {
  var t = s.replaceAllMapped(
    RegExp(r'\^(-?\d+)'),
    (m) => _sup(int.parse(m.group(1)!)),
  );
  t = t
      .replaceAll('sqrt', '√')
      .replaceAll(RegExp(r'(?<![a-z])pi(?![a-z])'), 'π');
  t = t.replaceAll(' ', '');
  final b = StringBuffer();
  String? prev;
  for (final ch in t.split('')) {
    if ('+-*/'.contains(ch)) {
      final binary = prev != null && !'(+-*/'.contains(prev);
      final sym = ch == '-'
          ? '−'
          : ch == '*'
          ? '×'
          : ch == '/'
          ? '÷'
          : '+';
      if (binary) {
        b.write(' $sym ');
      } else {
        b.write(sym);
      }
    } else {
      b.write(ch);
    }
    prev = ch;
  }
  return b.toString();
}

// ───────────────────────── Solver ─────────────────────────

class MathSolver {
  MathSolver._();

  static const List<String> examples = [
    '2x + 6 = 14',
    'x² − 5x + 6 = 0',
    'Derivative of x³',
    'sin(30°) + log(100)',
    'Area of circle r = 3',
    'v = u + at, u = 2, a = 3, t = 4',
  ];

  static const int historyLimit = 20;
  static const String _historyKey = 'solver_history_v1';

  /// Recently solved problems, newest first. Kept on the device.
  static final List<String> recentProblems = [];

  /// Restores the saved history (call once when the Solver opens).
  static Future<void> loadHistory() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_historyKey);
      if (raw == null) return;
      final saved = [
        for (final e in jsonDecode(raw) as List)
          if (e is String && e.trim().isNotEmpty) e.trim(),
      ];
      // Anything solved before the load finished stays on top.
      final merged = <String>[...recentProblems];
      for (final e in saved) {
        if (!merged.contains(e)) merged.add(e);
      }
      recentProblems
        ..clear()
        ..addAll(merged.take(historyLimit));
    } catch (_) {
      // Storage unavailable or damaged: start with what is in memory.
    }
  }

  static Future<void> _saveHistory() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_historyKey, jsonEncode(recentProblems));
    } catch (_) {
      // Keep working in memory if persistence fails.
    }
  }

  static void remember(String problem) {
    final p = problem.trim();
    if (p.isEmpty) return;
    recentProblems.removeWhere((e) => e == p);
    recentProblems.insert(0, p);
    if (recentProblems.length > historyLimit) recentProblems.removeLast();
    _saveHistory();
  }

  static void forget(String problem) {
    if (recentProblems.remove(problem)) _saveHistory();
  }

  static void clearHistory() {
    recentProblems.clear();
    _saveHistory();
  }

  static const String _num = r'(-?\d+(?:\.\d+)?)';

  static SolveResult solve(String input) {
    final raw = input.trim();
    if (raw.isEmpty) {
      return SolveResult.unsupported(
        raw,
        message: 'Type a problem first, then tap Solve.',
      );
    }
    final n = _normalize(raw);
    try {
      final handlers = <SolveResult? Function(String, String)>[
        _derivative,
        _integral,
        _percent,
        _circle,
        _pythagoras,
        _kinematics,
        _scientific,
        _generic,
      ];
      for (final h in handlers) {
        final r = h(raw, n);
        if (r != null) return r;
      }
    } on _SolveError catch (e) {
      return SolveResult.unsupported(raw, message: e.message);
    } on FormatException {
      return SolveResult.unsupported(raw);
    }
    return SolveResult.unsupported(raw);
  }

  // ── helpers ──

  static String _normalize(String s) {
    var t = s.toLowerCase();
    const map = {
      '−': '-',
      '–': '-',
      '—': '-',
      '‒': '-',
      '×': '*',
      '·': '*',
      '⋅': '*',
      '∙': '*',
      '÷': '/',
      ' ': ' ',
      'π': 'pi',
      '½': '(1/2)',
      '¼': '(1/4)',
      '¾': '(3/4)',
      '′': "'",
      '’': "'",
      '＝': '=',
    };
    map.forEach((k, v) => t = t.replaceAll(k, v));
    t = t.replaceAllMapped(RegExp('[$_supDigits]+'), (m) {
      final digits = m.group(0)!.split('').map((c) => _supDigits.indexOf(c));
      return '^${digits.join()}';
    });
    return t.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _trimTail(String s) =>
      s.replaceAll(RegExp(r'[\s?.!]+$'), '').trim();

  static List<double> _extractNumbers(String s) {
    final out = <double>[];
    for (final m in RegExp(
      r'-?\d+(?:\.\d+)?(?:/\d+(?:\.\d+)?)?',
    ).allMatches(s)) {
      final t = m.group(0)!;
      if (t.contains('/')) {
        final parts = t.split('/');
        final a = double.tryParse(parts[0]);
        final b = double.tryParse(parts[1]);
        if (a != null && b != null && b != 0) out.add(a / b);
      } else {
        final v = double.tryParse(t);
        if (v != null) out.add(v);
      }
    }
    return out;
  }

  static ({_Poly poly, String? variable}) _parsePoly(
    String s, [
    String? variable,
  ]) {
    final parser = _Parser(_lex(s), variable);
    final p = parser.parseAll();
    return (poly: p, variable: parser.variable);
  }

  static String _stripLead(String s) {
    var t = s;
    final lead = RegExp(r'^\s*(of|if|for|given|where|the function|the|:)\s+');
    while (lead.hasMatch(t)) {
      t = t.replaceFirst(lead, '');
    }
    return t.replaceFirst(RegExp(r'^\s*:\s*'), '');
  }

  // ── derivative ──

  static SolveResult? _derivative(String raw, String n) {
    final m = RegExp(
      r"derivative|differentiate|differentiation|d/d[a-z]|f'\s*\(x\)",
    ).firstMatch(n);
    if (m == null ||
        n.contains('antiderivative') ||
        n.contains('anti-derivative')) {
      return null;
    }
    var rest = n.substring(m.end);
    double? point;
    final at = RegExp(
      r'\b(?:at|when|where)\s+(?:[a-z]\s*=\s*)?' + _num + r'\s*[?.]?\s*$',
    ).firstMatch(rest);
    if (at != null) {
      point = double.parse(at.group(1)!);
      rest = rest.substring(0, at.start);
    }
    rest = rest.replaceAll(RegExp(r'with respect to [a-z]'), '');
    rest = _stripLead(_trimTail(rest));
    rest = rest.replaceFirst(RegExp(r'^\s*[a-z]\s*(\(\s*[a-z]\s*\))?\s*='), '');
    rest = _trimTail(rest);
    if (rest.isEmpty) {
      throw _SolveError(
        "Tell me which function to differentiate, for example 'Derivative of x³'.",
      );
    }
    final parsed = _parsePoly(rest);
    final v = parsed.variable ?? 'x';
    final p = parsed.poly;
    final dp = _Poly({
      for (final e in p.c.entries)
        if (e.key > 0) e.key - 1: e.value * e.key,
    });

    final steps = <SolveStep>[];
    final given = _pretty(rest);
    final expanded = _polyStr(p, v);
    steps.add(SolveStep('Write the function.', 'f($v) = $given'));
    if (given != expanded) {
      steps.add(SolveStep('Expand and simplify first.', 'f($v) = $expanded'));
    }
    final degs = p.c.keys.toList()..sort((a, b) => b.compareTo(a));
    final lines = <String>[];
    if (degs.isEmpty) {
      lines.add('d/d$v[0] = 0');
    }
    for (final d in degs) {
      final co = p.c[d]!;
      final src = _polyStr(_Poly({d: co}), v);
      final res = d == 0 ? '0' : _polyStr(_Poly({d - 1: co * d}), v);
      lines.add('d/d$v[$src] = $res');
    }
    steps.add(
      SolveStep(
        'Apply the power rule, d/d$v[a$vⁿ] = n·a$vⁿ⁻¹, to each term. Constants become 0.',
        lines.join('\n'),
      ),
    );
    final dStr = _polyStr(dp, v);
    steps.add(SolveStep('Add the results.', "f′($v) = $dStr"));

    if (point != null) {
      final val = dp.eval(point);
      steps.add(
        SolveStep(
          'Substitute $v = ${_fmt(point)}.',
          "f′(${_fmt(point)}) = ${_fmt(val)}",
        ),
      );
      return SolveResult(
        problem: raw,
        title: 'Derivative at a point',
        topic: 'Calculus',
        practiceTopic: 'Calculus',
        steps: steps,
        answer: "f′(${_fmt(point)}) = ${_fmt(val)}",
        values: [val],
      );
    }
    return SolveResult(
      problem: raw,
      title: 'Derivative',
      topic: 'Calculus',
      practiceTopic: 'Calculus',
      steps: steps,
      answer: "f′($v) = $dStr",
      polyAnswer: dStr,
      values: const [],
    );
  }

  // ── integral ──

  static SolveResult? _integral(String raw, String n) {
    final m = RegExp(r'integral|integrate|∫|antiderivative|anti-derivative')
        .firstMatch(n);
    if (m == null) return null;
    var t = n;
    double? lo;
    double? hi;
    final bounds = [
      RegExp(
        r'from\s*(?:[a-z]\s*=\s*)?' +
            _num +
            r'\s*to\s*(?:[a-z]\s*=\s*)?' +
            _num,
      ),
      RegExp(
        r'between\s*(?:[a-z]\s*=\s*)?' +
            _num +
            r'\s*and\s*(?:[a-z]\s*=\s*)?' +
            _num,
      ),
      RegExp(
        r'∫\s*_\s*\(?\s*' + _num + r'\s*\)?\s*\^\s*\(?\s*' + _num + r'\s*\)?',
      ),
    ];
    for (final re in bounds) {
      final bm = re.firstMatch(t);
      if (bm != null) {
        lo = double.parse(bm.group(1)!);
        hi = double.parse(bm.group(2)!);
        t = t.replaceRange(bm.start, bm.end, ' ');
        break;
      }
    }
    t = t.replaceAll(
      RegExp(
        r'(find|calculate|compute|evaluate|what is)?\s*(the)?\s*(definite|indefinite)?\s*(integral|integrate|∫|antiderivative|anti-derivative)\s*(of)?',
      ),
      ' ',
    );
    t = _trimTail(t).replaceFirst(RegExp(r'\s*d[a-z]$'), '');
    t = _stripLead(_trimTail(t));
    t = _trimTail(t);
    if (t.isEmpty) {
      throw _SolveError(
        "Tell me what to integrate, for example 'Integral of 3x² from 0 to 2'.",
      );
    }
    final parsed = _parsePoly(t);
    final v = parsed.variable ?? 'x';
    final p = parsed.poly;
    final anti = _Poly({
      for (final e in p.c.entries) e.key + 1: e.value / (e.key + 1),
    });

    final steps = <SolveStep>[];
    final given = _pretty(t);
    final fn = _polyStr(p, v);
    final shown = given == fn ? fn : given;
    final wrapped = p.c.length > 1 ? '($shown)' : shown;
    steps.add(
      SolveStep(
        'Write the integral.',
        lo != null
            ? '∫ $wrapped d$v, from $v = ${_fmt(lo)} to $v = ${_fmt(hi!)}'
            : '∫ $wrapped d$v',
      ),
    );
    if (given != fn) {
      steps.add(SolveStep('Expand and simplify first.', 'f($v) = $fn'));
    }
    final degs = p.c.keys.toList()..sort((a, b) => b.compareTo(a));
    final lines = <String>[];
    for (final d in degs) {
      final co = p.c[d]!;
      final src = _polyStr(_Poly({d: co}), v);
      final res = _polyStr(_Poly({d + 1: co / (d + 1)}), v, fractions: true);
      lines.add('∫ $src d$v = $res');
    }
    if (lines.isEmpty) lines.add('∫ 0 d$v = 0');
    steps.add(
      SolveStep(
        'Apply the power rule for integrals, ∫ a$vⁿ d$v = a$vⁿ⁺¹/(n+1), to each term.',
        lines.join('\n'),
      ),
    );
    final antiStr = _polyStr(anti, v, fractions: true);

    if (lo == null) {
      steps.add(
        SolveStep(
          'Add the constant of integration C.',
          '∫ $wrapped d$v = ${antiStr == '0' ? '' : '$antiStr + '}C',
        ),
      );
      return SolveResult(
        problem: raw,
        title: 'Indefinite integral',
        topic: 'Calculus',
        practiceTopic: 'Calculus',
        steps: steps,
        answer: '${antiStr == '0' ? '' : '$antiStr + '}C',
        polyAnswer: antiStr,
      );
    }
    steps.add(
      SolveStep(
        'The constant C cancels for a definite integral, so use F($v) = antiderivative.',
        'F($v) = $antiStr',
      ),
    );
    final fHi = anti.eval(hi!);
    final fLo = anti.eval(lo);
    steps.add(
      SolveStep(
        'Evaluate F at the upper and lower limits.',
        'F(${_fmt(hi)}) = ${_fmtExact(fHi)}\nF(${_fmt(lo)}) = ${_fmtExact(fLo)}',
      ),
    );
    final result = fHi - fLo;
    steps.add(
      SolveStep(
        'Subtract: F(upper) − F(lower).',
        '${_fmt(fHi)} − ${_paren(fLo)} = ${_fmtExact(result)}',
      ),
    );
    return SolveResult(
      problem: raw,
      title: 'Definite integral',
      topic: 'Calculus',
      practiceTopic: 'Calculus',
      steps: steps,
      answer: _fmtExact(result),
      values: [result],
    );
  }

  // ── percentage ──

  static SolveResult? _percent(String raw, String n) {
    final of = RegExp(_num + r'\s*(?:%|percent)\s*of\s*' + _num).firstMatch(n);
    if (of != null) {
      final p = double.parse(of.group(1)!);
      final b = double.parse(of.group(2)!);
      final r = p / 100 * b;
      return SolveResult(
        problem: raw,
        title: 'Percentage of a number',
        topic: 'Percentages',
        practiceTopic: 'Algebra',
        steps: [
          const SolveStep(
            'Turn the percentage into a fraction of 100.',
            'p% of N = p ÷ 100 × N',
          ),
          SolveStep(
            'Substitute the values.',
            '${_fmt(p)} ÷ 100 × ${_fmt(b)} = ${_fmt(p / 100, digits: 6)} × ${_fmt(b)}',
          ),
          SolveStep('Multiply.', '= ${_fmt(r)}'),
        ],
        answer: _fmt(r),
        values: [r],
      );
    }
    final isWhat = RegExp(
      _num + r'\s+is\s+what\s+(?:percent|percentage|%)\s+of\s+' + _num,
    ).firstMatch(n);
    if (isWhat != null) {
      final a = double.parse(isWhat.group(1)!);
      final b = double.parse(isWhat.group(2)!);
      if (b == 0)
        throw _SolveError('That divides by zero, so it is undefined.');
      final r = a / b * 100;
      return SolveResult(
        problem: raw,
        title: 'What percent',
        topic: 'Percentages',
        practiceTopic: 'Algebra',
        steps: [
          const SolveStep(
            'Divide the part by the whole, then multiply by 100.',
            'percent = part ÷ whole × 100',
          ),
          SolveStep(
            'Substitute the values.',
            '${_fmt(a)} ÷ ${_fmt(b)} × 100 = ${_fmt(r)}%',
          ),
        ],
        answer: '${_fmt(r)}%',
        values: [r],
      );
    }
    final change = RegExp(
      r'(increase|decrease|change)\s+from\s+' + _num + r'\s+to\s+' + _num,
    ).firstMatch(n);
    if (change != null) {
      final a = double.parse(change.group(2)!);
      final b = double.parse(change.group(3)!);
      if (a == 0)
        throw _SolveError('That divides by zero, so it is undefined.');
      final r = (b - a) / a * 100;
      return SolveResult(
        problem: raw,
        title: 'Percentage change',
        topic: 'Percentages',
        practiceTopic: 'Algebra',
        steps: [
          const SolveStep(
            'Find the change relative to the starting value.',
            'change % = (new − old) ÷ old × 100',
          ),
          SolveStep(
            'Substitute the values.',
            '(${_fmt(b)} − ${_fmt(a)}) ÷ ${_fmt(a)} × 100 = ${_fmt(r)}%',
          ),
        ],
        answer: '${_fmt(r)}%',
        values: [r],
      );
    }
    return null;
  }

  // ── circle ──

  static SolveResult? _circle(String raw, String n) {
    if (!RegExp(r'circle|circumference').hasMatch(n)) return null;
    double? r;
    String? radiusStep;
    final rm = RegExp(r'\b(?:r|radius)\s*(?:=|of|is)?\s*' + _num).firstMatch(n);
    final dm = RegExp(r'\b(?:d|diameter)\s*(?:=|of|is)?\s*' + _num)
        .firstMatch(n);
    if (rm != null) {
      r = double.parse(rm.group(1)!);
    } else if (dm != null) {
      final d = double.parse(dm.group(1)!);
      r = d / 2;
      radiusStep = 'd = ${_fmt(d)}, so r = d ÷ 2 = ${_fmt(r)}';
    } else {
      final nums = _extractNumbers(n);
      if (nums.isNotEmpty) r = nums.first;
    }
    if (r == null) {
      throw _SolveError(
        "Give me the radius, for example 'Area of circle r = 3'.",
      );
    }
    if (r <= 0) throw _SolveError('A radius has to be a positive number.');
    final unitM = RegExp(r'\d\s*(cm|mm|km|m|in|ft)\b').firstMatch(n);
    final unit = unitM?.group(1);
    final areaUnit = unit == null ? 'square units' : '$unit${_sup(2)}';
    final lenUnit = unit ?? 'units';
    final wantsC = RegExp(r'circumference|perimeter').hasMatch(n);
    final wantsA = n.contains('area') || !wantsC;
    final rs = _fmt(r);
    final steps = <SolveStep>[];
    if (radiusStep != null) {
      steps.add(SolveStep('Find the radius from the diameter.', radiusStep));
    }
    final answers = <String>[];
    final values = <double>[];
    if (wantsA) {
      final a = math.pi * r * r;
      steps.add(const SolveStep('Use the area formula.', 'A = πr²'));
      steps.add(
        SolveStep('Substitute r = $rs.', 'A = π × $rs² = π × ${_fmt(r * r)}'),
      );
      steps.add(
        SolveStep(
          'Multiply, using π ≈ 3.1416.',
          'A ≈ ${_fmt(a, digits: 2)} $areaUnit',
        ),
      );
      answers.add('A ≈ ${_fmt(a, digits: 2)} $areaUnit');
      values.add(a);
    }
    if (wantsC) {
      final c = 2 * math.pi * r;
      steps.add(const SolveStep('Use the circumference formula.', 'C = 2πr'));
      steps.add(
        SolveStep('Substitute r = $rs.', 'C = 2 × π × $rs = ${_fmt(2 * r)}π'),
      );
      steps.add(
        SolveStep(
          'Multiply, using π ≈ 3.1416.',
          'C ≈ ${_fmt(c, digits: 2)} $lenUnit',
        ),
      );
      answers.add('C ≈ ${_fmt(c, digits: 2)} $lenUnit');
      values.add(c);
    }
    return SolveResult(
      problem: raw,
      title: wantsA && wantsC
          ? 'Circle: area and circumference'
          : wantsC
          ? 'Circumference of a circle'
          : 'Area of a circle',
      topic: 'Geometry',
      practiceTopic: 'Geometry',
      steps: steps,
      answer: answers.join('\n'),
      values: values,
    );
  }

  // ── Pythagoras ──

  static SolveResult? _pythagoras(String raw, String n) {
    if (!RegExp(r'pythag|hypotenuse|right[- ]angled? triangle|right triangle')
        .hasMatch(n)) {
      return null;
    }
    final given = <String, double>{};
    for (final m in RegExp(r'\b([abc])\s*=\s*' + _num).allMatches(n)) {
      given[m.group(1)!] = double.parse(m.group(2)!);
    }
    if (given.length < 2) {
      final nums = _extractNumbers(n);
      final hm = RegExp(r'hypotenuse\s*(?:of|is|=)?\s*' + _num).firstMatch(n);
      if (hm != null && nums.length >= 2) {
        final c = double.parse(hm.group(1)!);
        final others = [...nums]..remove(c);
        if (others.isNotEmpty) {
          given
            ..clear()
            ..['c'] = c
            ..['a'] = others.first;
        }
      } else if (nums.length == 2) {
        given
          ..clear()
          ..['a'] = nums[0]
          ..['b'] = nums[1];
      }
    }
    if (given.length < 2) {
      throw _SolveError(
        "Give me two sides, for example 'Pythagoras a = 3, b = 4'.",
      );
    }
    if (given.values.any((v) => v <= 0)) {
      throw _SolveError('Side lengths must be positive numbers.');
    }
    final steps = <SolveStep>[
      const SolveStep(
        'Use the Pythagorean theorem for a right triangle.',
        'a² + b² = c²   (c is the hypotenuse)',
      ),
    ];
    String answer;
    double value;
    if (given.containsKey('a') && given.containsKey('b')) {
      final a = given['a']!;
      final b = given['b']!;
      final c2 = a * a + b * b;
      value = math.sqrt(c2);
      steps
        ..add(
          SolveStep(
            'Square both legs and add them.',
            'c² = ${_fmt(a)}² + ${_fmt(b)}² = ${_fmt(a * a)} + ${_fmt(b * b)} = ${_fmt(c2)}',
          ),
        )
        ..add(
          SolveStep(
            'Take the square root.',
            'c = √${_fmt(c2)} ${_isNice(value) ? '=' : '≈'} ${_fmt(value)}',
          ),
        );
      answer = 'c ${_isNice(value) ? '=' : '≈'} ${_fmt(value)}';
    } else {
      final c = given['c'];
      final leg = given['a'] ?? given['b'];
      final name = given.containsKey('a') ? 'a' : 'b';
      final other = name == 'a' ? 'b' : 'a';
      if (c == null || leg == null) {
        throw _SolveError(
          "Give me two sides, for example 'Pythagoras a = 3, b = 4'.",
        );
      }
      if (c <= leg) {
        throw _SolveError(
          'The hypotenuse has to be the longest side, so that triangle is not possible.',
        );
      }
      final r2 = c * c - leg * leg;
      value = math.sqrt(r2);
      steps
        ..add(
          SolveStep(
            'Rearrange to find the missing leg.',
            '$other² = c² − $name²',
          ),
        )
        ..add(
          SolveStep(
            'Substitute and subtract.',
            '$other² = ${_fmt(c)}² − ${_fmt(leg)}² = ${_fmt(c * c)} − ${_fmt(leg * leg)} = ${_fmt(r2)}',
          ),
        )
        ..add(
          SolveStep(
            'Take the square root.',
            '$other = √${_fmt(r2)} ${_isNice(value) ? '=' : '≈'} ${_fmt(value)}',
          ),
        );
      answer = '$other ${_isNice(value) ? '=' : '≈'} ${_fmt(value)}';
    }
    return SolveResult(
      problem: raw,
      title: 'Pythagorean theorem',
      topic: 'Geometry',
      practiceTopic: 'Geometry',
      steps: steps,
      answer: answer,
      values: [value],
    );
  }

  static bool _isNice(double v) => _fmt(v, digits: 12) == _fmt(v, digits: 4);

  // ── kinematics ──

  static SolveResult? _kinematics(String raw, String n) {
    final given = <String, double>{};
    for (final m in RegExp(
      r'\b([uvats])\s*=\s*' + _num + r'(?![\d.a-z(])',
    ).allMatches(n)) {
      given[m.group(1)!] = double.parse(m.group(2)!);
    }
    if (given.length < 3) return null;
    final compact = n.replaceAll(RegExp(r'[\s*]'), '');
    final sMention = compact.contains('s=ut') || compact.contains('ut+');
    final vMention = compact.contains('v=u+at');
    final distance = RegExp(r'distance|displacement|how far').hasMatch(n);
    var wantS = sMention || distance;
    var wantV = vMention || !wantS;
    if (!wantS && !wantV) wantV = true;

    final steps = <SolveStep>[];
    final answers = <String>[];
    final values = <double>[];

    if (wantV) {
      final keys = ['v', 'u', 'a', 't'];
      final missing = keys.where((k) => !given.containsKey(k)).toList();
      if (missing.length == 1) {
        final target = missing.first;
        final u = given['u'];
        final v = given['v'];
        final a = given['a'];
        final t = given['t'];
        double? res;
        String? sub;
        String unit = '';
        String formula = '';
        switch (target) {
          case 'v':
            res = u! + a! * t!;
            formula = 'v = u + at';
            sub = 'v = ${_paren(u)} + ${_paren(a)} × ${_paren(t)}';
            unit = 'm/s';
          case 'u':
            res = v! - a! * t!;
            formula = 'u = v − at';
            sub = 'u = ${_paren(v)} − ${_paren(a)} × ${_paren(t)}';
            unit = 'm/s';
          case 'a':
            if (t! == 0) throw _SolveError('Time cannot be zero here.');
            res = (v! - u!) / t;
            formula = 'a = (v − u) ÷ t';
            sub = 'a = (${_paren(v)} − ${_paren(u)}) ÷ ${_paren(t)}';
            unit = 'm/s²';
          case 't':
            if (a! == 0) throw _SolveError('Acceleration cannot be zero here.');
            res = (v! - u!) / a;
            formula = 't = (v − u) ÷ a';
            sub = 't = (${_paren(v)} − ${_paren(u)}) ÷ ${_paren(a)}';
            unit = 's';
        }
        steps
          ..add(
            const SolveStep(
              'Use the first equation of motion (SI units assumed).',
              'v = u + at',
            ),
          )
          ..add(
            SolveStep(
              target == 'v'
                  ? 'Substitute the known values.'
                  : 'Rearrange for $target, then substitute.',
              target == 'v' ? sub! : '$formula\n$sub',
            ),
          )
          ..add(SolveStep('Calculate.', '$target = ${_fmt(res!)} $unit'));
        final out = res;
        answers.add('$target = ${_fmt(out)} $unit');
        values.add(out);
      }
    }
    if (wantS) {
      final keys = ['s', 'u', 'a', 't'];
      final missing = keys.where((k) => !given.containsKey(k)).toList();
      if (missing.length == 1 && missing.first != 't') {
        final target = missing.first;
        final s = given['s'];
        final u = given['u'];
        final a = given['a'];
        final t = given['t'];
        double res;
        String sub;
        String formula = '';
        String unit;
        switch (target) {
          case 's':
            res = u! * t! + 0.5 * a! * t * t;
            sub =
                's = ${_paren(u)}${_paren(t)} + ½ × ${_paren(a)} × ${_paren(t)}² = ${_fmt(u * t)} + ${_fmt(0.5 * a * t * t)}';
            unit = 'm';
          case 'u':
            if (t! == 0) throw _SolveError('Time cannot be zero here.');
            res = (s! - 0.5 * a! * t * t) / t;
            formula = 'u = (s − ½at²) ÷ t';
            sub =
                'u = (${_paren(s)} − ½ × ${_paren(a)} × ${_paren(t)}²) ÷ ${_paren(t)}';
            unit = 'm/s';
          default:
            if (t! == 0) throw _SolveError('Time cannot be zero here.');
            res = 2 * (s! - u! * t) / (t * t);
            formula = 'a = 2(s − ut) ÷ t²';
            sub =
                'a = 2(${_paren(s)} − ${_paren(u)} × ${_paren(t)}) ÷ ${_paren(t)}²';
            unit = 'm/s²';
        }
        steps
          ..add(
            const SolveStep(
              'Use the second equation of motion (SI units assumed).',
              's = ut + ½at²',
            ),
          )
          ..add(
            SolveStep(
              target == 's'
                  ? 'Substitute the known values.'
                  : 'Rearrange for $target, then substitute.',
              target == 's' ? sub : '$formula\n$sub',
            ),
          )
          ..add(SolveStep('Calculate.', '$target = ${_fmt(res)} $unit'));
        answers.add('$target = ${_fmt(res)} $unit');
        values.add(res);
      }
    }
    if (answers.isEmpty) return null;
    return SolveResult(
      problem: raw,
      title: 'Kinematics',
      topic: 'Kinematics',
      subject: 'Physics',
      practiceTopic: 'Mechanics',
      steps: steps,
      answer: answers.join('\n'),
      values: values,
    );
  }

  // ── equations / expressions ──

  /// Calculator expressions with functions (sin, log, ln, √, n!, nCr…),
  /// worked out offline. Anything with an unknown or an equation is left for
  /// the other handlers (and then the AI).
  static SolveResult? _scientific(String raw, String n) {
    final t = raw
        .trim()
        .replaceFirst(
          RegExp(
            r'^(please\s+)?(evaluate|calculate|compute|find|work out|what is|what\x27s)\s*:?\s*',
            caseSensitive: false,
          ),
          '',
        )
        .replaceFirst(RegExp(r'[\s=?]+$'), '');
    if (t.isEmpty || t.contains('=') || !ScientificCalc.looksScientific(t)) {
      return null;
    }
    final CalcResult r;
    try {
      r = ScientificCalc.evaluate(t);
    } on CalcNotUnderstood {
      return null;
    } on CalcMathError catch (e) {
      throw _SolveError(e.message);
    }
    final rounded = double.parse(r.value.toStringAsFixed(6));
    final approx = (rounded - r.value).abs() > 1e-9;
    final answer = '${approx ? '≈ ' : ''}${_fmt(r.value, digits: 6)}';
    final unit = r.degrees && r.radians
        ? ' (angles in degrees, or radians where π is used)'
        : r.degrees
        ? ' (angles in degrees)'
        : r.radians
        ? ' (angles in radians)'
        : '';
    final steps = <SolveStep>[SolveStep('Write the expression.', t)];
    if (r.calls.isNotEmpty) {
      steps.add(
        SolveStep(
          '${r.calls.length == 1 ? 'Work out the function' : 'Work out each function first'}$unit.',
          [
            for (final c in r.calls.take(8))
              '${c.text} ${(double.parse(c.value.toStringAsFixed(6)) - c.value).abs() > 1e-9 ? '≈' : '='} ${_fmt(c.value, digits: 6)}${c.degreesOut ? '°' : ''}',
          ].join('\n'),
        ),
      );
    }
    steps.add(
      SolveStep(
        r.calls.isEmpty
            ? 'Evaluate, using the order of operations.'
            : 'Finish the arithmetic: brackets, powers, × and ÷, then + and −.',
        '${approx ? '≈' : '='} ${_fmt(r.value, digits: 6)}',
      ),
    );
    return SolveResult(
      problem: raw,
      title: 'Scientific calculation',
      topic: r.trig
          ? 'Trigonometry'
          : r.logs
          ? 'Logarithms'
          : 'Arithmetic',
      practiceTopic: 'Algebra',
      steps: steps,
      answer: answer,
      values: [r.value],
    );
  }

  static SolveResult? _generic(String raw, String n) {
    var t = n;
    t = t.replaceFirst(
      RegExp(
        r"^(please\s+)?(can you\s+)?(solve|find|calculate|compute|evaluate|simplify|expand|what is|what's|work out)\b\s*(for\s+[a-z]\b\s*[:,]?)?\s*(the\s+)?(equation|expression|value of)?\s*:?\s*",
      ),
      '',
    );
    t = t.replaceFirst(RegExp(r'[,;:]?\s*(solve\s+)?for\s+[a-z]\s*[?.]?$'), '');
    t = _trimTail(t);
    if (t.isEmpty) return null;
    // Anything containing real words (or functions we do not know) is out of
    // scope for the demo solver.
    if (RegExp(r'[a-z]{3,}')
        .hasMatch(t.replaceAll('sqrt', '').replaceAll('pi', ''))) {
      return null;
    }

    final eqCount = '='.allMatches(t).length;
    if (eqCount > 1) {
      throw _SolveError('I can only handle one equals sign at a time.');
    }
    if (eqCount == 1) {
      final parts = t.split('=');
      if (parts[0].trim().isEmpty || parts[1].trim().isEmpty) {
        throw _SolveError('One side of that equation is empty.');
      }
      final l = _parsePoly(parts[0]);
      final r = _parsePoly(parts[1], l.variable);
      final v = r.variable ?? l.variable;
      final diff = l.poly.sub(r.poly);
      final shown = '${_pretty(parts[0].trim())} = ${_pretty(parts[1].trim())}';
      if (v == null) {
        final a = l.poly.coef(0);
        final b = r.poly.coef(0);
        final ok = (a - b).abs() < 1e-9;
        return SolveResult(
          problem: raw,
          title: 'Check a statement',
          topic: 'Arithmetic',
          practiceTopic: 'Algebra',
          steps: [
            SolveStep('Evaluate each side.', '${_fmt(a)} and ${_fmt(b)}'),
            SolveStep(
              'Compare them.',
              '${_fmt(a)} ${ok ? '=' : '≠'} ${_fmt(b)}',
            ),
          ],
          answer: ok ? 'True' : 'False',
          altAnswers: [ok ? 'true' : 'false'],
        );
      }
      if (diff.degree <= 1) {
        // Higher powers that cancel on both sides are dropped.
        _Poly low(_Poly q) => _Poly({
          for (final e in q.c.entries)
            if (e.key <= 1) e.key: e.value,
        });
        return _linear(raw, shown, low(l.poly), low(r.poly), v);
      }
      if (diff.degree == 2) return _quadratic(raw, shown, diff, v);
      throw _SolveError(
        "I can solve linear and quadratic equations in demo mode. Equations of degree ${diff.degree} aren't supported yet.",
      );
    }

    final parsed = _parsePoly(t);
    if (parsed.variable == null) {
      final value = parsed.poly.coef(0);
      final pretty = _pretty(t);
      return SolveResult(
        problem: raw,
        title: 'Arithmetic',
        topic: 'Arithmetic',
        practiceTopic: 'Algebra',
        steps: [
          SolveStep(
            'Work through the expression using the order of operations: brackets, powers, × and ÷, then + and −.',
            pretty,
          ),
          SolveStep('Evaluate.', '= ${_fmt(value)}'),
        ],
        answer: _fmtExact(value),
        values: [value],
      );
    }
    final v = parsed.variable!;
    final simple = _polyStr(parsed.poly, v);
    final pretty = _pretty(t);
    return SolveResult(
      problem: raw,
      title: 'Simplify expression',
      topic: 'Algebra',
      practiceTopic: 'Algebra',
      steps: [
        SolveStep('Write the expression.', pretty),
        SolveStep('Expand brackets and collect like terms.', simple),
      ],
      answer: simple,
      polyAnswer: simple,
    );
  }

  static SolveResult _linear(
    String raw,
    String shown,
    _Poly l,
    _Poly r,
    String v,
  ) {
    final a = l.coef(1);
    final b = l.coef(0);
    final c = r.coef(1);
    final d = r.coef(0);
    final cap = a - c;
    final rhs = d - b;
    final steps = <SolveStep>[SolveStep('Write the equation.', shown)];
    final lStr = _polyStr(l, v);
    final rStr = _polyStr(r, v);
    if (shown != '$lStr = $rStr') {
      steps.add(SolveStep('Simplify each side.', '$lStr = $rStr'));
    }
    if (c.abs() > 1e-12) {
      final cTerm = _polyStr(_Poly({1: c.abs()}), v);
      steps.add(
        SolveStep(
          '${c > 0 ? 'Subtract' : 'Add'} $cTerm ${c > 0 ? 'from' : 'to'} both sides so the $v terms are together.',
          '${_polyStr(_Poly({1: cap, 0: b}), v)} = ${_fmt(d)}',
        ),
      );
    }
    if (cap.abs() < 1e-12) {
      final identity = rhs.abs() < 1e-12;
      steps.add(SolveStep('The $v terms cancel out.', '0 = ${_fmt(rhs)}'));
      return SolveResult(
        problem: raw,
        title: 'Linear equation',
        topic: 'Algebra',
        practiceTopic: 'Algebra',
        steps: steps,
        answer: identity
            ? 'Every value of $v works (infinitely many solutions)'
            : 'No solution',
        altAnswers: identity
            ? const ['infinite', 'every', 'all', 'identity', 'any']
            : const ['no solution', 'none', 'no real', 'impossible'],
      );
    }
    final capTerm = _polyStr(_Poly({1: cap}), v);
    if (b.abs() > 1e-12) {
      final op = b > 0 ? 'Subtract ${_fmt(b)} from' : 'Add ${_fmt(b.abs())} to';
      final calc =
          '${_fmt(d)} ${b > 0 ? '−' : '+'} ${_fmt(b.abs())} = ${_fmt(rhs)}';
      steps.add(SolveStep('$op both sides.', '$capTerm = $calc'));
    }
    final x = rhs / cap;
    if ((cap - 1).abs() > 1e-12) {
      steps.add(
        SolveStep(
          'Divide both sides by ${_fmt(cap)}.',
          '$v = ${_fmt(rhs)} ÷ ${_paren(cap)} = ${_fmtExact(x)}',
        ),
      );
    }
    final lv = l.eval(x);
    final rv = r.eval(x);
    steps.add(
      SolveStep(
        'Check by substituting $v = ${_fmt(x)} back in.',
        'left = ${_fmt(lv)}, right = ${_fmt(rv)} ✓',
      ),
    );
    return SolveResult(
      problem: raw,
      title: 'Linear equation',
      topic: 'Algebra',
      practiceTopic: 'Algebra',
      steps: steps,
      answer: '$v = ${_fmtExact(x)}',
      values: [x],
    );
  }

  static SolveResult _quadratic(String raw, String shown, _Poly p, String v) {
    final a = p.coef(2);
    final b = p.coef(1);
    final c = p.coef(0);
    final disc = b * b - 4 * a * c;
    final steps = <SolveStep>[
      SolveStep('Write the equation.', shown),
      SolveStep(
        'Move everything to one side to get standard form a$v² + b$v + c = 0.',
        '${_polyStr(p, v)} = 0\na = ${_fmt(a)}, b = ${_fmt(b)}, c = ${_fmt(c)}',
      ),
      SolveStep(
        'Compute the discriminant Δ = b² − 4ac.',
        'Δ = ${_paren(b)}² − 4(${_fmt(a)})(${_paren(c)}) = ${_fmt(disc)}',
      ),
    ];
    final roots = <double>[];
    String answer;
    List<String> alt = const [];
    if (disc.abs() < 1e-9) {
      final root = -b / (2 * a);
      roots.add(root);
      steps.add(
        SolveStep(
          'Δ = 0, so there is exactly one real root (a repeated root).',
          '$v = −b ÷ 2a = ${_fmt(-b)} ÷ ${_fmt(2 * a)} = ${_fmt(root)}',
        ),
      );
      answer = '$v = ${_fmtExact(root)} (repeated root)';
    } else if (disc > 0) {
      final s = math.sqrt(disc);
      final r1 = (-b + s) / (2 * a);
      final r2 = (-b - s) / (2 * a);
      roots
        ..add(math.min(r1, r2))
        ..add(math.max(r1, r2));
      final nice = _isNice(s);
      final sTxt = nice ? _fmt(s) : '√${_fmt(disc)}';
      steps
        ..add(
          SolveStep(
            'Δ > 0, so there are two distinct real roots. Use the quadratic formula.',
            '$v = (−b ± √Δ) ÷ 2a\n$v = (${_fmt(-b)} ± $sTxt) ÷ ${_fmt(2 * a)}',
          ),
        )
        ..add(
          SolveStep(
            'Evaluate the + and − cases.',
            '$v${_sub(1)} = (${_fmt(-b)} + ${_fmt(s)}) ÷ ${_fmt(2 * a)} ${nice ? '=' : '≈'} ${_fmt(r1)}\n'
                '$v${_sub(2)} = (${_fmt(-b)} − ${_fmt(s)}) ÷ ${_fmt(2 * a)} ${nice ? '=' : '≈'} ${_fmt(r2)}',
          ),
        );
      final approx = nice ? '=' : '≈';
      answer = '$v $approx ${_fmt(roots[0])} or $v $approx ${_fmt(roots[1])}';
    } else {
      final re = -b / (2 * a);
      final im = math.sqrt(-disc) / (2 * a.abs());
      steps.add(
        SolveStep(
          'Δ < 0, so there are no real roots. The two roots are complex.',
          '$v = ${_fmt(re)} ± ${_fmt(im)}i',
        ),
      );
      answer = 'No real roots (Δ = ${_fmt(disc)} < 0)';
      alt = const ['no real', 'none', 'no solution', 'complex'];
    }
    if (roots.isNotEmpty) {
      steps.add(
        SolveStep(
          'Check by substituting back into the equation.',
          roots
              .map((r) => '$v = ${_fmt(r)} gives ${_fmt(p.eval(r))} ✓')
              .join('\n'),
        ),
      );
    }
    return SolveResult(
      problem: raw,
      title: 'Quadratic equation',
      topic: 'Algebra',
      practiceTopic: 'Algebra',
      steps: steps,
      answer: answer,
      values: roots,
      altAnswers: alt,
    );
  }
}
