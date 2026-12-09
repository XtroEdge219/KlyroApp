import 'dart:math' as math;

/// The text is not a calculator expression this evaluator understands (an
/// unknown word or symbol). The caller should try something else (the AI).
class CalcNotUnderstood implements Exception {
  const CalcNotUnderstood();
}

/// A real calculator expression whose value does not exist (√ of a negative,
/// tan 90°, 0 as a divisor). The message is safe to show.
class CalcMathError implements Exception {
  final String message;
  const CalcMathError(this.message);
}

/// One function worked out along the way, for the step list.
class CalcCall {
  /// Readable call, e.g. "sin(30°)", "log(100)", "5!".
  final String text;
  final double value;

  /// Result is an angle in degrees (inverse trig).
  final bool degreesOut;
  const CalcCall(this.text, this.value, {this.degreesOut = false});
}

class CalcResult {
  final double value;
  final List<CalcCall> calls;
  final bool trig;
  final bool logs;

  /// At least one angle was read in degrees / in radians.
  final bool degrees;
  final bool radians;
  const CalcResult({
    required this.value,
    required this.calls,
    required this.trig,
    required this.logs,
    required this.degrees,
    required this.radians,
  });
}

/// Evaluates what a scientific calculator would: + − × ÷ ^, brackets,
/// implied × (2π, 3sin(30)), π and e, sin/cos/tan and their inverses (sin⁻¹),
/// sinh/cosh/tanh, ln, log (base 10, or log(x, base)), exp, √, ∛,
/// root(n, x), abs, n!, nCr/nPr, % and °. Numbers only: no unknowns.
///
/// Angles are degrees, the school default, unless the text says "rad" or the
/// angle contains π (sin(π/2)); a ° sign always means degrees.
class ScientificCalc {
  ScientificCalc._();

  static const _functions = {
    'sin', 'cos', 'tan', 'asin', 'acos', 'atan', //
    'sinh', 'cosh', 'tanh', 'ln', 'log', 'exp', 'sqrt', 'cbrt', 'root',
    'abs', 'ncr', 'npr',
  };

  static final _signals = RegExp(
    r'(sinh|cosh|tanh|sin|cos|tan|ln|log|exp|cbrt|root|abs|ncr|npr)\s*\(|'
    r'\b(sin|cos|tan|ln|log)\s*\d|[!∛°⁻]|(?<![a-z])e\s*\^',
  );

  /// Uses a calculator function or sign, so it is a calculation rather than
  /// plain arithmetic or algebra.
  static bool looksScientific(String text) =>
      _signals.hasMatch(text.toLowerCase());

  static CalcResult evaluate(String input) {
    final prepared = _prepare(input);
    final p = _Parser(prepared.text, forceRad: prepared.rad);
    final v = p.parseAll();
    if (v.isNaN || v.isInfinite) {
      throw const CalcMathError('That has no real value.');
    }
    return CalcResult(
      value: v.abs() < 1e-12 ? 0 : v,
      calls: p.calls,
      trig: p.trig,
      logs: p.logs,
      degrees: p.usedDegrees,
      radians: p.usedRadians,
    );
  }

  static const _sup = '⁰¹²³⁴⁵⁶⁷⁸⁹';

  static ({String text, bool rad}) _prepare(String input) {
    var t = input.toLowerCase().trim();
    // "= ?" left at the end, as on a calculator.
    t = t.replaceFirst(RegExp(r'[\s=?]+$'), '');
    var rad = false;
    t = t.replaceAllMapped(RegExp(r'\b(rad|radians)\b'), (_) {
      rad = true;
      return '';
    });
    t = t.replaceAll(RegExp(r'\b(deg|degrees)\b'), '°');
    const map = {
      '−': '-', '–': '-', '—': '-', '‒': '-', //
      '×': '*', '·': '*', '⋅': '*', '∙': '*',
      '÷': '/', 'π': 'pi', '√': 'sqrt', '∛': 'cbrt',
      '½': '(1/2)', '¼': '(1/4)', '¾': '(3/4)',
      '[': '(', ']': ')', '{': '(', '}': ')',
    };
    map.forEach((k, v) => t = t.replaceAll(k, v));
    for (final f in const ['sin', 'cos', 'tan']) {
      t = t
          .replaceAll('$f⁻¹', 'a$f')
          .replaceAll('arc$f', 'a$f')
          .replaceAll(RegExp('$f\\s*\\^\\s*\\(?\\s*-\\s*1\\s*\\)?'), 'a$f');
    }
    t = t.replaceAllMapped(RegExp('⁻?[$_sup]+'), (m) {
      final s = m.group(0)!;
      final neg = s.startsWith('⁻');
      final digits = (neg ? s.substring(1) : s)
          .split('')
          .map((c) => _sup.indexOf(c))
          .join();
      return neg ? '^(-$digits)' : '^$digits';
    });
    return (text: t.replaceAll(RegExp(r'\s+'), ''), rad: rad);
  }
}

class _Parser {
  final String s;
  final bool forceRad;
  int i = 0;

  final List<CalcCall> calls = [];
  bool trig = false;
  bool logs = false;
  bool usedDegrees = false;
  bool usedRadians = false;

  // Counters so a call can tell whether its angle held π or a ° sign.
  int _pis = 0;
  int _degreeSigns = 0;

  _Parser(this.s, {required this.forceRad});

  String? get _peek => i < s.length ? s[i] : null;

  bool _eat(String ch) {
    if (_peek == ch) {
      i++;
      return true;
    }
    return false;
  }

  static bool _isDigit(String? c) =>
      c != null && c.codeUnitAt(0) >= 48 && c.codeUnitAt(0) <= 57;

  static bool _isLetter(String? c) =>
      c != null && c.codeUnitAt(0) >= 97 && c.codeUnitAt(0) <= 122;

  double parseAll() {
    if (s.isEmpty) throw const CalcNotUnderstood();
    final v = _expr();
    if (i != s.length) throw const CalcNotUnderstood();
    return v;
  }

  double _expr() {
    var v = _term();
    while (true) {
      if (_eat('+')) {
        v += _term();
      } else if (_eat('-')) {
        v -= _term();
      } else {
        return v;
      }
    }
  }

  double _term() {
    var v = _unary();
    while (true) {
      if (_eat('*')) {
        v *= _unary();
      } else if (_eat('/')) {
        final d = _unary();
        if (d == 0) {
          throw const CalcMathError('That divides by zero, so it is undefined.');
        }
        v /= d;
      } else if (_peek == '(' || _isLetter(_peek)) {
        // Implied multiplication: 2π, 3sin(30), (2)(3).
        v *= _power();
      } else {
        return v;
      }
    }
  }

  double _unary() {
    if (_eat('-')) return -_unary();
    if (_eat('+')) return _unary();
    return _power();
  }

  double _power() {
    final base = _postfix();
    if (_eat('^')) {
      final e = _unary();
      final r = math.pow(base, e).toDouble();
      if (r.isNaN) {
        throw const CalcMathError('That power is not a real number.');
      }
      if (r.isInfinite) {
        throw const CalcMathError('That number is too large to work out.');
      }
      return r;
    }
    return base;
  }

  double _postfix() {
    final start = i;
    var v = _atom();
    while (true) {
      if (_eat('!')) {
        final f = _factorial(v);
        calls.add(CalcCall('${_show(s.substring(start, i - 1))}!', f));
        v = f;
      } else if (_eat('%')) {
        v /= 100;
      } else if (_eat('°')) {
        _degreeSigns++;
      } else {
        return v;
      }
    }
  }

  double _atom() {
    final c = _peek;
    if (c == null) throw const CalcNotUnderstood();
    if (_isDigit(c) || c == '.') {
      final start = i;
      while (_isDigit(_peek) || _peek == '.') {
        i++;
      }
      final v = double.tryParse(s.substring(start, i));
      if (v == null) throw const CalcNotUnderstood();
      return v;
    }
    if (_eat('(')) {
      final v = _expr();
      if (!_eat(')')) throw const CalcNotUnderstood();
      return v;
    }
    if (_isLetter(c)) {
      final start = i;
      while (_isLetter(_peek)) {
        i++;
      }
      final name = s.substring(start, i);
      if (name == 'pi') {
        _pis++;
        return math.pi;
      }
      if (name == 'e') return math.e;
      if (!ScientificCalc._functions.contains(name)) {
        throw const CalcNotUnderstood();
      }
      return _call(name, start);
    }
    throw const CalcNotUnderstood();
  }

  double _call(String name, int start) {
    final pis = _pis;
    final degs = _degreeSigns;
    final args = <double>[];
    if (_eat('(')) {
      args.add(_expr());
      while (_eat(',')) {
        args.add(_expr());
      }
      if (!_eat(')')) throw const CalcNotUnderstood();
    } else {
      // "sin 30", "√2": the function takes the next number.
      args.add(_postfix());
    }
    final wanted = switch (name) {
      'root' || 'ncr' || 'npr' => 2,
      'log' => args.length == 2 ? 2 : 1,
      _ => 1,
    };
    if (args.length != wanted) throw const CalcNotUnderstood();

    final source = s.substring(start, i);
    final x = args.first;
    var shown = _show(source);
    var degreesOut = false;
    double v;

    // Angle unit for sin/cos/tan: a ° sign wins, then "rad" or π.
    bool radians() {
      if (_degreeSigns > degs) return false;
      return forceRad || _pis > pis;
    }

    switch (name) {
      case 'sin' || 'cos' || 'tan':
        trig = true;
        final rad = radians();
        if (rad) {
          usedRadians = true;
        } else {
          usedDegrees = true;
        }
        if (!rad && RegExp(r'^[a-z]+\(?[\d.]+\)?$').hasMatch(source)) {
          shown = shown.replaceFirstMapped(
            RegExp(r'([\d.]+)(\)?)$'),
            (m) => '${m[1]}°${m[2]}',
          );
        }
        final a = rad ? x : x * math.pi / 180;
        if (name == 'tan' && math.cos(a).abs() < 1e-12) {
          throw CalcMathError('$shown is undefined: tan has no value there.');
        }
        v = switch (name) {
          'sin' => math.sin(a),
          'cos' => math.cos(a),
          _ => math.tan(a),
        };
      case 'asin' || 'acos':
        trig = true;
        if (x < -1 || x > 1) {
          throw CalcMathError(
            '${name == 'asin' ? 'sin⁻¹' : 'cos⁻¹'} only takes values from −1 to 1.',
          );
        }
        v = name == 'asin' ? math.asin(x) : math.acos(x);
        if (!forceRad) {
          v = v * 180 / math.pi;
          degreesOut = true;
          usedDegrees = true;
        } else {
          usedRadians = true;
        }
      case 'atan':
        trig = true;
        v = math.atan(x);
        if (!forceRad) {
          v = v * 180 / math.pi;
          degreesOut = true;
          usedDegrees = true;
        } else {
          usedRadians = true;
        }
      case 'sinh':
        v = (math.exp(x) - math.exp(-x)) / 2;
      case 'cosh':
        v = (math.exp(x) + math.exp(-x)) / 2;
      case 'tanh':
        final a = math.exp(2 * x);
        v = a.isInfinite ? 1 : (a - 1) / (a + 1);
      case 'ln' || 'log':
        logs = true;
        if (x <= 0) {
          throw const CalcMathError('ln and log only take numbers above 0.');
        }
        if (name == 'ln') {
          v = math.log(x);
        } else if (args.length == 2) {
          final b = args[1];
          if (b <= 0 || b == 1) {
            throw const CalcMathError(
              'A log base must be above 0 and not 1.',
            );
          }
          v = math.log(x) / math.log(b);
        } else {
          v = math.log(x) / math.ln10;
        }
      case 'exp':
        v = math.exp(x);
      case 'sqrt':
        if (x < 0) {
          throw const CalcMathError(
            'That needs the square root of a negative number.',
          );
        }
        v = math.sqrt(x);
      case 'cbrt':
        v = x < 0 ? -math.pow(-x, 1 / 3).toDouble() : math.pow(x, 1 / 3).toDouble();
      case 'root':
        final n = x;
        final y = args[1];
        if (n == 0) throw const CalcMathError('A 0th root does not exist.');
        final odd = n == n.roundToDouble() && n.round().isOdd;
        if (y < 0 && !odd) {
          throw const CalcMathError(
            'An even root of a negative number is not real.',
          );
        }
        v = y < 0 ? -math.pow(-y, 1 / n).toDouble() : math.pow(y, 1 / n).toDouble();
        shown = '${_supOf(n)}√${_show(_num(y))}';
      case 'abs':
        v = x.abs();
        final inner = source.startsWith('abs(')
            ? source.substring(4, source.length - 1)
            : source.substring(3);
        shown = '|${_show(inner)}|';
      case 'ncr' || 'npr':
        final n = x;
        final r = args[1];
        if (n != n.roundToDouble() ||
            r != r.roundToDouble() ||
            n < 0 ||
            r < 0 ||
            r > n) {
          throw const CalcMathError(
            'nCr and nPr need whole numbers with 0 ≤ r ≤ n.',
          );
        }
        if (n > 1000) {
          throw const CalcMathError('That number is too large to work out.');
        }
        final ni = n.round();
        final ri = r.round();
        var p = 1.0;
        for (var k = 0; k < ri; k++) {
          p *= ni - k;
        }
        if (name == 'ncr') {
          for (var k = 2; k <= ri; k++) {
            p /= k;
          }
          p = p.roundToDouble();
        }
        v = p;
        shown = '${_num(n)}${name == 'ncr' ? 'C' : 'P'}${_num(r)}';
      default:
        throw const CalcNotUnderstood();
    }
    if (v.isNaN || v.isInfinite) {
      throw const CalcMathError('That number is too large to work out.');
    }
    if (v.abs() < 1e-12) v = 0;
    calls.add(CalcCall(shown, v, degreesOut: degreesOut));
    return v;
  }

  static double _factorial(double v) {
    if (v < 0 || v != v.roundToDouble()) {
      throw const CalcMathError(
        'Factorial (!) only works on whole numbers from 0 up.',
      );
    }
    if (v > 170) {
      throw const CalcMathError('That factorial is too large to work out.');
    }
    var r = 1.0;
    for (var k = 2; k <= v.round(); k++) {
      r *= k;
    }
    return r;
  }

  static String _num(double v) => v == v.roundToDouble()
      ? v.round().toString()
      : v.toString();

  static String _supOf(double n) {
    if (n == 2) return '';
    if (n != n.roundToDouble() || n < 0) return '(${_num(n)})';
    return n
        .round()
        .toString()
        .split('')
        .map((d) => ScientificCalc._sup[int.parse(d)])
        .join();
  }

  /// Back to readable maths for the steps.
  static String _show(String t) => t
      .replaceAll('asin', 'sin⁻¹')
      .replaceAll('acos', 'cos⁻¹')
      .replaceAll('atan', 'tan⁻¹')
      .replaceAll('sqrt', '√')
      .replaceAll('cbrt', '∛')
      .replaceAll('pi', 'π')
      .replaceAll('*', '×')
      .replaceAll('-', '−')
      .replaceAll(',', ', ');
}
