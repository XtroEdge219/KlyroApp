import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/navigation/tab_scaffolds.dart';
import 'package:studybuddy/core/services/speech_service.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/core/widgets/glass.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';
import 'package:studybuddy/core/widgets/question_card.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/student/student_attempt_review.dart';
import 'package:studybuddy/screens/student/student_home_and_chat.dart';
import 'package:studybuddy/screens/student/student_tests_and_profile.dart';

import 'test_helpers.dart';

const _small = Size(320, 568);
const _tall = Size(390, 1500);

const _fileQ = [
  McqQuestion(
    id: 'f1',
    subject: 'Biology',
    topic: 'Cells',
    text: 'What is the powerhouse of the cell?',
    options: ['Nucleus', 'Mitochondrion', 'Ribosome', 'Golgi'],
    correct: 1,
    explanation: 'Mitochondria make ATP.',
  ),
  McqQuestion(
    id: 'f2',
    subject: 'Biology',
    topic: 'Cells',
    text: 'Where is DNA stored?',
    options: ['Nucleus', 'Vacuole', 'Membrane', 'Wall'],
    correct: 0,
    explanation: 'The nucleus holds DNA.',
  ),
];

SavedQuiz _savedQuiz() => SavedQuiz(
  id: 'sq1',
  title: 'Cell biology',
  createdAt: DateTime(2026, 3, 1),
  difficulty: 2,
  sourceNames: const ['cells.pdf'],
  questions: _fileQ,
);

Finder _sem(String label) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.label == label,
  description: 'Semantics "$label"',
);

/// Letter of the option currently marked selected, or null.
String? _selectedOption(WidgetTester tester) {
  for (final w in tester.widgetList<Semantics>(find.byType(Semantics))) {
    final label = w.properties.label;
    if (w.properties.selected == true &&
        label != null &&
        label.startsWith('Option ')) {
      return label.substring(7, 8);
    }
  }
  return null;
}

Future<void> _settle(WidgetTester tester) =>
    tester.pumpAndSettle(const Duration(milliseconds: 100));

/// Lets any AppToast timer finish so no timer is left pending.
Future<void> _drainToast(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 3));

Future<void> _agree(WidgetTester tester) async {
  await tester.tap(find.text('I read and understand the test rules'));
  await tester.pump(const Duration(milliseconds: 200));
}

Future<AppState> _startTest(
  WidgetTester tester, {
  TestConfig config = const TestConfig(
    subject: 'Biology',
    questionCount: 10,
    durationMinutes: 15,
  ),
  Size size = const Size(390, 844),
}) async {
  final state = await pumpApp(
    tester,
    TestInstructionsScreen(config: config),
    size: size,
  );
  await _agree(tester);
  await tester.tap(find.text('Start test'));
  await _settle(tester);
  return state;
}

Future<void> _scrollTo(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(
    f,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.ensureVisible(f);
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  _marksTests();

  testWidgets('Mock test and Instructions cover the tab bar', (tester) async {
    await pumpApp(tester, const StudentMainTabScaffold());
    await tester.pumpAndSettle();
    expect(find.byType(GlassTabBar), findsOneWidget);

    final action = find.text('Take a test');
    await tester.ensureVisible(action);
    await tester.pumpAndSettle();
    await tester.tap(action);
    await _settle(tester);
    expect(find.byType(CreateTestScreen), findsOneWidget);
    expect(find.byType(GlassTabBar), findsNothing);

    await tester.tap(find.text('Continue'));
    await _settle(tester);
    expect(find.byType(TestInstructionsScreen), findsOneWidget);
    expect(find.byType(GlassTabBar), findsNothing);

    // Back out of both: the tabs return.
    await tester.tap(find.text('Go Back'));
    await _settle(tester);
    Navigator.of(tester.element(find.byType(CreateTestScreen))).pop();
    await _settle(tester);
    expect(find.byType(CreateTestScreen), findsNothing);
    expect(find.byType(GlassTabBar), findsOneWidget);
  });

  group('Instructions', () {
    const config = TestConfig(
      subject: 'Biology',
      questionCount: 10,
      durationMinutes: 15,
    );

    bool startEnabled(WidgetTester tester) =>
        tester.widget<Semantics>(_sem('Start test')).properties.enabled ??
        false;

    testWidgets('Start stays locked until the rules are acknowledged', (
      tester,
    ) async {
      await pumpApp(
        tester,
        const TestInstructionsScreen(config: config),
        size: _tall,
      );
      expect(find.text('I read and understand the test rules'), findsOneWidget);
      expect(find.text('10 Qs • 15m'), findsOneWidget);
      expect(startEnabled(tester), isFalse);

      await tester.tap(find.text('Start test'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(TestTakingScreen), findsNothing);

      await _agree(tester);
      expect(startEnabled(tester), isTrue);
      await _agree(tester);
      expect(startEnabled(tester), isFalse);
    });

    testWidgets('ticking every rule ticks the master box, and back', (
      tester,
    ) async {
      await pumpApp(
        tester,
        const TestInstructionsScreen(config: config),
        size: _tall,
      );
      for (final t in [
        'Timed',
        'Flag and revisit',
        'Auto-submit at zero',
        'No AI help',
      ]) {
        expect(startEnabled(tester), isFalse);
        await tester.tap(find.text(t));
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(startEnabled(tester), isTrue);

      await tester.tap(find.text('Timed'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(startEnabled(tester), isFalse);
    });

    testWidgets('shows the grading scheme for the chosen marking', (
      tester,
    ) async {
      await pumpApp(
        tester,
        const TestInstructionsScreen(config: config),
        size: _tall,
      );
      expect(find.text('Grading scheme'), findsOneWidget);
      expect(find.text('+1 correct · 0 wrong · 0 skipped'), findsOneWidget);
      expect(find.text('Negative marking'), findsNothing);
      await tester.tap(find.text('Grading scheme'));
      await _settle(tester);
      expect(find.textContaining('nothing is taken away'), findsOneWidget);
    });

    testWidgets('negative marking adds its rule and changes the scheme', (
      tester,
    ) async {
      await pumpApp(
        tester,
        const TestInstructionsScreen(
          config: TestConfig(
            subject: 'Biology',
            questionCount: 10,
            durationMinutes: 15,
            negativeMarking: true,
          ),
        ),
        size: _tall,
      );
      expect(find.text('Negative marking'), findsOneWidget);
      expect(find.text('+1 correct · −0.25 wrong · 0 skipped'), findsOneWidget);
      // Five rules now, so all five must be ticked for the master box.
      for (final t in [
        'Timed',
        'Flag and revisit',
        'Auto-submit at zero',
        'Negative marking',
      ]) {
        await tester.tap(find.text(t));
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(startEnabled(tester), isFalse);
      await tester.tap(find.text('No AI help'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(startEnabled(tester), isTrue);
    });

    testWidgets('Go Back leaves the screen', (tester) async {
      await pumpApp(
        tester,
        Builder(
          builder: (context) => CupertinoButton(
            child: const Text('Open rules'),
            onPressed: () => Navigator.of(context).push(
              CupertinoPageRoute<void>(
                builder: (_) => const TestInstructionsScreen(config: config),
              ),
            ),
          ),
        ),
        size: _tall,
      );
      await tester.tap(find.text('Open rules'));
      await _settle(tester);
      expect(find.byType(TestInstructionsScreen), findsOneWidget);
      await tester.tap(find.text('Go Back'));
      await _settle(tester);
      expect(find.byType(TestInstructionsScreen), findsNothing);
    });

    testWidgets('fits a 320 px wide phone', (tester) async {
      await pumpApp(
        tester,
        const TestInstructionsScreen(config: config),
        size: const Size(320, 640),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Go Back'), findsOneWidget);
      expect(find.text('Start test'), findsOneWidget);
      await _agree(tester);
      expect(startEnabled(tester), isTrue);
    });
  });
  group('Create test', () {
    testWidgets('configures a test and continues to instructions', (
      tester,
    ) async {
      await pumpApp(tester, const CreateTestScreen(), size: _tall);

      expect(find.text('Mock test'), findsWidgets);
      expect(find.text('10 questions · 15 min'), findsOneWidget);

      await tester.tap(find.text('Biology'));
      await tester.pump();
      expect(find.textContaining('Biology · Mixed'), findsOneWidget);

      // Steppers: first plus = questions, second plus = duration.
      await tester.tap(find.byIcon(CupertinoIcons.plus).first);
      await tester.pump();
      await tester.pump();
      await tester.tap(find.byIcon(CupertinoIcons.plus).last);
      await tester.pump();
      await tester.pump();
      expect(find.text('11 questions · 20 min'), findsOneWidget);

      await tester.tap(find.text('Hard'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('Biology · Hard'), findsOneWidget);

      await tester.tap(find.text('Continue'));
      await _settle(tester);

      expect(find.byType(TestInstructionsScreen), findsOneWidget);
      expect(find.text('Start test'), findsOneWidget);
      expect(find.text('Auto-submit at zero'), findsOneWidget);
      expect(find.text('No AI help'), findsOneWidget);
      expect(find.textContaining('20 minutes'), findsOneWidget);
    });

    testWidgets('Exam options default to auto-submit and explanations', (
      tester,
    ) async {
      await pumpApp(tester, const CreateTestScreen(), size: _tall);
      expect(find.text('Exam options'.toUpperCase()), findsOneWidget);
      final switches = tester
          .widgetList<GlassSwitch>(find.byType(GlassSwitch))
          .map((w) => w.value)
          .toList();
      expect(switches, [true, true, false]);
      expect(find.text('Negative marking (−0.25)'), findsOneWidget);
    });

    testWidgets('exam options and source reach the instructions', (
      tester,
    ) async {
      await pumpApp(tester, const CreateTestScreen(), size: _tall);
      await tester.tap(find.text('Mixed').first); // subject chip
      await tester.pump();
      expect(find.textContaining('Mixed · Mixed'), findsOneWidget);
      await tester.tap(find.byType(GlassSwitch).first);
      await tester.tap(find.byType(GlassSwitch).last);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Continue'));
      await _settle(tester);
      expect(find.text('Mixed mock test'), findsOneWidget);
      expect(find.text('Manual submit'), findsOneWidget);
      expect(find.text('Negative marking'), findsOneWidget);
    });

    testWidgets('My Files needs a saved quiz; with one it sizes the test', (
      tester,
    ) async {
      final state = AppState();
      await pumpApp(
        tester,
        const CreateTestScreen(),
        state: state,
        size: _tall,
      );
      await tester.tap(find.text('My Files'));
      await tester.pump();
      expect(
        find.textContaining('Save a quiz from your files'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<AppButton>(find.widgetWithText(AppButton, 'Continue'))
            .onPressed,
        isNull,
      );

      state.saveQuiz(_savedQuiz());
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('have 2 questions'), findsOneWidget);
      expect(find.text('2 questions · 15 min'), findsOneWidget);
      expect(
        tester
            .widget<AppButton>(find.widgetWithText(AppButton, 'Continue'))
            .onPressed,
        isNotNull,
      );
    });

    testWidgets('stepper bounds are 5-20 questions and 5-60 min', (
      tester,
    ) async {
      await pumpApp(tester, const CreateTestScreen());
      for (var i = 0; i < 20; i++) {
        await tester.tap(find.byIcon(CupertinoIcons.plus).first);
        await tester.pump();
        await tester.tap(find.byIcon(CupertinoIcons.plus).last);
        await tester.pump();
      }
      await tester.pump();
      expect(find.text('20 questions · 60 min'), findsOneWidget);
      for (var i = 0; i < 20; i++) {
        await tester.tap(find.byIcon(CupertinoIcons.minus).first);
        await tester.pump();
        await tester.tap(find.byIcon(CupertinoIcons.minus).last);
        await tester.pump();
      }
      await tester.pump();
      expect(find.text('5 questions · 5 min'), findsOneWidget);
    });
  });

  group('Test taking', () {
    testWidgets('read aloud speaks the question and options, then stops', (
      tester,
    ) async {
      final speech = _FakeSpeech();
      SpeechService.instance = speech;
      addTearDown(() => SpeechService.instance = PlatformSpeechService());
      await _startTest(tester);

      await tester.tap(_sem('Read question aloud'));
      await tester.pump();
      expect(speech.spoken, hasLength(1));
      expect(speech.spoken.single, contains('. A. '));
      expect(speech.spoken.single, contains('. D. '));
      expect(_sem('Stop reading'), findsOneWidget);

      // Finishing on its own flips the button back.
      speech.finish();
      await tester.pump();
      expect(_sem('Read question aloud'), findsOneWidget);

      // Tap again to start, tap to stop.
      await tester.tap(_sem('Read question aloud'));
      await tester.pump();
      await tester.tap(_sem('Stop reading'));
      await tester.pump();
      expect(speech.stops, greaterThan(0));
      expect(_sem('Read question aloud'), findsOneWidget);

      // Moving to the next question stops reading.
      await tester.tap(_sem('Read question aloud'));
      await tester.pump();
      await tester.tap(find.text('Next'));
      await _settle(tester);
      expect(_sem('Read question aloud'), findsOneWidget);
    });

    testWidgets('read aloud tells you when the device cannot speak', (
      tester,
    ) async {
      SpeechService.instance = _FakeSpeech(available: false);
      addTearDown(() => SpeechService.instance = PlatformSpeechService());
      await _startTest(tester);
      await tester.tap(_sem('Read question aloud'));
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Read aloud is not available on this device.'),
        findsOneWidget,
      );
      expect(_sem('Read question aloud'), findsOneWidget);
      await _drainToast(tester);
    });

    testWidgets(
      'bottom bar shows the position and disables Back on the first',
      (tester) async {
        await _startTest(tester);
        expect(find.text('1 / 10', findRichText: true), findsOneWidget);
        expect(find.text('Next'), findsOneWidget);
        await tester.tap(_sem('Previous question'));
        await _settle(tester);
        expect(find.text('Question 1 of 10'), findsOneWidget); // no-op
        await tester.tap(find.text('Next'));
        await _settle(tester);
        expect(find.text('Question 2 of 10'), findsOneWidget);
      },
    );

    testWidgets('answer, change, flag, navigator, submit', (tester) async {
      final state = await _startTest(tester);
      expect(find.text('Question 1 of 10'), findsOneWidget);
      expect(find.text('15:00'), findsWidgets);

      // Select A, then change to C.
      await tester.tap(find.text('A'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(_selectedOption(tester), 'A');
      await tester.tap(find.text('C'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(_selectedOption(tester), 'C');

      // Flag.
      await tester.tap(find.text('Flag'));
      await tester.pump();
      expect(find.text('Flagged'), findsOneWidget);

      // Answer persists across navigation.
      await tester.tap(find.text('Next'));
      await _settle(tester);
      expect(find.text('Question 2 of 10'), findsOneWidget);
      expect(_selectedOption(tester), isNull);
      expect(find.text('Flag'), findsOneWidget);
      await tester.tap(_sem('Previous question'));
      await _settle(tester);
      expect(find.text('Question 1 of 10'), findsOneWidget);
      expect(_selectedOption(tester), 'C');
      expect(find.text('Flagged'), findsOneWidget);

      // Navigator grid.
      await tester.tap(find.byIcon(CupertinoIcons.square_grid_2x2).first);
      await _settle(tester);
      expect(find.text('Questions'), findsOneWidget);
      expect(
        find.text('1 answered · 1 flagged · 9 unanswered'),
        findsOneWidget,
      );
      await tester.tap(find.text('5'));
      await _settle(tester);
      expect(find.text('Question 5 of 10'), findsOneWidget);

      // Submit from the grid: confirm shows counts; cancel keeps working.
      await tester.tap(find.byIcon(CupertinoIcons.square_grid_2x2).first);
      await _settle(tester);
      await tester.tap(find.text('Submit test'));
      await _settle(tester);
      expect(find.text('Submit test?'), findsOneWidget);
      expect(find.textContaining('9 questions unanswered'), findsOneWidget);
      expect(
        find.textContaining('1 question flagged for review'),
        findsOneWidget,
      );
      await tester.tap(find.text('Keep working'));
      await _settle(tester);
      expect(find.text('Question 5 of 10'), findsOneWidget);
      expect(state.attempts.length, 3);

      // Last question shows Submit.
      await tester.tap(find.byIcon(CupertinoIcons.square_grid_2x2).first);
      await _settle(tester);
      await tester.tap(find.text('10'));
      await _settle(tester);
      expect(find.text('Next'), findsNothing);
      await tester.tap(find.text('Submit'));
      await _settle(tester);
      expect(find.text('Submit test?'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(CupertinoAlertDialog),
          matching: find.text('Submit'),
        ),
      );
      await _settle(tester);

      expect(find.byType(AttemptResultsScreen), findsOneWidget);
      expect(find.byType(TestTakingScreen), findsNothing);
      expect(state.attempts.length, 4);
      final a = state.attempts.first;
      expect(a.kind, AttemptKind.test);
      expect(a.title, 'Biology mock test');
      expect(a.total, 10);
      expect(a.answers.first, 2);
      expect(a.answers.where((x) => x != null).length, 1);
      expect(
        a.questions.map((q) => q.id).toSet().length,
        10,
        reason: 'questions should be distinct',
      );
    });

    testWidgets('clear answer and leave confirmation', (tester) async {
      final state = await _startTest(tester);
      await tester.tap(find.text('B'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Clear answer'), findsOneWidget);
      await tester.tap(find.text('Clear answer'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Clear answer'), findsNothing);
      expect(find.text('B'), findsOneWidget);

      await tester.tap(find.byIcon(CupertinoIcons.xmark).first);
      await _settle(tester);
      expect(find.text('Leave this test?'), findsOneWidget);
      await tester.tap(find.text('Keep going'));
      await _settle(tester);
      expect(find.byType(TestTakingScreen), findsOneWidget);

      await tester.tap(find.byIcon(CupertinoIcons.xmark).first);
      await _settle(tester);
      await tester.tap(find.text('Leave test'));
      await _settle(tester);
      expect(find.byType(TestTakingScreen), findsNothing);
      expect(find.text('Start test'), findsOneWidget);
      expect(state.attempts.length, 3);
    });

    testWidgets('timer counts down, warns, and auto-submits at zero', (
      tester,
    ) async {
      final state = await _startTest(
        tester,
        config: const TestConfig(
          subject: 'Physics',
          questionCount: 5,
          durationMinutes: 5,
        ),
      );
      expect(find.text('05:00'), findsWidgets);
      BoxDecoration deco() =>
          tester
                  .widget<Container>(
                    find.byKey(const ValueKey('test-timer')).first,
                  )
                  .decoration!
              as BoxDecoration;
      expect(deco().color, AppColors.surfaceContainerLow);

      await tester.tap(find.text('A'));
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('04:57'), findsWidgets);

      await tester.pump(const Duration(seconds: 238)); // 59 s left
      expect(find.text('00:59'), findsWidgets);
      expect(deco().color, AppColors.warningBg);
      expect(state.attempts.length, 3);

      await tester.pump(const Duration(seconds: 60));
      await _settle(tester);
      expect(find.byType(AttemptResultsScreen), findsOneWidget);
      expect(state.attempts.length, 4);
      expect(state.attempts.first.kind, AttemptKind.test);
      expect(state.attempts.first.durationSeconds, 300);
      expect(state.attempts.first.answers.first, 0);
      await _drainToast(tester);
    });

    testWidgets('without auto-submit the clock stops at zero', (tester) async {
      final state = await _startTest(
        tester,
        config: const TestConfig(
          subject: 'Physics',
          questionCount: 5,
          durationMinutes: 5,
          autoSubmit: false,
        ),
      );
      await tester.pump(const Duration(seconds: 301));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(AttemptResultsScreen), findsNothing);
      expect(find.text('00:00'), findsWidgets);
      expect(find.textContaining('Time is up'), findsOneWidget);
      expect(state.attempts.length, 3);
      await _drainToast(tester);
    });

    testWidgets('a test built from My Files uses only those questions', (
      tester,
    ) async {
      final state = AppState();
      state.saveQuiz(_savedQuiz());
      await pumpApp(
        tester,
        const TestInstructionsScreen(
          config: TestConfig(
            subject: 'Biology',
            questionCount: 2,
            durationMinutes: 5,
            source: TestSource.files,
          ),
        ),
        state: state,
      );
      await _agree(tester);
      await tester.tap(find.text('Start test'));
      await _settle(tester);
      expect(find.text('Question 1 of 2'), findsOneWidget);
      await tester.tap(find.byIcon(CupertinoIcons.square_grid_2x2).first);
      await _settle(tester);
      await tester.tap(find.text('Submit test'));
      await _settle(tester);
      await tester.tap(find.text('Submit').last);
      await _settle(tester);
      final ids = state.attempts.first.questions.map((q) => q.id).toSet();
      expect(ids, {'f1', 'f2'});
    });

    testWidgets('timer is cancelled when the test is left', (tester) async {
      await _startTest(tester);
      await tester.tap(find.byIcon(CupertinoIcons.xmark).first);
      await _settle(tester);
      await tester.tap(find.text('Leave test'));
      await _settle(tester);
      // A leaked periodic timer would make the test framework fail on exit.
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a 20-question test with long bank fills distinct questions', (
      tester,
    ) async {
      final state = await _startTest(
        tester,
        config: const TestConfig(
          subject: 'Computer Science',
          questionCount: 20,
          durationMinutes: 30,
          difficulty: 3,
        ),
      );
      expect(find.text('Question 1 of 20'), findsOneWidget);
      await tester.tap(find.byIcon(CupertinoIcons.square_grid_2x2).first);
      await _settle(tester);
      await tester.tap(find.text('Submit test'));
      await _settle(tester);
      expect(find.textContaining('20 questions unanswered'), findsOneWidget);
      await tester.tap(find.text('Submit').last);
      await _settle(tester);
      final ids = state.attempts.first.questions.map((q) => q.id).toList();
      expect(ids.length, 20);
      expect(ids.toSet().length, ids.length);
    });
  });

  group('Flashcards', () {
    testWidgets('flip, rate, again, complete, restart', (tester) async {
      final state = await pumpApp(tester, const FlashcardsDeckScreen());
      expect(find.text('1 of 3'), findsOneWidget);
      expect(
        find.text('What does the principle of superposition state?'),
        findsOneWidget,
      );
      // Ratings are only offered once the answer is showing.
      expect(find.text('Good'), findsNothing);
      expect(find.text('Show answer'), findsOneWidget);

      await tester.tap(
        find.text('What does the principle of superposition state?'),
      );
      await _settle(tester);
      expect(find.textContaining('sum of the individual'), findsOneWidget);
      expect(find.text('ANSWER'), findsOneWidget);
      // Each button says when the card would come back.
      expect(find.text('10 min'), findsOneWidget);
      expect(find.text('2 days'), findsOneWidget);
      expect(find.text('4 days'), findsOneWidget);

      // Flip back and forth.
      await tester.tap(find.textContaining('sum of the individual'));
      await _settle(tester);
      expect(find.text('QUESTION'), findsOneWidget);
      await tester.tap(find.text('Show answer'));
      await _settle(tester);
      expect(find.text('ANSWER'), findsOneWidget);

      await tester.tap(find.text('Good'));
      await _settle(tester);
      final f1 = state.flashcards.firstWhere((c) => c.id == 'f1');
      expect(f1.intervalDays, 2);
      expect(f1.reps, 1);
      expect(f1.isDue(DateTime.now()), isFalse);
      expect(find.text('2 of 3'), findsOneWidget);
      expect(find.text('Wave speed equation'), findsOneWidget);

      await tester.tap(find.text('Show answer'));
      await _settle(tester);
      await tester.tap(find.text('Again'));
      await _settle(tester);
      final f2 = state.flashcards.firstWhere((c) => c.id == 'f2');
      expect(f2.lapses, 1);
      expect(f2.easeX100, 230);
      expect(find.text('Integration by parts formula'), findsOneWidget);

      // A swipe only counts once the answer is showing.
      await tester.fling(
        find.text('Integration by parts formula'),
        const Offset(300, 0),
        1500,
      );
      await _settle(tester);
      expect(state.flashcards.firstWhere((c) => c.id == 'f4').reps, 0);
      await tester.tap(find.text('Integration by parts formula'));
      await _settle(tester);
      await tester.fling(
        find.textContaining('∫ u dv'),
        const Offset(300, 0),
        1500,
      );
      await _settle(tester);
      expect(state.flashcards.firstWhere((c) => c.id == 'f4').reps, 1);
      expect(find.text('Wave speed equation'), findsOneWidget);
      expect(find.text('3 of 3'), findsOneWidget);

      await tester.tap(find.text('Show answer'));
      await _settle(tester);
      await tester.tap(find.text('Easy'));
      await _settle(tester);
      expect(find.text('Session complete'), findsOneWidget);
      expect(find.textContaining('3 cards'), findsOneWidget);

      await tester.tap(find.text('Restart'));
      await _settle(tester);
      expect(find.text('All caught up'), findsOneWidget);
      expect(state.dueFlashcardCount, 0);
      await tester.tap(find.text('Review all cards'));
      await _settle(tester);
      expect(find.text('1 of 4'), findsOneWidget);

      // Only the card that graduated before scheduling existed is mastered.
      await tester.tap(find.text('Mastered'));
      await _settle(tester);
      expect(find.text('1 of 1'), findsOneWidget);
      await tester.tap(find.text('Show answer'));
      await _settle(tester);
      // Again on a mastered card un-masters it.
      await tester.tap(find.text('Again'));
      await _settle(tester);
      expect(state.flashcards.where((c) => c.mastered), isEmpty);
    });

    testWidgets('add card validates then saves; delete confirms', (
      tester,
    ) async {
      final state = await pumpApp(tester, const FlashcardsDeckScreen());
      expect(state.flashcards.length, 4);

      await tester.tap(find.byIcon(CupertinoIcons.add).first);
      await _settle(tester);
      expect(find.text('New flashcard'), findsOneWidget);
      await tester.tap(find.text('Add card'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.text('Add a question or term for the front.'),
        findsOneWidget,
      );
      expect(find.text('Add the answer for the back.'), findsOneWidget);
      expect(state.flashcards.length, 4);

      await tester.enterText(
        find.byType(CupertinoTextField).at(0),
        'Define work',
      );
      await tester.enterText(
        find.byType(CupertinoTextField).at(1),
        'Force times distance.',
      );
      await tester.pump();
      await tester.tap(find.text('Add card'));
      await _settle(tester);
      expect(state.flashcards.length, 5);
      expect(state.flashcards.last.front, 'Define work');
      await _drainToast(tester);

      // Delete current card, cancelling first.
      await tester.tap(find.byIcon(CupertinoIcons.trash).first);
      await _settle(tester);
      expect(find.text('Delete this card?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await _settle(tester);
      expect(state.flashcards.length, 5);

      await tester.tap(find.byIcon(CupertinoIcons.trash).first);
      await _settle(tester);
      await tester.tap(find.text('Delete'));
      await _settle(tester);
      expect(state.flashcards.length, 4);
      expect(state.flashcards.any((c) => c.id == 'f1'), isFalse);
    });

    testWidgets('empty deck shows CTA and can add', (tester) async {
      final state = await pumpApp(
        tester,
        const FlashcardsDeckScreen(),
        state: AppState(seed: false),
      );
      expect(find.text('No flashcards yet'), findsOneWidget);
      expect(find.text('Open study chat'), findsOneWidget);
      await tester.tap(find.text('Add a card'));
      await _settle(tester);
      await tester.enterText(find.byType(CupertinoTextField).at(0), 'Q');
      await tester.enterText(find.byType(CupertinoTextField).at(1), 'A');
      await tester.pump();
      await tester.tap(find.text('Add card'));
      await _settle(tester);
      expect(state.flashcards.length, 1);
      expect(find.text('1 of 1'), findsOneWidget);
      await _drainToast(tester);
    });
  });

  group('Profile', () {
    testWidgets('header, stats and edit with validation', (tester) async {
      final state = await pumpApp(tester, const ProfileAndSettingsScreen());
      expect(find.text('Jane Doe'), findsOneWidget);
      expect(find.text('jane.doe@oxford.edu'), findsOneWidget);
      expect(find.text('JD'), findsOneWidget);
      expect(find.text('Tests taken'), findsOneWidget);
      expect(find.text('${state.averageScore}%'), findsOneWidget);

      await tester.tap(find.text('Edit profile'));
      await _settle(tester);
      await tester.enterText(find.byType(CupertinoTextField).at(1), 'nope');
      await tester.tap(find.text('Save changes'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('Enter a valid email'), findsOneWidget);
      expect(state.profile.name, 'Jane Doe');

      await tester.enterText(find.byType(CupertinoTextField).at(0), '');
      await tester.tap(find.text('Save changes'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Enter your name.'), findsOneWidget);

      await tester.enterText(
        find.byType(CupertinoTextField).at(0),
        'Amira Khan',
      );
      await tester.enterText(
        find.byType(CupertinoTextField).at(1),
        'amira@uni.edu',
      );
      await tester.enterText(
        find.byType(CupertinoTextField).at(3),
        'Cambridge',
      );
      await tester.tap(find.text('Save changes'));
      await _settle(tester);

      expect(state.profile.name, 'Amira Khan');
      expect(state.profile.email, 'amira@uni.edu');
      expect(state.profile.institution, 'Cambridge');
      expect(find.text('Amira Khan'), findsOneWidget);
      expect(find.text('AK'), findsOneWidget);
      expect(find.text('Jane Doe'), findsNothing);
      await _drainToast(tester);
    });

    testWidgets('switches update settings', (tester) async {
      final state = await pumpApp(tester, const ProfileAndSettingsScreen());
      final checks = <(String, bool Function(AppSettings))>[
        ('Study reminders', (s) => s.studyReminders),
        ('Push notifications', (s) => s.pushNotifications),
        ('Grounded answers only', (s) => s.groundedAnswersOnly),
        ('Haptic feedback', (s) => s.haptics),
        ('Offline notes', (s) => s.offlineNotes),
        ('Camera', (s) => s.cameraPermission),
        ('Microphone', (s) => s.micPermission),
        ('Notifications', (s) => s.notificationPermission),
      ];
      for (final (label, get) in checks) {
        final before = get(state.settings);
        await _scrollTo(tester, find.text(label));
        await tester.tap(find.text(label));
        await tester.pump(const Duration(milliseconds: 200));
        expect(get(state.settings), !before, reason: label);
        await _drainToast(tester); // the "allowed" toast
      }
      expect(find.textContaining('asks for camera and microphone'), findsOneWidget);
    });

    testWidgets('study goal, navigation rows and info sheets', (tester) async {
      final state = await pumpApp(tester, const ProfileAndSettingsScreen());

      await _scrollTo(tester, find.text('Study goal'));
      await tester.tap(find.text('Study goal'));
      await _settle(tester);
      await tester.tap(find.text('Daily revision'));
      await _settle(tester);
      expect(state.profile.studyGoal, 'Daily revision');
      // The goal offers its next step; "Not now" just closes it.
      expect(find.text('Goal set: Daily revision'), findsOneWidget);
      await tester.tap(find.text('Not now'));
      await _settle(tester);
      expect(find.text('Goal set: Daily revision'), findsNothing);
      expect(find.byType(FlashcardsDeckScreen), findsNothing);

      await _scrollTo(tester, find.text('Flashcards'));
      await tester.tap(find.text('Flashcards'));
      await _settle(tester);
      expect(find.byType(FlashcardsDeckScreen), findsOneWidget);
      await tester.tap(find.byType(GlassBackButton).last);
      await _settle(tester);

      await _scrollTo(tester, find.text('Practice & test history'));
      await tester.tap(find.text('Practice & test history'));
      await _settle(tester);
      expect(find.byType(AttemptHistoryScreen), findsOneWidget);
      await tester.tap(find.byType(GlassBackButton).last);
      await _settle(tester);

      await _scrollTo(tester, find.text('Terms of use'));
      await tester.tap(find.text('Terms of use'));
      await _settle(tester);
      expect(find.text('Terms of Service'), findsOneWidget);
      expect(find.textContaining('Subscriptions renew'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await _settle(tester);
      expect(find.text('Terms of Service'), findsNothing);

      await tester.tap(find.text('Privacy policy'));
      await _settle(tester);
      expect(find.text('Privacy Policy'), findsOneWidget);
      expect(find.textContaining('never sell personal data'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await _settle(tester);

      await tester.tap(find.text('Version'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('1.4.7 (demo build)'), findsOneWidget);
      await _drainToast(tester);

      expect(find.text('Developer'), findsNothing);
      expect(find.text('Screen catalog'), findsNothing);
      // Custom AI is gone for everyone, even in the offline demo.
      expect(find.text('Advanced'), findsNothing);
      expect(find.text('Custom AI model'), findsNothing);
    });

    testWidgets('each study goal leads to its next step', (tester) async {
      final state = await pumpApp(tester, const ProfileAndSettingsScreen());
      final steps = <String, (String, Type)>{
        'Exam preparation': ('Take a mock test', CreateTestScreen),
        'Daily revision': ('Review flashcards', FlashcardsDeckScreen),
        'Deep understanding': ('Ask AI', AiStudyChatScreen),
      };
      for (final MapEntry(key: goal, value: (button, screen)) in steps.entries) {
        await _scrollTo(tester, find.text('Study goal'));
        await tester.tap(find.text('Study goal'));
        await _settle(tester);
        await tester.tap(find.text(goal).last);
        await _settle(tester);
        expect(state.profile.studyGoal, goal);
        expect(find.text('Goal set: $goal'), findsOneWidget);
        await tester.tap(find.text(button));
        await _settle(tester);
        expect(find.byType(screen), findsOneWidget, reason: goal);
        Navigator.of(tester.element(find.byType(screen))).pop();
        await _settle(tester);
      }
    });

    testWidgets('switch role and sign out ask first', (tester) async {
      final state = await pumpApp(tester, const ProfileAndSettingsScreen());

      await _scrollTo(tester, find.text('Switch to teacher view'));
      await tester.tap(find.text('Switch to teacher view'));
      await _settle(tester);
      await tester.tap(find.text('Cancel'));
      await _settle(tester);
      expect(state.role, UserRole.student);

      await tester.tap(find.text('Switch to teacher view'));
      await _settle(tester);
      await tester.tap(find.text('Switch'));
      await _settle(tester);
      expect(state.role, UserRole.teacher);
      expect(state.signedIn, isTrue);
    });

    testWidgets('sign out clears the session', (tester) async {
      final state = await pumpApp(tester, const ProfileAndSettingsScreen());
      await _scrollTo(tester, find.text('Sign out'));
      await tester.tap(find.text('Sign out'));
      await _settle(tester);
      expect(find.text('Sign out?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await _settle(tester);
      expect(state.signedIn, isTrue);

      await tester.tap(find.text('Sign out'));
      await _settle(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(CupertinoAlertDialog),
          matching: find.text('Sign out'),
        ),
      );
      await _settle(tester);
      expect(state.signedIn, isFalse);
    });
  });

  group('Attempt history', () {
    testWidgets('groups, filters and opens results', (tester) async {
      await pumpApp(tester, const AttemptHistoryScreen());
      expect(find.text('Waves Practice'), findsOneWidget);
      expect(find.text('Cells Mock Test'), findsOneWidget);
      expect(find.text('PRACTICE'), findsOneWidget);
      expect(find.text('TESTS'), findsOneWidget);

      await tester.tap(find.text('Tests'));
      await _settle(tester);
      expect(find.text('Cells Mock Test'), findsOneWidget);
      expect(find.text('Waves Practice'), findsNothing);

      await tester.tap(find.text('Practice').first);
      await _settle(tester);
      expect(find.text('Cells Mock Test'), findsNothing);
      expect(find.text('Algebra Quick Quiz'), findsOneWidget);

      await tester.tap(find.text('Algebra Quick Quiz'));
      await _settle(tester);
      expect(find.byType(AttemptResultsScreen), findsOneWidget);
    });

    testWidgets('empty state offers a mock test', (tester) async {
      await pumpApp(
        tester,
        const AttemptHistoryScreen(),
        state: AppState(seed: false),
      );
      expect(find.text('No attempts yet'), findsOneWidget);
      await tester.tap(find.text('Take a mock test'));
      await _settle(tester);
      expect(find.byType(CreateTestScreen), findsOneWidget);
    });

    testWidgets('new test attempts appear in history', (tester) async {
      final state = await pumpApp(tester, const AttemptHistoryScreen());
      final q = state.attempts.first.questions;
      state.recordAttempt(
        QuizAttempt(
          id: 'zz',
          title: 'Fresh mock test',
          kind: AttemptKind.test,
          date: DateTime.now(),
          questions: q,
          answers: [for (final x in q) x.correct],
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Fresh mock test'), findsOneWidget);
      expect(find.text('100%'), findsWidgets);
    });
  });

  group('320x568 layout', () {
    testWidgets('create test', (tester) async {
      await pumpApp(tester, const CreateTestScreen(), size: _small);
      await tester.tap(find.text('Computer Science'));
      await tester.pump();
      await _scrollTo(tester, find.text('Duration'));
      for (var i = 0; i < 12; i++) {
        await tester.tap(find.byIcon(CupertinoIcons.plus).first);
        await tester.pump();
      }
      await tester.pump();
      await _scrollTo(tester, find.text('Hard'));
      await tester.tap(find.text('Hard'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    });

    testWidgets('instructions', (tester) async {
      await pumpApp(
        tester,
        const TestInstructionsScreen(
          config: TestConfig(subject: 'Computer Science', questionCount: 20),
        ),
        size: _small,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a long topic pill ends in an ellipsis, never overflows', (
      tester,
    ) async {
      const topic = 'Operating systems, concurrency and memory management';
      await pumpApp(
        tester,
        const CupertinoPageScaffold(
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: QuestionCard(
                topic: topic,
                difficulty: 'Medium',
                text: 'Which scheduling policy can starve a process?',
              ),
            ),
          ),
        ),
        size: _small,
      );
      expect(tester.takeException(), isNull);
      final pill = tester.renderObject<RenderParagraph>(find.text(topic));
      expect(pill.didExceedMaxLines, isTrue);
    });

    testWidgets('test taking, navigator sheet and flag', (tester) async {
      await _startTest(
        tester,
        config: const TestConfig(
          subject: 'Computer Science',
          questionCount: 20,
          durationMinutes: 60,
        ),
        size: _small,
      );
      await tester.tap(find.text('B'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Flag'));
      await tester.pump();
      await tester.tap(find.byIcon(CupertinoIcons.square_grid_2x2).first);
      await _settle(tester);
      expect(find.text('Questions'), findsOneWidget);
      await tester.tap(find.text('Submit test'));
      await _settle(tester);
      expect(find.text('Submit test?'), findsOneWidget);
      await tester.tap(find.text('Keep working'));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byIcon(CupertinoIcons.xmark).first);
      await _settle(tester);
      await tester.tap(find.text('Leave test'));
      await _settle(tester);
    });

    testWidgets('flashcards (question, answer, add sheet, empty)', (
      tester,
    ) async {
      await pumpApp(tester, const FlashcardsDeckScreen(), size: _small);
      await tester.tap(
        find.text('What does the principle of superposition state?'),
      );
      await _settle(tester);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byIcon(CupertinoIcons.add).first);
      await _settle(tester);
      await tester.tap(find.text('Add card'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    });

    testWidgets('flashcards empty', (tester) async {
      await pumpApp(
        tester,
        const FlashcardsDeckScreen(),
        size: _small,
        state: AppState(seed: false),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('profile full scroll', (tester) async {
      await pumpApp(tester, const ProfileAndSettingsScreen(), size: _small);
      for (var i = 0; i < 12; i++) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Sign out'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('profile and edit sheet', (tester) async {
      await pumpApp(tester, const ProfileAndSettingsScreen(), size: _small);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Edit profile'));
      await _settle(tester);
      await tester.tap(find.text('Save changes'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      await _drainToast(tester);
    });

    testWidgets('history', (tester) async {
      await pumpApp(tester, const AttemptHistoryScreen(), size: _small);
      expect(tester.takeException(), isNull);
      await pumpApp(
        tester,
        const AttemptHistoryScreen(),
        size: _small,
        state: AppState(seed: false),
      );
      expect(tester.takeException(), isNull);
    });
  });
}

void _marksTests() {
  group('QuizAttempt marking', () {
    QuizAttempt attempt({bool negative = false, bool hide = false}) =>
        QuizAttempt(
          id: 'a',
          title: 't',
          kind: AttemptKind.test,
          date: DateTime(2026),
          questions: [..._fileQ, ..._fileQ, ..._fileQ, ..._fileQ],
          // 4 right, 2 wrong, 2 skipped
          answers: const [1, 1, 1, 0, 0, 0, null, null],
          negativeMarking: negative,
          hideExplanations: hide,
        );

    test('wrong answers cost a quarter mark, skipped ones nothing', () {
      final plain = attempt();
      expect(plain.correctCount, 4);
      expect(plain.wrongCount, 2);
      expect(plain.score, 4);
      expect(plain.percent, 50);

      final marked = attempt(negative: true);
      expect(marked.score, 3.5);
      expect(marked.percent, 44);
    });

    test('the percentage never goes below zero', () {
      final all = QuizAttempt(
        id: 'b',
        title: 't',
        kind: AttemptKind.test,
        date: DateTime(2026),
        questions: _fileQ,
        answers: const [0, 1],
        negativeMarking: true,
      );
      expect(all.score, -0.5);
      expect(all.percent, 0);
    });
  });
}

class _FakeSpeech implements SpeechService {
  final bool available;
  final List<String> spoken = [];
  int stops = 0;
  void Function()? _done;

  _FakeSpeech({this.available = true});

  void finish() {
    final d = _done;
    _done = null;
    d?.call();
  }

  @override
  Future<bool> speak(String text, {required void Function() onDone}) async {
    if (!available) return false;
    spoken.add(text);
    _done = onDone;
    return true;
  }

  @override
  Future<void> stop() async {
    stops++;
    finish();
  }
}
