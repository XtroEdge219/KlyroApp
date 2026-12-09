import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/services/math_solver.dart';
import 'package:studybuddy/core/services/solver/scientific_calc.dart';

double _v(String s) => ScientificCalc.evaluate(s).value;

void main() {
  group('ScientificCalc', () {
    test('trig works in degrees by default', () {
      expect(_v('sin(30)'), closeTo(0.5, 1e-9));
      expect(_v('cos(60°)'), closeTo(0.5, 1e-9));
      expect(_v('tan(45)'), closeTo(1, 1e-9));
      expect(_v('sin30'), closeTo(0.5, 1e-9));
    });

    test('π or "rad" switches to radians', () {
      expect(_v('sin(π/2)'), closeTo(1, 1e-9));
      expect(_v('cos(0.5 rad)'), closeTo(0.8775825619, 1e-9));
    });

    test('inverse trig answers in degrees', () {
      expect(_v('sin⁻¹(0.5)'), closeTo(30, 1e-9));
      expect(_v('arctan(1)'), closeTo(45, 1e-9));
      expect(_v('cos^-1(0)'), closeTo(90, 1e-9));
    });

    test('logs, powers and roots', () {
      expect(_v('log(100)'), closeTo(2, 1e-12));
      expect(_v('ln(e)'), closeTo(1, 1e-12));
      expect(_v('log(8, 2)'), closeTo(3, 1e-12));
      expect(_v('e^(0)'), closeTo(1, 1e-12));
      expect(_v('10^(3)'), closeTo(1000, 1e-9));
      expect(_v('√(16) + 2'), closeTo(6, 1e-12));
      expect(_v('∛(27)'), closeTo(3, 1e-12));
      expect(_v('root(4, 81)'), closeTo(3, 1e-12));
      expect(_v('2^3^2'), closeTo(512, 1e-9), reason: 'right-associative');
      expect(_v('3²+4²'), closeTo(25, 1e-12));
      expect(_v('4⁻¹'), closeTo(0.25, 1e-12));
    });

    test('factorials, combinations and absolute value', () {
      expect(_v('5!'), 120);
      expect(_v('nCr(5, 2)'), 10);
      expect(_v('nPr(5, 2)'), 20);
      expect(_v('abs(-7) + 1'), 8);
      expect(_v('2(3+4)'), 14, reason: 'implied multiplication');
      expect(_v('12 × 3 ÷ 4 − 1'), 8);
    });

    test('maths errors are explained, not crashes', () {
      expect(() => _v('tan(90)'), throwsA(isA<CalcMathError>()));
      expect(() => _v('log(-1)'), throwsA(isA<CalcMathError>()));
      expect(() => _v('√(-4)'), throwsA(isA<CalcMathError>()));
      expect(() => _v('(-3)!'), throwsA(isA<CalcMathError>()));
      expect(() => _v('sin('), throwsA(isA<CalcNotUnderstood>()));
    });

    test('only claims input that looks scientific', () {
      expect(ScientificCalc.looksScientific('sin(30) + log(100)'), isTrue);
      expect(ScientificCalc.looksScientific('5!'), isTrue);
      expect(ScientificCalc.looksScientific('2x + 6 = 14'), isFalse);
      expect(ScientificCalc.looksScientific('A train travels 60 km'), isFalse);
    });
  });

  group('MathSolver scientific calculations', () {
    test('solves with steps and a checkable value', () {
      final r = MathSolver.solve('sin(30°) + log(100)');
      expect(r.solved, isTrue);
      expect(r.title, 'Scientific calculation');
      expect(r.values.single, closeTo(2.5, 1e-9));
      expect(r.steps.length, greaterThanOrEqualTo(2));
      expect(r.answer, contains('2.5'));
    });

    test('an undefined value is explained, not sent to AI', () {
      final r = MathSolver.solve('tan(90)');
      expect(r.solved, isFalse);
      expect(r.notRecognised, isFalse);
      expect(r.message, isNot(SolveResult.notUnderstood));
    });

    test('word problems it does not know are left for the AI', () {
      final r = MathSolver.solve('Prove that the angles of a triangle add to 180');
      expect(r.notRecognised, isTrue);
    });

    test('equations still use the equation solver', () {
      final r = MathSolver.solve('2x + 6 = 14');
      expect(r.solved, isTrue);
      expect(r.values, [4]);
    });
  });
}
