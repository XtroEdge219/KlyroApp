import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/data/question_bank.dart';
import 'package:studybuddy/core/services/math_solver.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';
import 'package:studybuddy/core/widgets/glass.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/student/student_attempt_review.dart';
import 'package:studybuddy/screens/student/student_solver_and_mcqs.dart';

import 'test_helpers.dart';

/// Lets the static toast timer (2.2s) fire so no timer is left pending.
Future<void> flushToast(WidgetTester tester) =>
    tester.pump(const Duration(milliseconds: 2400));

bool _exists(Finder f) {
  try {
    return f.evaluate().isNotEmpty;
  } on StateError {
    return false; // `.first` on an empty finder
  }
}

Future<void> reveal(WidgetTester tester, Finder finder) async {
  // The list builds lazily: scroll until the target exists, then centre it.
  final scrollable = find.byType(Scrollable).first;
  for (var i = 0; i < 60 && !_exists(finder); i++) {
    await tester.drag(scrollable, const Offset(0, -200));
    await tester.pump();
  }
  await tester.scrollUntilVisible(finder, 200, scrollable: scrollable);
  await tester.pump();
}

void main() {
  setUp(() => MathSolver.recentProblems.clear());

  group('MathSolver', () {
    test('linear equation', () {
      final r = MathSolver.solve('2x + 6 = 14');
      expect(r.solved, isTrue);
      expect(r.answer, 'x = 4');
      expect(r.steps.length, greaterThanOrEqualTo(3));
      expect(r.checkAnswer('x = 4'), isTrue);
      expect(r.checkAnswer('5'), isFalse);
    });

    test('quadratic with two roots, repeated root and no real roots', () {
      final r = MathSolver.solve('x² − 5x + 6 = 0');
      expect(r.answer, 'x = 2 or x = 3');
      expect(r.checkAnswer('2, 3'), isTrue);
      expect(r.checkAnswer('x = 3 or x = 2'), isTrue);
      expect(r.checkAnswer('2'), isFalse);
      expect(r.checkAnswer('2, 4'), isFalse);

      final rep = MathSolver.solve('x^2 - 2x + 1 = 0');
      expect(rep.answer, contains('repeated'));
      final none = MathSolver.solve('x^2 + 4 = 0');
      expect(none.solved, isTrue);
      expect(none.answer, contains('No real roots'));
    });

    test('derivative and integral', () {
      final d = MathSolver.solve('Derivative of x³');
      expect(d.topic, 'Calculus');
      expect(d.answer, 'f′(x) = 3x²');
      expect(d.checkAnswer('3x^2'), isTrue);
      expect(d.checkAnswer("f'(x) = 3x²"), isTrue);
      expect(d.checkAnswer('3x'), isFalse);

      final i = MathSolver.solve('integral of 2x');
      expect(i.answer, 'x² + C');
      expect(i.checkAnswer('x^2 + C'), isTrue);
      expect(i.checkAnswer('x^3'), isFalse);
    });

    test('geometry', () {
      expect(
        MathSolver.solve('Area of circle r = 3').answer,
        contains('28.27'),
      );
      expect(
        MathSolver.solve('circumference of circle radius 2').answer,
        contains('12.57'),
      );
      final p = MathSolver.solve('right triangle legs 3 and 4');
      expect(p.answer, 'c = 5');
      expect(p.practiceTopic, 'Geometry');
    });

    test('kinematics is physics', () {
      final r = MathSolver.solve('v = u + at, u = 2, a = 3, t = 4');
      expect(r.answer, 'v = 14 m/s');
      expect(r.subject, 'Physics');
      expect(r.practiceTopic, 'Mechanics');
    });

    test('percentage and arithmetic', () {
      expect(MathSolver.solve('20% of 150').answer, '30');
      expect(MathSolver.solve('(3 + 5) * 2 - 4/2').answer, '14');
    });

    test('unsupported input is friendly and offers suggestions', () {
      final r = MathSolver.solve('tell me a joke');
      expect(r.solved, isFalse);
      expect(r.message, contains("can't solve that yet"));
      expect(r.suggestions, isNotEmpty);
      expect(MathSolver.solve('12 / 0').solved, isFalse);
      expect(MathSolver.solve('').solved, isFalse);
    });

    test('plain text export and recents', () {
      final r = MathSolver.solve('2x + 6 = 14');
      expect(r.plainText, contains('x = 4'));
      MathSolver.remember('a');
      MathSolver.remember('b');
      MathSolver.remember('a');
      expect(MathSolver.recentProblems.first, 'a');
      expect(MathSolver.recentProblems.where((e) => e == 'a').length, 1);
    });
  });

  group('Solver screens', () {
    testWidgets('solve is disabled until text is entered, then shows x = 4', (
      tester,
    ) async {
      await pumpApp(tester, const SolveProblemInputScreen());
      expect(find.text('Solver'), findsWidgets);
      expect(find.textContaining('works offline'), findsOneWidget);

      // Disabled: tapping does nothing.
      await tester.tap(find.text('Solve'));
      await tester.pumpAndSettle();
      expect(find.text('Solution'), findsNothing);

      await tester.tap(find.text('2x + 6 = 14'));
      await tester.pump();
      await tester.tap(find.text('Solve'));
      await tester.pumpAndSettle();
      expect(find.text('Solution'), findsWidgets);
      await reveal(tester, find.text('x = 4'));
      expect(find.text('x = 4'), findsWidgets);
      expect(MathSolver.recentProblems, contains('2x + 6 = 14'));
    });

    testWidgets('examples sit in one sideways row the mouse wheel moves', (
      tester,
    ) async {
      await pumpApp(tester, const SolveProblemInputScreen());
      expect(find.text('Type or paste a problem…'), findsOneWidget);

      final first = find.text(MathSolver.examples.first);
      final last = find.text(MathSolver.examples.last);
      // One row: every chip shares the first chip's line.
      final y = tester.getCenter(first).dy;
      for (final e in MathSolver.examples) {
        expect(tester.getCenter(find.text(e)).dy, y, reason: e);
      }

      // Hovering a chip lifts it a little; leaving puts it back.
      final before = tester.getCenter(first).dx;
      final pointer = TestPointer(99, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(pointer.hover(tester.getCenter(first)));
      await tester.pumpAndSettle();
      expect(tester.getCenter(first).dy, closeTo(y - 2, 0.01));
      await tester.sendEventToBinding(pointer.hover(const Offset(195, 5)));
      await tester.pumpAndSettle();
      expect(tester.getCenter(first).dy, y);

      // A vertical wheel over the row scrolls it sideways, not the page.
      await tester.sendEventToBinding(pointer.hover(tester.getCenter(first)));
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, 120)));
      await tester.sendEventToBinding(pointer.removePointer());
      await tester.pump();
      expect(tester.getCenter(first).dx, lessThan(before));
      expect(tester.getCenter(first).dy, y);

      // Dragging reaches the last example, and tapping it fills the field.
      await tester.dragFrom(Offset(195, y), const Offset(-1200, 0));
      await tester.pumpAndSettle();
      await tester.tap(last);
      await tester.pump();
      expect(
        tester
            .widget<CupertinoTextField>(find.byType(CupertinoTextField))
            .controller!
            .text,
        MathSolver.examples.last,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('typed quadratic shows two roots and recents reopen', (
      tester,
    ) async {
      await pumpApp(tester, const SolveProblemInputScreen());
      await tester.enterText(
        find.byType(CupertinoTextField),
        'x² − 5x + 6 = 0',
      );
      await tester.pump();
      await tester.tap(find.text('Solve'));
      await tester.pumpAndSettle();
      await reveal(tester, find.text('x = 2 or x = 3'));
      expect(find.text('x = 2 or x = 3'), findsWidgets);

      await tester.tap(find.byType(GlassBackButton).last);
      await tester.pumpAndSettle();
      final recent = find.widgetWithText(AppRow, 'x² − 5x + 6 = 0');
      await reveal(tester, recent);
      await tester.pump();
      await tester.tap(recent);
      await tester.pumpAndSettle();
      await reveal(tester, find.text('x = 2 or x = 3'));
      expect(find.text('x = 2 or x = 3'), findsWidgets);
    });

    testWidgets('unsupported problem shows friendly message', (tester) async {
      await pumpApp(
        tester,
        const ProblemSolutionScreen(problem: 'tell me a joke'),
      );
      expect(find.textContaining("can't solve that yet"), findsOneWidget);
      expect(find.text('TRY ONE OF THESE'), findsOneWidget);
      expect(find.text('Check my answer'), findsNothing);
    });

    testWidgets('check my answer, flashcard, copy', (tester) async {
      final state = await pumpApp(
        tester,
        const ProblemSolutionScreen(problem: '2x + 6 = 14'),
      );
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await reveal(tester, find.text('Check my answer'));
      await tester.pump();
      await tester.tap(find.text('Check my answer'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(CupertinoTextField).last, 'x = 5');
      await tester.pump();
      await tester.tap(find.text('Check').last);
      await tester.pump();
      expect(find.textContaining('Not quite'), findsOneWidget);
      await tester.enterText(find.byType(CupertinoTextField).last, 'x = 4');
      await tester.pump();
      await tester.tap(find.text('Check').last);
      await tester.pump();
      expect(find.textContaining('Correct'), findsOneWidget);
      // Dismiss the sheet by tapping the barrier.
      await tester.tapAt(const Offset(195, 20));
      await tester.pumpAndSettle();

      final before = state.flashcards.length;
      await reveal(tester, find.text('Make flashcard'));
      await tester.pump();
      await tester.tap(find.text('Make flashcard'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(state.flashcards.length, before + 1);
      expect(find.text('Flashcard saved'), findsWidgets);
      await flushToast(tester);

      await reveal(tester, find.text('Copy solution'));
      await tester.pump();
      await tester.tap(find.text('Copy solution'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Solution copied'), findsOneWidget);
      expect(copied, contains('x = 4'));
      await flushToast(tester);
    });

    testWidgets('practice similar opens an MCQ set', (tester) async {
      await pumpApp(
        tester,
        const ProblemSolutionScreen(problem: 'Derivative of x³'),
      );
      await reveal(tester, find.text('Practice similar'));
      await tester.pump();
      await tester.tap(find.text('Practice similar'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Question 1 of'), findsOneWidget);
    });
  });

  group('MCQ practice', () {
    testWidgets('full flow records an attempt and shows the score', (
      tester,
    ) async {
      final qs = QuestionBank.pick(subject: 'Physics', count: 3, seed: 1);
      final state = await pumpApp(
        tester,
        McqPracticeScreen(title: 'Physics practice', questions: qs),
        state: AppState(seed: false),
      );
      expect(state.attempts, isEmpty);

      for (var i = 0; i < qs.length; i++) {
        expect(find.text('Question ${i + 1} of ${qs.length}'), findsOneWidget);
        // Check is disabled until something is selected.
        await tester.tap(find.text('Check answer'));
        await tester.pump();
        expect(find.text('Explanation'), findsNothing);

        await tester.tap(find.text(qs[i].options[qs[i].correct]).first);
        await tester.pump();
        await tester.tap(find.text('Check answer'));
        await tester.pump();
        expect(find.text('Explanation'), findsOneWidget);
        expect(find.text('Correct'), findsOneWidget);
        await tester.tap(
          find.text(i == qs.length - 1 ? 'Finish' : 'Next question'),
        );
        await tester.pumpAndSettle();
      }

      expect(state.attempts.length, 1);
      final a = state.attempts.first;
      expect(a.kind, AttemptKind.practice);
      expect(a.percent, 100);
      expect(a.answers.every((e) => e != null), isTrue);
      expect(find.text('100%'), findsOneWidget);
      expect(find.text('Review answers'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);
    });

    testWidgets('wrong answers and skips score less, review filters', (
      tester,
    ) async {
      final qs = QuestionBank.pick(subject: 'Physics', count: 3, seed: 2);
      final state = await pumpApp(
        tester,
        McqPracticeScreen(title: 'Mixed bag', questions: qs),
        state: AppState(seed: false),
      );
      // Q1 wrong.
      final wrong = (qs[0].correct + 1) % qs[0].options.length;
      await tester.tap(find.text(qs[0].options[wrong]).first);
      await tester.pump();
      await tester.tap(find.text('Check answer'));
      await tester.pump();
      expect(find.text('Not quite'), findsOneWidget);
      await tester.tap(find.text('Next question'));
      await tester.pumpAndSettle();
      // Q2 skipped.
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();
      // Q3 right.
      await tester.tap(find.text(qs[2].options[qs[2].correct]).first);
      await tester.pump();
      await tester.tap(find.text('Check answer'));
      await tester.pump();
      await tester.tap(find.text('Finish'));
      await tester.pumpAndSettle();

      final a = state.attempts.first;
      expect(a.answers[1], isNull);
      expect(a.correctCount, 1);
      expect(find.text('33%'), findsOneWidget);
      expect(find.textContaining('Retry missed (2)'), findsOneWidget);

      await tester.tap(find.text('Review answers'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Incorrect').first);
      await tester.pumpAndSettle();
      expect(find.text(qs[0].text), findsOneWidget);
      expect(find.text(qs[2].text), findsNothing);
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      await reveal(tester, find.text(qs[2].text));
      expect(find.text(qs[2].text), findsOneWidget);
    });

    testWidgets('closing asks for confirmation', (tester) async {
      final qs = QuestionBank.pick(count: 3);
      final state = await pumpApp(
        tester,
        Builder(
          builder: (context) => CupertinoButton(
            child: const Text('open'),
            onPressed: () => Navigator.of(context).push(
              CupertinoPageRoute<void>(
                builder: (_) => McqPracticeScreen(title: 't', questions: qs),
              ),
            ),
          ),
        ),
        state: AppState(seed: false),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Close practice'));
      await tester.pumpAndSettle();
      expect(find.text('End this practice set?'), findsOneWidget);
      await tester.tap(find.text('Keep going'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Question 1 of 3'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Close practice'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('End set'));
      await tester.pumpAndSettle();
      expect(find.text('open'), findsOneWidget);
      expect(state.attempts, isEmpty);
    });
  });

  group('Practice setup', () {
    testWidgets('configure and start', (tester) async {
      final state = await pumpApp(tester, const GenerateMcqsSetupScreen());
      expect(find.text('Practice'), findsWidgets);
      expect(find.textContaining('Avg score'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Start practice · 10 questions'),
        findsOneWidget,
      );
      expect(find.text('10 Qs • Mixed'), findsOneWidget);
      expect(state.attempts, isNotEmpty);

      await reveal(tester, find.text('Physics').first);
      await tester.tap(find.text('Physics').first);
      await tester.pump();
      await reveal(tester, find.text('Hard'));
      await tester.tap(find.text('Hard'));
      await tester.pump();

      expect(find.text('10 Qs • Physics'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel(RegExp('^Start practice')));
      await tester.pumpAndSettle();
      expect(find.text('Question 1 of 10'), findsOneWidget);
    });

    testWidgets('library doc selects its subject and recent attempt opens', (
      tester,
    ) async {
      final state = await pumpApp(tester, const GenerateMcqsSetupScreen());
      final doc = state.docs.first;
      final docFinder = find.text(doc.title, skipOffstage: false);
      await reveal(tester, docFinder.first);
      await tester.pump();
      await tester.tap(docFinder.first);
      await tester.pump();

      final attempt = state.attempts.first;
      final attemptFinder = find.text(attempt.title, skipOffstage: false);
      await reveal(tester, attemptFinder.first);
      await tester.pump();
      await tester.tap(attemptFinder.first);
      await tester.pumpAndSettle();
      expect(find.text('${attempt.percent}%'), findsOneWidget);
    });

    testWidgets('empty history shows empty copy', (tester) async {
      await pumpApp(
        tester,
        const GenerateMcqsSetupScreen(),
        state: AppState(seed: false),
      );
      expect(find.text('No practice yet'), findsOneWidget);
      await reveal(tester, find.textContaining('Finish a practice set'));
      expect(find.textContaining('Finish a practice set'), findsOneWidget);
    });
  });

  group('No overflow at 320x568', () {
    const small = Size(320, 568);

    testWidgets('solver input', (tester) async {
      await pumpApp(tester, const SolveProblemInputScreen(), size: small);
      expect(tester.takeException(), isNull);
    });

    testWidgets('solution', (tester) async {
      await pumpApp(
        tester,
        const ProblemSolutionScreen(problem: 'x² − 5x + 6 = 0'),
        size: small,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('unsupported solution', (tester) async {
      await pumpApp(
        tester,
        const ProblemSolutionScreen(problem: 'hello there'),
        size: small,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('setup', (tester) async {
      await pumpApp(tester, const GenerateMcqsSetupScreen(), size: small);
      expect(tester.takeException(), isNull);
    });

    testWidgets('practice question with explanation', (tester) async {
      final qs = QuestionBank.pick(count: 3, seed: 5);
      await pumpApp(
        tester,
        McqPracticeScreen(title: 'x', questions: qs),
        size: small,
      );
      await tester.tap(find.text(qs[0].options[0]).first);
      await tester.pump();
      await tester.tap(find.text('Check answer'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('results and review', (tester) async {
      final qs = QuestionBank.pick(count: 4, seed: 9);
      final attempt = QuizAttempt(
        id: 'z',
        title: 'A rather long practice set title for narrow phones',
        kind: AttemptKind.practice,
        date: DateTime.now(),
        questions: qs,
        answers: [qs[0].correct, null, 0, 1],
      );
      await pumpApp(
        tester,
        AttemptResultsScreen(attempt: attempt),
        size: small,
      );
      expect(tester.takeException(), isNull);
      await pumpApp(tester, AttemptReviewScreen(attempt: attempt), size: small);
      expect(tester.takeException(), isNull);
    });
  });
}
