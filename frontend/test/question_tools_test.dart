import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:studybuddy/core/services/papers/duplicates.dart';
import 'package:studybuddy/core/services/papers/question_ai.dart';
import 'package:studybuddy/core/services/papers/question_models.dart';
import 'package:studybuddy/core/services/quiz/ai_client.dart';
import 'package:studybuddy/core/services/quiz/ai_settings.dart';
import 'package:studybuddy/core/services/quiz/quiz_errors.dart';
import 'package:studybuddy/core/services/quiz/quiz_services.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/student/question_sets/question_set_solve_screen.dart';
import 'package:studybuddy/screens/teacher/papers/ai_question_generator_screen.dart';
import 'package:studybuddy/screens/teacher/papers/answer_check_screen.dart';
import 'package:studybuddy/screens/teacher/papers/paper_editor_screen.dart';
import 'package:studybuddy/screens/teacher/papers/question_bank_screen.dart';
import 'package:studybuddy/screens/teacher/papers/question_editor_screen.dart';

const _ai = AiSettings(
  baseUrl: 'https://ai.test/v1',
  apiKey: 'key',
  model: 'test-model',
);

http.Response _chat(String content) => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {'content': content},
      },
    ],
  }),
  200,
  headers: {'content-type': 'application/json'},
);

/// The prompt text of a chat request.
String _prompt(http.Request req) => jsonEncode(jsonDecode(req.body));

AiClient _client(String Function(String prompt) reply, {List<String>? log}) =>
    AiClient(
      settings: _ai,
      client: MockClient((req) async {
        final p = _prompt(req);
        log?.add(p);
        return _chat(reply(p));
      }),
    );

QuestionItem _mcq(String id, String text, {int correct = 1, int marks = 1}) =>
    QuestionItem(
      id: id,
      type: QuestionType.mcq,
      text: text,
      options: const ['Oxygen', 'Carbon dioxide', 'Nitrogen', 'Helium'],
      correct: correct,
      marks: marks,
    );

QuestionItem _written(
  String id,
  String text, {
  QuestionType type = QuestionType.short,
  String answer = '',
  int marks = 2,
}) => QuestionItem(id: id, type: type, text: text, answer: answer, marks: marks);

void main() {
  group('Models', () {
    test('a paper totals marks per section and keeps A/B/C order', () {
      final p = QuestionPaper(
        id: 'p1',
        title: 'Biology test',
        items: [
          _written('l1', 'Explain photosynthesis in detail.', type: QuestionType.long, marks: 6),
          _mcq('m1', 'Which gas do plants absorb?'),
          _written('s1', 'Define osmosis.'),
          // No marks set: falls back to the MCQ default of 1.
          const QuestionItem(id: 'm2', type: QuestionType.mcq, text: 'Which organelle makes ATP?'),
        ],
        createdAt: DateTime(2026, 12, 1),
      );
      expect(p.totalMarks, 6 + 1 + 2 + 1);
      expect(p.marksOf(QuestionType.mcq), 2);
      expect(p.marksOf(QuestionType.long), 6);
      expect(p.sections, [QuestionType.mcq, QuestionType.short, QuestionType.long]);
      expect(sectionLetter(p, QuestionType.short), 'B');
      expect(paperOrder(p.items).map((q) => q.id), ['m1', 'm2', 's1', 'l1']);
    });

    test('papers and question sets survive a JSON round trip', () {
      final p = QuestionPaper(
        id: 'p1',
        title: 'Mid-term',
        subject: 'Chemistry',
        grade: 'Grade 10',
        durationMinutes: 90,
        status: PaperStatus.ready,
        items: [_mcq('m1', 'Which gas do plants absorb?'), _written('s1', 'Define pH.', answer: 'Acidity scale.')],
        createdAt: DateTime(2026, 12, 1),
      );
      final back = QuestionPaper.fromJson(jsonDecode(jsonEncode(p.toJson())));
      expect(back.title, 'Mid-term');
      expect(back.durationMinutes, 90);
      expect(back.status, PaperStatus.ready);
      expect(back.items.last.answer, 'Acidity scale.');
      expect(back.items.first.correctOption, 'Carbon dioxide');

      final s = QuestionSet(
        id: 's1',
        title: 'Cells',
        items: [_mcq('m1', 'Which gas do plants absorb?'), _written('w1', 'Define osmosis.')],
        mode: SolveMode.manual,
        studentAnswers: const {
          'm1': StudentAnswer(choice: 1),
          'w1': StudentAnswer(text: 'Water moving across a membrane'),
        },
        evaluation: const {'w1': AnswerMark(marks: 1.5, max: 2, feedback: 'Good.')},
        submittedAt: DateTime(2026, 12, 2),
        createdAt: DateTime(2026, 12, 1),
      );
      final s2 = QuestionSet.fromJson(jsonDecode(jsonEncode(s.toJson())));
      expect(s2.studentAnswers['m1']!.choice, 1);
      expect(s2.evaluation['w1']!.marks, 1.5);
      expect(s2.submitted, isTrue);
      expect(s2.scoredMarks, 1 + 1.5);
      expect(s2.totalMarks, 3);
    });
  });

  group('Duplicates', () {
    test('finds reworded repeats and keeps the first of each group', () {
      final a = _written('a', 'Define osmosis.');
      final b = _written('b', 'Define osmosis');
      final c = _written('c', 'What is the function of the mitochondria in a cell?');
      final d = _written('d', 'what is the function of the mitochondria in a cell');
      final e = _written('e', 'Name the largest planet in the solar system.');
      final groups = DuplicateDetector.groups([a, b, c, d, e]);
      expect(groups.map((g) => g.map((q) => q.id).toList()), [
        ['a', 'b'],
        ['c', 'd'],
      ]);
      expect(DuplicateDetector.dedupe([a, b, c, e]).map((q) => q.id), ['a', 'c', 'e']);
      expect(DuplicateDetector.dedupe([b, e], existing: [a]).map((q) => q.id), ['e']);
      expect(DuplicateDetector.findIn(d, [a, c])?.id, 'c');
      expect(DuplicateDetector.findIn(e, [a, c]), isNull);
    });
  });

  group('Chunker', () {
    test('stored text splits back into the same parts', () {
      final text = List.generate(60, (i) => 'Paragraph $i. ${'Cells divide and grow. ' * 12}')
          .join('\n\n');
      final parts = QuestionChunker.split(text);
      expect(parts.length, greaterThan(1));
      expect(parts.every((p) => p.length <= QuestionChunker.size), isTrue);
      final stored = QuestionChunker.join(parts);
      expect(QuestionChunker.split(stored), parts);
      // Cutting keeps whole parts only.
      final cut = QuestionChunker.fit(stored, parts.first.length + 10);
      expect(QuestionChunker.split(cut), [parts.first]);
    });
  });

  group('AI parsing', () {
    test('MCQs accept letters, prefixes and option text; broken ones are dropped', () {
      final items = QuestionJson.items(
        QuestionJson.decode('''```json
{"mcqs":[
 {"question":"Which gas do plants absorb?","options":["A) Oxygen","B) Carbon dioxide","C) Nitrogen","D) Helium"],"answer":"B"},
 {"question":"Which planet is the largest?","options":["Mars","Jupiter","Venus","Earth"],"correct":"Jupiter","difficulty":"hard"},
 {"question":"Only three options here?","options":["a","b","c"],"correctIndex":0},
 {"question":"Two options are the same?","options":["x","x","y","z"],"correctIndex":0}
],
"short":[{"question":"Define osmosis briefly.","answer":"Water crossing a membrane.","marks":3}]}
```'''),
        types: {QuestionType.mcq, QuestionType.short},
        random: math.Random(1),
      );
      expect(items.length, 3);
      expect(items[0].correctOption, 'Carbon dioxide');
      expect(items[0].options, containsAll(['Oxygen', 'Nitrogen', 'Helium']));
      expect(items[1].correctOption, 'Jupiter');
      expect(items[1].difficulty, 3);
      expect(items[2].type, QuestionType.short);
      expect(items[2].marks, 3);
      expect(items[2].answer, 'Water crossing a membrane.');
      expect(items.every((q) => q.fromAi), isTrue);
    });

    test('the topic generator tops up, skips repeats and stops when the AI runs dry', () async {
      final log = <String>[];
      var call = 0;
      final client = _client((_) {
        call++;
        if (call == 1) {
          return jsonEncode({
            'mcqs': [
              {'question': 'Which gas do plants absorb?', 'options': ['O2', 'CO2', 'N2', 'He'], 'correctIndex': 1},
              {'question': 'What is the pH of pure water?', 'options': ['5', '6', '7', '8'], 'correctIndex': 2},
            ],
            'short': [
              {'question': 'Define an acid in one sentence.', 'answer': 'A proton donor.'},
            ],
          });
        }
        return '{"mcqs":[],"short":[]}';
      }, log: log);
      final got = await TopicQuestionGenerator(client, random: math.Random(2)).generate(
        const TopicRequest(subject: 'Chemistry', chapter: 'Acids', difficulty: 1, mcqs: 3, shorts: 1),
        existing: [_mcq('old', 'Which gas do plants absorb')],
      );
      // The repeat of an existing question is dropped; later calls give nothing.
      expect(got.map((q) => q.text), ['What is the pH of pure water?', 'Define an acid in one sentence.']);
      expect(got.every((q) => q.subject == 'Chemistry' && q.chapter == 'Acids'), isTrue);
      expect(got.every((q) => q.difficulty == 1), isTrue);
      expect(call, 3, reason: 'one call, then two empty top-ups');
      expect(log.first, contains('EASY'));
      expect(log.first, contains('Do NOT repeat'));
    });

    test('the generator reports a failure when nothing usable comes back', () async {
      final client = _client((_) => 'not json at all');
      expect(
        TopicQuestionGenerator(client).generate(
          const TopicRequest(subject: 'History', topics: 'World War I', longs: 2),
        ),
        throwsA(isA<QuizException>().having((e) => e.kind, 'kind', QuizErrorKind.generationFailed)),
      );
    });

    test('the solver fills only missing written answers', () async {
      final client = _client(
        (_) => jsonEncode({
          'answers': [
            {'id': 'w1', 'answer': 'Water moves across a membrane.', 'markingNotes': 'membrane; water'},
          ],
        }),
      );
      final out = await QuestionSolver(client).solve([
        _mcq('m1', 'Which gas do plants absorb?'),
        _written('w1', 'Define osmosis.'),
        _written('w2', 'Define diffusion.', answer: 'Already written.'),
      ]);
      expect(out[1].answer, 'Water moves across a membrane.');
      expect(out[1].explanation, 'membrane; water');
      expect(out[2].answer, 'Already written.');
    });

    test('the evaluator marks blanks 0 without the AI, clamps and rounds to halves', () async {
      final log = <String>[];
      final client = _client(
        (_) => jsonEncode({
          'marks': [
            {'id': 'w1', 'marks': 1.7, 'feedback': 'You named the membrane.'},
            {'id': 'w2', 'marks': 9, 'feedback': 'Excellent.'},
          ],
        }),
        log: log,
      );
      final w1 = _written('w1', 'Define osmosis.', answer: 'Water across a membrane.');
      final w2 = _written('w2', 'Explain diffusion.', type: QuestionType.long, marks: 5);
      final w3 = _written('w3', 'Define pH.');
      final marks = await AnswerEvaluator(client).evaluate([
        (w1, 'water goes through a membrane'),
        (w2, 'particles spread out from high to low concentration'),
        (w3, '   '),
      ]);
      expect(marks['w1']!.marks, 1.5);
      expect(marks['w2']!.marks, 5);
      expect(marks['w3']!.marks, 0);
      expect(marks['w3']!.feedback, 'Not answered.');
      expect(log.length, 1);
      expect(log.single, isNot(contains('Define pH')));
    });
  });

  group('AppState', () {
    test('papers, sets and the bank upsert by id, newest first', () {
      final state = AppState();
      final p = QuestionPaper(id: 'p1', title: 'One', createdAt: DateTime(2026));
      state.savePaper(p);
      state.savePaper(QuestionPaper(id: 'p2', title: 'Two', createdAt: DateTime(2026)));
      state.savePaper(p.copyWith(title: 'One (edited)'));
      expect(state.papers.map((p) => p.title), ['Two', 'One (edited)']);
      state.deletePaper('p2');
      expect(state.paperById('p2'), isNull);

      state.saveToBank([_mcq('b1', 'Which gas do plants absorb?'), _written('b2', 'Define osmosis.')]);
      state.saveToBank([_written('b2', 'Define osmosis in one line.')]);
      expect(state.bank.length, 2);
      expect(state.bank.firstWhere((q) => q.id == 'b2').text, 'Define osmosis in one line.');
      state.deleteFromBank(['b1']);
      expect(state.bank.map((q) => q.id), ['b2']);

      state.saveQuestionSet(QuestionSet(id: 's1', title: 'Cells', items: const [], createdAt: DateTime(2026)));
      expect(state.questionSetById('s1')?.title, 'Cells');
      state.deleteQuestionSet('s1');
      expect(state.questionSets, isEmpty);
    });
  });

  group('Screens', () {
    late List<String> prompts;

    Future<AppState> pump(
      WidgetTester tester,
      Widget Function(AppState) home, {
      required String Function(String prompt) reply,
      UserRole role = UserRole.teacher,
      void Function(AppState)? seed,
    }) async {
      GoogleFonts.config.allowRuntimeFetching = false;
      tester.view.physicalSize = const Size(390, 1400) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      prompts = [];
      final state = AppState();
      state.signIn(
        UserProfile(
          name: 'Sara Malik',
          email: 'sara@school.edu',
          role: role,
          affiliation: role == UserRole.teacher ? 'Teacher' : 'Grade 10',
          institution: 'City School',
        ),
      );
      seed?.call(state);
      final services = QuizServices(
        aiSettings: AiSettingsController(initial: _ai),
        httpClient: () => MockClient((req) async {
          final p = _prompt(req);
          prompts.add(p);
          return _chat(reply(p));
        }),
      );
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: QuizServicesScope(
            services: services,
            child: CupertinoApp(
              debugShowCheckedModeBanner: false,
              theme: appCupertinoTheme,
              home: home(state),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      return state;
    }

    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('paper builder: totals, AI answer key, duplicate removal', (tester) async {
      final state = await pump(
        tester,
        (_) => const PaperEditorScreen(paperId: 'p1'),
        seed: (s) => s.savePaper(
          QuestionPaper(
            id: 'p1',
            title: 'Acids and bases quiz',
            subject: 'Chemistry',
            items: [
              _mcq('m1', 'Which gas do plants absorb in sunlight?'),
              _written('s1', 'Define an acid.'),
              _written('s2', 'Define an acid'),
              _written('l1', 'Explain neutralisation with an example.', type: QuestionType.long, marks: 5),
            ],
            createdAt: DateTime(2026, 12, 1),
          ),
        ),
        reply: (_) => jsonEncode({
          'answers': [
            {'id': 's1', 'answer': 'A proton donor.'},
            {'id': 's2', 'answer': 'A proton donor.'},
            {'id': 'l1', 'answer': 'Acid + base → salt + water, e.g. HCl + NaOH.'},
          ],
        }),
      );

      expect(find.text('Acids and bases quiz'), findsOneWidget);
      expect(find.text('10'), findsOneWidget, reason: 'automatic total: 1 + 2 + 2 + 5');
      expect(find.text('Section A · Multiple choice questions'), findsOneWidget);
      expect(find.text('POSSIBLE DUPLICATES'), findsOneWidget);
      expect(find.text('3 written answers missing.'), findsOneWidget);

      await tester.tap(find.text('Write with AI'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Answer key complete'), findsOneWidget);
      expect(state.paperById('p1')!.items.every((q) => q.hasAnswer), isTrue);
      expect(prompts.single, contains('Chemistry'));

      await tester.tap(find.text('Remove repeats'));
      await tester.pump();
      expect(state.paperById('p1')!.items.map((q) => q.id), ['m1', 's1', 'l1']);
      expect(find.text('POSSIBLE DUPLICATES'), findsNothing);
      expect(find.text('8'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('answer check: MCQs marked at once, AI suggests written marks', (tester) async {
      await pump(
        tester,
        (_) => const AnswerCheckScreen(paperId: 'p1'),
        seed: (s) => s.savePaper(
          QuestionPaper(
            id: 'p1',
            title: 'Biology test',
            items: [
              _mcq('m1', 'Which gas do plants absorb in sunlight?'),
              _written('s1', 'Define osmosis.', answer: 'Water moving across a membrane.'),
            ],
            createdAt: DateTime(2026, 12, 1),
          ),
        ),
        reply: (_) => jsonEncode({
          'marks': [
            {'id': 's1', 'marks': 1.5, 'feedback': 'You missed the semi-permeable membrane.'},
          ],
        }),
      );
      expect(find.text('0 of 3 marks'), findsOneWidget);

      await tester.tap(find.text('Picked B'));
      await tester.pump();
      expect(find.text('1 of 3 marks'), findsOneWidget);

      await tester.enterText(find.byType(CupertinoTextField).last, 'Water moves through a membrane');
      await tester.pump();
      await tester.tap(find.text('Suggest marks with AI · 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('2.5 of 3 marks'), findsOneWidget);
      expect(find.text('You missed the semi-permeable membrane.'), findsOneWidget);
      expect(prompts.single, contains('Water moves through a membrane'));
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('student set: solve manually, submit, see both answers', (tester) async {
      final state = await pump(
        tester,
        (_) => const QuestionSetSolveScreen(setId: 'qs1'),
        role: UserRole.student,
        seed: (s) => s.saveQuestionSet(
          QuestionSet(
            id: 'qs1',
            title: 'Plant biology',
            subject: 'Biology',
            sourceText: 'Plants absorb carbon dioxide. Osmosis moves water across membranes.',
            items: [
              _mcq('m1', 'Which gas do plants absorb in sunlight?'),
              _written('w1', 'Define osmosis.'),
            ],
            createdAt: DateTime(2026, 12, 1),
          ),
        ),
        reply: (p) => p.contains('Mark each student answer')
            ? jsonEncode({
                'marks': [
                  {'id': 'w1', 'marks': 2, 'feedback': 'Clear and complete.'},
                ],
              })
            : jsonEncode({
                'answers': [
                  {'id': 'w1', 'answer': 'Osmosis is water moving across a membrane.'},
                ],
              }),
      );
      expect(find.text('Question 1 of 2'), findsOneWidget);
      await tester.tap(find.text('Carbon dioxide'));
      await tester.pump();
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Question 2 of 2'), findsOneWidget);
      await tester.enterText(find.byType(CupertinoTextField), 'Water moving through a membrane.');
      await tester.pump();
      await tester.tap(find.text('Submit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Submit').last);
      await tester.pumpAndSettle();

      final set = state.questionSetById('qs1')!;
      expect(set.submitted, isTrue);
      expect(set.scoredMarks, 3);
      expect(find.text('3 of 3 marks'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Clear and complete.'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('YOUR ANSWER · 2/2'), findsOneWidget);
      expect(find.text('Osmosis is water moving across a membrane.'), findsOneWidget);
      expect(find.text('Clear and complete.'), findsOneWidget);
      expect(prompts.length, 2, reason: 'one call writes the AI answer, one marks');
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('AI generator: every suggestion needs approval before it is added', (tester) async {
      List<QuestionItem>? added;
      await pump(
        tester,
        (_) => Builder(
          builder: (context) => CupertinoPageScaffold(
            child: Center(
              child: CupertinoButton(
                onPressed: () async {
                  added = await generateQuestions(
                    context,
                    defaults: const QuestionDefaults(subject: 'Physics', chapter: 'Forces and motion'),
                    existing: [_mcq('old', 'What is the SI unit of force?')],
                  );
                },
                child: const Text('Open generator'),
              ),
            ),
          ),
        ),
        reply: (_) => jsonEncode({
          'mcqs': [
            {'question': 'What is the SI unit of force', 'options': ['Newton', 'Joule', 'Watt', 'Pascal'], 'correctIndex': 0},
            {'question': 'Which law states F = ma?', 'options': ['First', 'Second', 'Third', 'Zeroth'], 'correctIndex': 1},
          ],
          'short': [
            {'question': 'Define inertia in one sentence.', 'answer': 'Resistance to a change in motion.'},
          ],
        }),
      );
      await tester.tap(find.text('Open generator'));
      await tester.pumpAndSettle();
      expect(find.text('AI question generator'), findsOneWidget);
      await tester.tap(find.text('Write 17 questions'));
      await tester.pumpAndSettle();

      // The repeat of the paper's question is dropped; the rest arrive approved.
      expect(find.text('2 of 2 approved'), findsOneWidget);
      expect(find.text('Which law states F = ma?'), findsOneWidget);
      expect(prompts.first, contains('Forces and motion'));
      await tester.tap(find.text('Discard').first);
      await tester.pump();
      expect(find.text('1 of 1 approved'), findsOneWidget);
      await tester.tap(find.text('Add to paper · 1'));
      await tester.pumpAndSettle();
      expect(added!.single.text, 'Define inertia in one sentence.');
      expect(added!.single.subject, 'Physics');
      expect(added!.single.answer, 'Resistance to a change in motion.');
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('question bank: grouped by subject and chapter, filters, repeats removed', (tester) async {
      final state = await pump(
        tester,
        (_) => const QuestionBankScreen(),
        reply: (_) => '{}',
        seed: (s) => s.saveToBank([
          const QuestionItem(id: 'b1', type: QuestionType.mcq, text: 'Which gas do plants absorb in sunlight?', options: ['O2', 'CO2', 'N2', 'He'], correct: 1, subject: 'Biology', chapter: 'Plants', topic: 'Photosynthesis'),
          const QuestionItem(id: 'b2', type: QuestionType.short, text: 'Define osmosis.', subject: 'Biology', chapter: 'Cells', topic: 'Transport', difficulty: 1),
          const QuestionItem(id: 'b3', type: QuestionType.short, text: 'Define osmosis', subject: 'Biology', chapter: 'Cells', topic: 'Transport'),
          const QuestionItem(id: 'b4', type: QuestionType.long, text: 'Explain Newton’s second law with an example.', subject: 'Physics', chapter: 'Forces', topic: 'Laws of motion', difficulty: 3),
        ]),
      );
      expect(find.text('4 of 4 questions'), findsOneWidget);
      expect(find.text('Biology › Cells'), findsOneWidget);
      expect(find.text('TRANSPORT · 2'), findsOneWidget);

      await tester.ensureVisible(find.text('Physics'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Physics'));
      await tester.pump();
      expect(find.text('1 of 4 questions'), findsOneWidget);
      expect(find.text('Biology › Cells'), findsNothing);
      await tester.ensureVisible(find.text('All subjects'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All subjects'));
      await tester.pump();

      await tester.enterText(find.byType(CupertinoTextField).first, 'osmosis');
      await tester.pump();
      expect(find.text('2 of 4 questions'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Find duplicates'));
      await tester.pumpAndSettle();
      expect(find.text('1 repeated question'), findsOneWidget);
      await tester.tap(find.text('Delete repeats'));
      await tester.pumpAndSettle();
      // The bank lists newest first, so the copy shown first (b3) is the one kept.
      expect(state.bank.map((q) => q.id), ['b4', 'b3', 'b1']);
      expect(state.bank.length, 3);
      await tester.pump(const Duration(seconds: 3));
    });
  });
}
