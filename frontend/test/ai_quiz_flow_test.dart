import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:studybuddy/core/services/api/error_copy.dart';
import 'package:studybuddy/core/services/quiz/ai_settings.dart';
import 'package:studybuddy/core/services/quiz/mcq_generation.dart';
import 'package:studybuddy/core/services/quiz/quiz_errors.dart';
import 'package:studybuddy/core/services/quiz/quiz_pipeline.dart';
import 'package:studybuddy/core/services/quiz/quiz_services.dart';
import 'package:studybuddy/core/services/quiz/quiz_source_file.dart';
import 'package:studybuddy/core/services/quiz/text_extraction.dart';
import 'package:studybuddy/core/services/subscription/plan_catalog.dart';
import 'package:studybuddy/core/services/subscription/subscription_backend.dart'
    show UploadSpec;
import 'package:studybuddy/core/services/subscription/subscription_controller.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/student/ai_quiz/ai_quiz_from_material_screen.dart';
import 'package:studybuddy/screens/student/ai_quiz/ai_quiz_library_screen.dart';
import 'package:studybuddy/screens/student/ai_quiz/ai_quiz_setup_screen.dart';

class _FakePicker implements QuizFilePicker {
  List<PickedQuizFile> next;
  int opened = 0;
  _FakePicker(this.next);

  @override
  Future<List<PickedQuizFile>> pick({
    int maxFiles = QuizFileLimits.maxFiles,
  }) async {
    opened++;
    return next;
  }
}

class _FakeExtractor extends DocumentTextExtractor {
  @override
  Future<ExtractedSource> extract(QuizSourceFile file) async => ExtractedSource(
    name: file.name,
    text: 'Photosynthesis converts light into chemical energy. ' * 6,
    pages: 3,
    usedOcr: file.kind == QuizFileKind.image,
  );
}

class _FakeGenerator implements McqGenerator {
  final List<QuizRequest> requests = [];
  QuizException? failWith;

  @override
  Future<GeneratedQuiz> generate(QuizRequest request) async {
    requests.add(request);
    final err = failWith;
    if (err != null) throw err;
    final n = request.count;
    final gen = requests.length;
    return GeneratedQuiz(
      title: 'Plant biology',
      usedAi: true,
      questions: [
        for (var i = 0; i < n; i++)
          McqQuestion(
            id: 'g${gen}_$i',
            subject: 'Biology',
            topic: 'Photosynthesis',
            text: 'Round $gen question ${i + 1}: where is chlorophyll found?',
            options: const ['Chloroplast', 'Nucleus', 'Ribosome', 'Vacuole'],
            correct: 0,
            explanation: 'Chlorophyll lives in the chloroplasts (answer $i).',
            difficulty: request.difficulty,
          ),
      ],
    );
  }
}

Uint8List _pdfBytes() =>
    Uint8List.fromList([...'%PDF-1.7\n'.codeUnits, ...List.filled(64, 0x20)]);

PickedQuizFile _pdfFile([String name = 'Plants.pdf']) =>
    PickedQuizFile.memory(name, _pdfBytes());

class _Harness {
  final AppState state;
  final _FakePicker picker;
  final _FakeGenerator generator;
  final QuizServices services;
  _Harness(this.state, this.picker, this.generator, this.services);
}

Future<_Harness> _pump(
  WidgetTester tester, {
  List<PickedQuizFile>? files,
  Size size = const Size(390, 1100),
  Widget home = const AiQuizSetupScreen(),
  AppState? state,
  AiSettings? ai,
  PlanId plan = PlanId.pro,
}) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  final picker = _FakePicker(files ?? [_pdfFile()]);
  final generator = _FakeGenerator();
  final services = QuizServices(
    aiSettings: AiSettingsController(
      initial:
          ai ??
          const AiSettings(
            baseUrl: 'https://ai.test/v1',
            apiKey: 'key',
            model: 'test-model',
          ),
    ),
    picker: picker,
    pipelineOverride: () =>
        QuizPipeline(extractor: _FakeExtractor(), generator: generator),
  );
  final s =
      state ?? AppState(subscription: SubscriptionController.preview(plan));
  if (!s.signedIn) {
    s.signIn(
      const UserProfile(
        name: 'Jane Doe',
        email: 'jane@oxford.edu',
        role: UserRole.student,
        affiliation: 'Undergraduate',
        institution: 'Oxford',
      ),
    );
  }
  await tester.pumpWidget(
    AppScope(
      state: s,
      child: QuizServicesScope(
        services: services,
        child: CupertinoApp(
          debugShowCheckedModeBanner: false,
          theme: appCupertinoTheme,
          home: home,
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
  return _Harness(s, picker, generator, services);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> _tapText(WidgetTester tester, String text) async {
  final f = find.text(text);
  expect(f, findsWidgets, reason: 'looking for "$text"');
  await tester.ensureVisible(f.first);
  await tester.pump(const Duration(milliseconds: 50));
  await tester.tap(f.first, warnIfMissed: false);
  await _settle(tester);
}

/// Taps a button inside the open Cupertino alert dialog.
Future<void> _tapDialog(WidgetTester tester, String text) async {
  final f = find.descendant(
    of: find.byType(CupertinoAlertDialog),
    matching: find.text(text),
  );
  expect(f, findsOneWidget, reason: 'dialog button "$text"');
  await tester.tap(f);
  await _settle(tester);
}

void main() {
  testWidgets('setup screen starts empty and blocks generating', (
    tester,
  ) async {
    await _pump(tester);
    expect(find.text('Add a file to begin'), findsOneWidget);
    expect(find.text('Choose PDF or images'), findsOneWidget);
    expect(find.text('AI is ready'), findsOneWidget);
    expect(find.text('Easy'), findsOneWidget);
    expect(find.text('Medium'), findsOneWidget);
    expect(find.text('Hard'), findsOneWidget);
  });

  testWidgets('warns when AI is not configured', (tester) async {
    await _pump(
      tester,
      ai: const AiSettings(
        baseUrl: 'https://ai.test/v1',
        apiKey: '',
        model: 'm',
      ),
    );
    expect(find.text('AI is off'), findsOneWidget);
    // There is no custom-model setup in the app any more.
    expect(find.bySemanticsLabel('AI settings'), findsNothing);
  });

  testWidgets('picking a file lists it and can be removed', (tester) async {
    final h = await _pump(tester);
    await _tapText(tester, 'Choose PDF or images');
    expect(h.picker.opened, 1);
    expect(find.text('Plants.pdf'), findsOneWidget);
    expect(find.textContaining('Generate 10 questions'), findsOneWidget);
    expect(find.text('Add another file'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Remove file'));
    await _settle(tester);
    expect(find.text('Plants.pdf'), findsNothing);
    expect(find.text('Add a file to begin'), findsOneWidget);
  });

  testWidgets('invalid files are refused with a reason', (tester) async {
    final h = await _pump(
      tester,
      files: [
        PickedQuizFile.memory(
          'notes.pdf',
          Uint8List.fromList('plain text'.codeUnits),
        ),
        PickedQuizFile.memory('doc.docx', Uint8List(10)),
        PickedQuizFile(
          name: 'huge.pdf',
          size: QuizFileLimits.maxPdfBytes + 1,
          read: () async => Uint8List(1),
        ),
      ],
    );
    await _tapText(tester, 'Choose PDF or images');
    expect(h.picker.opened, 1);
    expect(
      find.textContaining('does not look like a valid PDF'),
      findsOneWidget,
    );
    expect(find.textContaining('Unsupported file type'), findsOneWidget);
    expect(find.textContaining('The limit is'), findsOneWidget);
    expect(find.text('Add a file to begin'), findsOneWidget);
  });

  testWidgets('a failing file picker does not crash the screen', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      files: [
        PickedQuizFile(name: 'a.pdf', size: 5, read: () async => throw 'io'),
      ],
    );
    await _tapText(tester, 'Choose PDF or images');
    expect(h.picker.opened, 1);
    expect(find.text('Add a file to begin'), findsOneWidget);
  });

  testWidgets(
    'upload → generate → answer → submit → results → save → saved list',
    (tester) async {
      final h = await _pump(tester);
      await _tapText(tester, 'Choose PDF or images');

      // Configure: 5 questions, Hard.
      expect(find.text('10'), findsWidgets);
      await _tapText(tester, 'Hard');
      final minus = find.byIcon(CupertinoIcons.minus);
      if (minus.evaluate().isNotEmpty) {
        for (var i = 0; i < 5; i++) {
          await tester.tap(minus.first);
          await tester.pump(const Duration(milliseconds: 60));
        }
        expect(find.text('Generate 5 questions'), findsOneWidget);
      }
      final count =
          find.textContaining('Generate 5 questions').evaluate().isNotEmpty
          ? 5
          : 10;

      await _tapText(tester, 'Generate $count questions');

      // The generator was asked for exactly what the user chose.
      expect(h.generator.requests, hasLength(1));
      expect(h.generator.requests.single.count, count);
      expect(h.generator.requests.single.difficulty, 3);
      expect(h.generator.requests.single.sourceLabel, 'Plants');

      // Quiz screen.
      expect(find.text('Question 1 of $count'), findsOneWidget);
      expect(find.textContaining('Round 1 question 1'), findsOneWidget);
      expect(find.text('Chloroplast'), findsOneWidget);
      expect(find.text('Nucleus'), findsOneWidget);
      expect(find.text('Ribosome'), findsOneWidget);
      expect(find.text('Vacuole'), findsOneWidget);

      // Q1 right, Q2 wrong, Q3 right, rest unanswered.
      await _tapText(tester, 'Chloroplast');
      await _tapText(tester, 'Next');
      expect(find.text('Question 2 of $count'), findsOneWidget);
      await _tapText(tester, 'Nucleus');
      await _tapText(tester, 'Next');
      await _tapText(tester, 'Chloroplast');

      // Going back keeps the earlier answer.
      await _tapText(tester, 'Back');
      expect(find.text('Question 2 of $count'), findsOneWidget);

      // Submit with unanswered questions asks first.
      await _tapText(tester, 'Submit');
      expect(find.textContaining('unanswered'), findsWidgets);
      await _tapText(tester, 'Keep answering');
      expect(find.text('Question 2 of $count'), findsOneWidget);

      await _tapText(tester, 'Submit');
      await _tapDialog(tester, 'Submit'); // dialog action
      expect(find.text('Results'), findsOneWidget);
      expect(find.text('2 of $count correct'), findsOneWidget);
      expect(h.state.attempts.first.correctCount, 2);
      expect(h.state.attempts.first.total, count);

      // Review shows correct answers and explanations.
      expect(find.text('Correct answer'), findsWidgets);
      expect(
        find.textContaining('Chlorophyll lives in the chloroplasts'),
        findsWidgets,
      );
      expect(find.text('Incorrect'), findsWidgets);
      expect(find.text('Not answered'), findsWidgets);

      // Save.
      expect(h.state.savedQuizzes, isEmpty);
      await _tapText(tester, 'Save quiz');
      expect(h.state.savedQuizzes, hasLength(1));
      expect(h.state.savedQuizzes.single.title, 'Plant biology');
      expect(h.state.savedQuizzes.single.lastAnswers, isNotNull);
      expect(find.text('Saved'), findsOneWidget);

      // Back on the setup screen the saved quiz is listed.
      await _tapText(tester, 'Done');
      expect(find.text('Saved quizzes'), findsOneWidget);
      expect(find.text('1 saved'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('generate new questions from the same material', (tester) async {
    final h = await _pump(tester);
    await _tapText(tester, 'Choose PDF or images');
    await _tapText(tester, 'Generate 10 questions');
    expect(find.text('Question 1 of 10'), findsOneWidget);

    // Submit blank quiz.
    await _tapText(tester, 'Submit');
    await _tapDialog(tester, 'Submit');
    expect(find.text('0 of 10 correct'), findsOneWidget);

    await _tapText(tester, 'Generate new questions');
    await _tapText(tester, 'Easy');
    expect(h.generator.requests, hasLength(2));
    expect(h.generator.requests.last.difficulty, 1);
    // Reused the extracted text instead of the files.
    expect(h.generator.requests.last.text, contains('Photosynthesis'));
    expect(find.textContaining('Round 2 question 1'), findsOneWidget);
  });

  testWidgets('retake starts the same questions again', (tester) async {
    await _pump(tester);
    await _tapText(tester, 'Choose PDF or images');
    await _tapText(tester, 'Generate 10 questions');
    await _tapText(tester, 'Submit');
    await _tapDialog(tester, 'Submit');
    await _tapText(tester, 'Retake');
    expect(find.text('Question 1 of 10'), findsOneWidget);
    expect(find.textContaining('Round 1 question 1'), findsOneWidget);
  });

  testWidgets('a generation error is explained and recoverable', (
    tester,
  ) async {
    final h = await _pump(tester);
    h.generator.failWith = const QuizException(
      QuizErrorKind.aiFailed,
      'The AI service is busy right now.',
      retryable: true,
    );
    await _tapText(tester, 'Choose PDF or images');
    await _tapText(tester, 'Generate 10 questions');

    expect(find.text('Could not build the quiz'), findsOneWidget);
    expect(find.text('The AI service is busy right now.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('AI settings'), findsNothing);
    expect(find.text('Build without AI'), findsOneWidget);

    // Provider recovers → Try again produces the quiz.
    h.generator.failWith = null;
    await _tapText(tester, 'Try again');
    expect(find.text('Question 1 of 10'), findsOneWidget);
  });

  testWidgets('an unreadable-file error offers no retry loop', (tester) async {
    final h = await _pump(tester);
    h.generator.failWith = const QuizException(
      QuizErrorKind.noText,
      'There is not enough text in the upload to build a quiz.',
    );
    await _tapText(tester, 'Choose PDF or images');
    await _tapText(tester, 'Generate 10 questions');
    expect(find.text('No readable text found'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    await _tapText(tester, 'Back');
    expect(find.text('Plants.pdf'), findsOneWidget, reason: 'files are kept');
  });

  testWidgets('AI turned off for the account: said plainly, no retry loop', (
    tester,
  ) async {
    final h = await _pump(tester);
    h.generator.failWith = const QuizException(
      QuizErrorKind.aiBlocked,
      ErrorCopy.aiBlockedMessage,
    );
    await _tapText(tester, 'Choose PDF or images');
    await _tapText(tester, 'Generate 10 questions');

    expect(find.text('AI is turned off'), findsOneWidget);
    expect(find.text(ErrorCopy.aiBlockedMessage), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    expect(find.text('Build without AI'), findsOneWidget);
  });

  testWidgets('leaving a quiz mid-way asks for confirmation', (tester) async {
    await _pump(tester);
    await _tapText(tester, 'Choose PDF or images');
    await _tapText(tester, 'Generate 10 questions');
    await _tapText(tester, 'Chloroplast');
    await tester.tap(find.bySemanticsLabel('Close quiz'));
    await _settle(tester);
    expect(find.text('Leave this quiz?'), findsOneWidget);
    await _tapText(tester, 'Keep going');
    expect(find.text('Question 1 of 10'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Close quiz'));
    await _settle(tester);
    await _tapDialog(tester, 'Leave');
    expect(find.text('Question 1 of 10'), findsNothing);
  });

  testWidgets('saved quiz library: take, review last attempt and delete', (
    tester,
  ) async {
    final state = AppState();
    state.saveQuiz(
      SavedQuiz(
        id: 'qz9',
        title: 'Cell biology',
        createdAt: DateTime(2026, 3, 1),
        difficulty: 2,
        sourceNames: const ['cells.pdf'],
        sourceText: 'Cells are the basic unit of life. ' * 8,
        questions: const [
          McqQuestion(
            id: 's1',
            subject: 'Biology',
            topic: 'Cells',
            text: 'What is the powerhouse of the cell?',
            options: ['Mitochondria', 'Golgi', 'Lysosome', 'Nucleolus'],
            correct: 0,
            explanation: 'Mitochondria make ATP.',
          ),
        ],
      ).withAttempt(const [1]),
    );
    await _pump(tester, home: const AiQuizLibraryScreen(), state: state);
    expect(find.text('Cell biology'), findsOneWidget);
    expect(find.textContaining('Last 0%'), findsOneWidget);

    // Review last attempt.
    await _tapText(tester, 'Cell biology');
    await _tapText(tester, 'Review last attempt');
    expect(find.text('0 of 1 correct'), findsOneWidget);
    expect(find.text('Mitochondria make ATP.'), findsOneWidget);
    expect(find.text('Saved'), findsOneWidget);
    await _tapText(tester, 'Done');

    // Take it again.
    await _tapText(tester, 'Cell biology');
    await _tapText(tester, 'Take quiz');
    expect(find.text('Question 1 of 1'), findsOneWidget);
    await _tapText(tester, 'Mitochondria');
    await _tapText(tester, 'Submit quiz');
    expect(find.text('1 of 1 correct'), findsOneWidget);
    expect(state.savedQuizById('qz9')!.attempts, 2);
    expect(state.savedQuizById('qz9')!.bestPercent, 100);
    await _tapText(tester, 'Done');

    // Delete.
    await _tapText(tester, 'Cell biology');
    await _tapText(tester, 'Delete');
    await _tapDialog(tester, 'Delete');
    expect(state.savedQuizzes, isEmpty);
    expect(find.text('No saved quizzes yet'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  group('plan gating', () {
    testWidgets(
      'Free: Hard is locked behind an upgrade prompt, 10 questions max',
      (tester) async {
        final h = await _pump(tester, plan: PlanId.free);
        await _tapText(tester, 'Choose PDF or images');
        expect(find.text('Hard · Starter'), findsOneWidget);
        expect(find.text('Free plan'), findsOneWidget);
        expect(find.textContaining('Between 3 and 10'), findsOneWidget);

        await _tapText(tester, 'Hard · Starter');
        expect(find.text('Hard questions are on Starter'), findsOneWidget);
        await _tapDialog(tester, 'Not now');
        expect(find.text('Hard questions are on Starter'), findsNothing);

        // Generating still works at the allowed level and asks for Medium.
        await _tapText(tester, 'Generate 10 questions');
        expect(h.generator.requests.single.difficulty, isNot(3));
        expect(h.generator.requests.single.count, 10);
      },
    );

    testWidgets('upgrade copy uses the plan names the admin set', (
      tester,
    ) async {
      addTearDown(resetPlanCatalog);
      applyServerCatalog({
        'plans': {
          'free': <String, Object?>{},
          'pro': {'name': 'Scholar'},
          'max': {'name': 'Genius'},
        },
      });
      expect(planNames(activePaidPlans()), 'Scholar and Genius');

      await _pump(tester, plan: PlanId.free);
      await _tapText(tester, 'Choose PDF or images');
      expect(find.text('Hard · Starter'), findsNothing);
      await _tapText(tester, 'Hard · Scholar');
      expect(find.text('Hard questions are on Scholar'), findsOneWidget);
      expect(
        find.textContaining('part of Scholar and Genius.'),
        findsOneWidget,
      );
      await _tapDialog(tester, 'Not now');

      await _tapText(tester, 'Generate 10 questions');
      await _tapText(tester, 'Submit');
      await _tapDialog(tester, 'Submit');
      await _tapText(tester, 'Generate new questions');
      expect(find.text('New questions are on Scholar'), findsOneWidget);
      expect(
        find.textContaining('part of Scholar and Genius.'),
        findsOneWidget,
      );
      await _tapDialog(tester, 'Not now');
    });

    testWidgets('Free: the upgrade prompt leads to the plans screen', (
      tester,
    ) async {
      await _pump(tester, plan: PlanId.free);
      await _tapText(tester, 'Hard · Starter');
      await _tapDialog(tester, 'See plans');
      expect(find.text('Plans'), findsWidgets);
      expect(find.text('Subscribe on iPhone'), findsWidgets);
    });

    testWidgets('Free: new questions are locked on the results screen', (
      tester,
    ) async {
      await _pump(tester, plan: PlanId.free);
      await _tapText(tester, 'Choose PDF or images');
      await _tapText(tester, 'Generate 10 questions');
      await _tapText(tester, 'Submit');
      await _tapDialog(tester, 'Submit');
      expect(find.text('Results'), findsOneWidget);

      await _tapText(tester, 'Generate new questions');
      expect(find.text('New questions are on Starter'), findsOneWidget);
      await _tapDialog(tester, 'Not now');
    });

    testWidgets('Free: the fourth quiz of the month is refused', (
      tester,
    ) async {
      final h = await _pump(tester, plan: PlanId.free);
      final sub = h.state.subscription;
      for (var i = 0; i < 3; i++) {
        await sub.reserveGeneration(
          questionCount: 5,
          difficulty: 2,
          regenerate: false,
          files: const [],
        );
      }
      expect(sub.info.usage.used, 3);

      await _tapText(tester, 'Choose PDF or images');
      await _tapText(tester, 'Generate 10 questions');
      expect(find.text('You’ve used this month’s quizzes'), findsOneWidget);
      expect(find.text('See plans'), findsOneWidget);
      expect(h.generator.requests, isEmpty);
    });

    testWidgets('a failed generation gives the quota back', (tester) async {
      final h = await _pump(tester, plan: PlanId.free);
      h.generator.failWith = const QuizException(
        QuizErrorKind.aiFailed,
        'offline',
      );
      await _tapText(tester, 'Choose PDF or images');
      await _tapText(tester, 'Generate 10 questions');
      expect(h.generator.requests, hasLength(1));
      expect(h.state.subscription.info.usage.used, 0);
    });

    testWidgets('Starter sends the larger context budget to the model', (
      tester,
    ) async {
      final h = await _pump(tester, plan: PlanId.pro);
      await _tapText(tester, 'Choose PDF or images');
      await _tapText(tester, 'Hard');
      await _tapText(tester, 'Generate 10 questions');
      final req = h.generator.requests.single;
      expect(req.maxChars, 28000);
      expect(req.difficulty, 3);
      expect(h.state.subscription.info.usage.used, 1);
    });

    testWidgets('Pro sends the largest context budget', (tester) async {
      final h = await _pump(tester, plan: PlanId.max);
      await _tapText(tester, 'Choose PDF or images');
      await _tapText(tester, 'Generate 10 questions');
      expect(h.generator.requests.single.maxChars, 60000);
    });
  });

  testWidgets('narrow phone layout has no overflow', (tester) async {
    await _pump(tester, size: const Size(320, 640));
    await _tapText(tester, 'Choose PDF or images');
    await _tapText(tester, 'Generate 10 questions');
    expect(find.text('Question 1 of 10'), findsOneWidget);
    await _tapText(tester, 'Submit');
    await _tapDialog(tester, 'Submit');
    expect(find.text('Results'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('quiz from scanned text', () {
    final scanned =
        'Leaves hold chloroplasts, where light is turned into sugar. ' * 8;

    testWidgets('Free: scan text → four-option quiz → score → save', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        plan: PlanId.free,
        home: AiQuizFromMaterialScreen(
          title: 'Leaf notes',
          text: scanned,
          upload: const UploadSpec(isPdf: false, bytes: 300 * 1024),
        ),
      );
      expect(find.textContaining('characters read'), findsOneWidget);
      await _tapText(tester, 'Generate 10 questions');

      // The text is used as is: no file is read again, nothing is "regenerated"
      // (a paid feature), and the scan's name labels the source.
      expect(h.picker.opened, 0);
      final request = h.generator.requests.single;
      expect(request.sourceLabel, 'Leaf notes');
      expect(request.count, 10);

      expect(find.text('Question 1 of 10'), findsOneWidget);
      for (final o in ['Chloroplast', 'Nucleus', 'Ribosome', 'Vacuole']) {
        expect(find.text(o), findsOneWidget);
      }
      await _tapText(tester, 'Chloroplast');
      await _tapText(tester, 'Submit');
      await _tapDialog(tester, 'Submit');
      expect(find.text('1 of 10 correct'), findsOneWidget);
      expect(find.text('Correct answer'), findsWidgets);
      expect(
        find.textContaining('Chlorophyll lives in the chloroplasts'),
        findsWidgets,
      );
      await _tapText(tester, 'Save quiz');
      expect(h.state.savedQuizzes.single.title, 'Plant biology');
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('too little text explains itself and cannot generate', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        home: const AiQuizFromMaterialScreen(
          title: 'Blurry page',
          text: 'Leaf',
          upload: UploadSpec(isPdf: false, bytes: 1000),
        ),
      );
      expect(find.text('Not enough readable text for a quiz'), findsOneWidget);
      await _tapText(tester, 'Quiz not available');
      expect(h.generator.requests, isEmpty);
    });
  });
}
