import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:studybuddy/core/services/api/api_client.dart';
import 'package:studybuddy/core/services/exam_sets.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/teacher/teacher_omr_and_grading.dart';

import 'test_helpers.dart';

const _names = [
  'Aisha Khan',
  'Ben Carter',
  'Chloe Nguyen',
  'Daniel Okafor',
  'Elena Rossi',
];

List<ExamQuestion> _questions(int n) => [
  for (var i = 0; i < n; i++)
    ExamQuestion(
      id: 'q$i',
      topic: 'Waves',
      text: 'Question number ${i + 1} about wave behaviour?',
      options: ['Alpha $i', 'Bravo $i', 'Charlie $i', 'Delta $i'],
      correct: i % 4,
    ),
];

Exam _exam(
  String classId, {
  int questions = 10,
  ExamStatus status = ExamStatus.draft,
  List<Submission> subs = const [],
}) => Exam(
  id: 'ex1',
  title: 'Midterm 1',
  classId: classId,
  subject: 'Physics',
  questions: _questions(questions),
  status: status,
  submissions: subs,
  createdAt: DateTime(2026, 1, 1),
);

AppState _makeState({
  int students = 5,
  int questions = 10,
  ExamStatus status = ExamStatus.draft,
  List<Submission> subs = const [],
}) {
  final s = AppState(seed: false);
  final c = s.addClass(
    name: 'Physics 101',
    subject: 'Physics',
    section: 'Section A',
    room: '204',
    schedule: 'Mon 09:00',
  );
  for (var i = 0; i < students; i++) {
    s.addStudentToClass(c.id, _names[i % _names.length]);
  }
  s.addExam(_exam(c.id, questions: questions, status: status, subs: subs));
  return s;
}

/// Three hand-made papers (6 questions, 1 mark each, correct = i % 4).
List<Submission> _graded() => [
  // 6/6, nothing flagged.
  Submission(id: 's1', studentName: 'Ava Stone', answers: [0, 1, 2, 3, 0, 1]),
  // q0 right, q1 wrong, q2 wrong, q3 right, q4 right, q5 wrong = 3/6.
  Submission(
    id: 's2',
    studentName: 'Ben Hill',
    answers: [0, 0, 0, 3, 0, 0],
    flagged: {1},
  ),
  // all wrong = 0/6.
  Submission(
    id: 's3',
    studentName: 'Cy Lane',
    answers: [1, 2, 3, 0, 1, 2],
    flagged: {0, 2},
  ),
];

Future<void> _toast(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 3));

Future<void> _scrollTo(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(
    f,
    250,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _top(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 600));
    await tester.pumpAndSettle();
  }
}

void main() {
  group('ExamSets', () {
    final exam = _exam('c1', questions: 12);

    test('Set A keeps the original order and options', () {
      final a = ExamSets.layout(exam, 0);
      expect(a.questionOrder, List.generate(12, (i) => i));
      for (var i = 0; i < 12; i++) {
        expect(a.questions[i].optionOrder, [0, 1, 2, 3]);
        expect(a.questions[i].question.correct, exam.questions[i].correct);
      }
    });

    test('Sets B and C differ from A and each other, deterministically', () {
      final a = ExamSets.layout(exam, 0);
      final b = ExamSets.layout(exam, 1);
      final c = ExamSets.layout(exam, 2);
      expect(b.questionOrder, isNot(a.questionOrder));
      expect(c.questionOrder, isNot(a.questionOrder));
      expect(b.questionOrder, isNot(c.questionOrder));
      expect(ExamSets.layout(exam, 1).questionOrder, b.questionOrder);
      expect(ExamSets.layout(exam, 2).answerKey, c.answerKey);
      expect(b.questionOrder.toSet(), List.generate(12, (i) => i).toSet());
    });

    test('answer keys map back to the original correct options', () {
      for (final set in [0, 1, 2]) {
        final l = ExamSets.layout(exam, set);
        for (var p = 0; p < l.length; p++) {
          final sq = l.questions[p];
          final original = exam.questions[sq.sourceIndex];
          expect(sq.toOriginalOption(sq.correctDisplay), original.correct);
          expect(sq.toDisplayOption(original.correct), sq.correctDisplay);
          expect(l.answerKey[p], ExamSets.optionLetter(sq.correctDisplay));
          expect(
            sq.question.options[sq.correctDisplay],
            original.options[original.correct],
          );
        }
        // Whole-sheet round trip.
        final canonical = [for (final q in exam.questions) q.correct];
        final sheet = l.fromCanonicalAnswers(canonical);
        expect(sheet, [for (final q in l.questions) q.correctDisplay]);
        expect(l.toCanonicalAnswers(sheet), canonical);
      }
    });

    test('works for tiny exams', () {
      final tiny = _exam('c1', questions: 2);
      expect(ExamSets.layout(tiny, 1).questionOrder, [1, 0]);
    });

    test('simulateScan is deterministic, valid and flags a few papers', () {
      final one = ExamSets.simulateScan(exam, _names);
      final two = ExamSets.simulateScan(exam, _names);
      expect(one.length, 5);
      for (var i = 0; i < one.length; i++) {
        expect(one[i].id, two[i].id);
        expect(one[i].answers, two[i].answers);
        expect(one[i].flagged, two[i].flagged);
        expect(one[i].answers.length, 12);
        expect(one[i].studentName, _names[i]);
      }
      expect(one.any((s) => s.flagged.isNotEmpty), isTrue);
      expect(
        one.every((s) => s.flagged.every((q) => q >= 0 && q < 12)),
        isTrue,
      );
      expect(ExamSets.simulateScan(exam, const []).length, 24);
    });

    test('pseudo QR is deterministic and depends on the payload', () {
      final a = ExamSets.qrMatrix('ex1:A');
      expect(ExamSets.qrMatrix('ex1:A').toString(), a.toString());
      expect(ExamSets.qrMatrix('ex1:B').toString(), isNot(a.toString()));
      expect(a.length, 25);
      expect(a[0][0], isTrue); // finder pattern corner
    });
  });

  group('Studio', () {
    for (final size in const [Size(390, 844), Size(320, 568)]) {
      for (final n in const [6, 10, 25]) {
        testWidgets('renders all $n questions at ${size.width.toInt()}pt', (
          tester,
        ) async {
          final state = _makeState(questions: n);
          await pumpApp(
            tester,
            const ExamBrandingSetsStudioScreen(examId: 'ex1'),
            role: UserRole.teacher,
            size: size,
            state: state,
          );
          await _scrollTo(tester, find.byKey(const ValueKey('omr-q-1')));
          for (var q = 1; q <= n; q++) {
            expect(
              find.byKey(ValueKey('omr-q-$q'), skipOffstage: false),
              findsOneWidget,
              reason: 'question $q row',
            );
            for (var o = 0; o < 4; o++) {
              expect(
                find.byKey(ValueKey('omr-q-$q-b$o'), skipOffstage: false),
                findsOneWidget,
              );
            }
          }
          expect(
            find.byKey(
              ValueKey('omr-grid-${size.width > 350 ? 3 : 2}'),
              skipOffstage: false,
            ),
            findsOneWidget,
          );
        });
      }
    }

    testWidgets('switching sets changes the preview and answer key', (
      tester,
    ) async {
      final state = _makeState(questions: 10);
      await pumpApp(
        tester,
        const ExamBrandingSetsStudioScreen(examId: 'ex1'),
        role: UserRole.teacher,
        state: state,
      );
      final exam = state.examById('ex1')!;
      expect(find.byKey(const ValueKey('paper-qr-ex1:A')), findsOneWidget);

      await _scrollTo(tester, find.text('Answer key'));
      await tester.tap(find.text('Answer key'));
      await tester.pump(const Duration(milliseconds: 200));
      String keyOf(int q) => (tester.widget<Text>(
        find.descendant(
          of: find.byKey(ValueKey('key-$q')),
          matching: find.byType(Text),
        ),
      )).data!;
      final keyA = [for (var q = 1; q <= 10; q++) keyOf(q)];
      expect(keyA.first, '1  A');
      expect(keyA, [
        for (var i = 0; i < 10; i++)
          '${i + 1}  ${ExamSets.optionLetter(exam.questions[i].correct)}',
      ]);

      await _top(tester);
      await tester.tap(find.text('Set B'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('paper-qr-ex1:B')), findsOneWidget);
      expect(find.byKey(const ValueKey('paper-qr-ex1:A')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('paper-set')),
          matching: find.text('Set B'),
        ),
        findsOneWidget,
      );
      await _scrollTo(tester, find.text('Answer key'));
      final keyB = [for (var q = 1; q <= 10; q++) keyOf(q)];
      expect(keyB, isNot(keyA));
      expect(keyB, [
        for (var i = 0; i < 10; i++)
          '${i + 1}  ${ExamSets.layout(exam, 1).answerKey[i]}',
      ]);
    });

    testWidgets('branding sheet updates school name and duration', (
      tester,
    ) async {
      final state = _makeState();
      await pumpApp(
        tester,
        const ExamBrandingSetsStudioScreen(examId: 'ex1'),
        role: UserRole.teacher,
        state: state,
      );
      await tester.tap(find.text('Northfield Academy'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(CupertinoTextField), 'Riverside High');
      await tester.pump();
      await tester.tap(find.byIcon(CupertinoIcons.plus));
      await tester.pump();
      await tester.tap(find.text('Save branding'));
      await tester.pumpAndSettle();
      final e = state.examById('ex1')!;
      expect(e.schoolName, 'Riverside High');
      expect(e.durationMinutes, 65);
      expect(find.text('Riverside High'), findsWidgets);
      await _toast(tester);
    });

    testWidgets('print flow marks a draft exam ready and is honest', (
      tester,
    ) async {
      final state = _makeState(students: 5);
      await pumpApp(
        tester,
        const ExamBrandingSetsStudioScreen(examId: 'ex1'),
        role: UserRole.teacher,
        state: state,
      );
      expect(state.examById('ex1')!.status, ExamStatus.draft);
      await tester.tap(find.text('Print papers & OMR'));
      await tester.pumpAndSettle();
      expect(find.text('Prepare print job'), findsOneWidget);
      await tester.tap(find.text('Prepare print job'));
      await tester.pumpAndSettle();
      expect(find.text('Print job prepared'), findsOneWidget);
      expect(find.textContaining('5 students across 3 sets'), findsOneWidget);
      expect(find.textContaining("isn't connected"), findsOneWidget);
      expect(state.examById('ex1')!.status, ExamStatus.ready);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await _toast(tester);
    });

    testWidgets('print sheet fits a 320pt screen', (tester) async {
      final state = _makeState();
      await pumpApp(
        tester,
        const ExamBrandingSetsStudioScreen(examId: 'ex1'),
        role: UserRole.teacher,
        size: const Size(320, 568),
        state: state,
      );
      await tester.tap(find.text('Print papers & OMR'));
      await tester.pumpAndSettle();
      expect(find.text('Include answer key'), findsOneWidget);
    });

    testWidgets('scan flow creates submissions and opens grading', (
      tester,
    ) async {
      final state = _makeState(students: 5, questions: 8);
      await pumpApp(
        tester,
        const ExamBrandingSetsStudioScreen(examId: 'ex1'),
        role: UserRole.teacher,
        state: state,
      );
      await tester.tap(find.text('Scan preview'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('scan-progress')), findsOneWidget);
      expect(find.text('Preview · sample data'), findsOneWidget);
      expect(state.examById('ex1')!.submissions, isEmpty);

      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      final e = state.examById('ex1')!;
      expect(e.submissions.length, 5);
      expect(e.status, ExamStatus.grading);
      expect(e.submissions.map((s) => s.studentName), _names);
      expect(find.byType(ExamSubmissionsAiGradingScreen), findsOneWidget);
      expect(state.notifications.first.title, 'Scan preview complete');
    });

    testWidgets('a server account is told scanning is not available', (
      tester,
    ) async {
      final api = ApiClient(
        baseUrl: 'http://test',
        client: MockClient((_) async => http.Response('{}', 404)),
        tokenStore: MemoryTokenStore(),
      );
      await api.setSession('access', 'refresh');
      final state = AppState(seed: false, api: api);
      expect(state.isRemote, isTrue);
      await pumpApp(
        tester,
        const ExamBrandingSetsStudioScreen(examId: 'ex1'),
        role: UserRole.teacher,
        state: state,
      );
      final c = state.addClass(
        name: 'Physics 101',
        subject: 'Physics',
        section: 'A',
        room: '1',
        schedule: 'Mon',
      );
      state.addExam(_exam(c.id, questions: 4));
      await tester.pump();
      await tester.tap(find.text('Scan preview'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Paper scanning is not available yet'), findsOneWidget);
      expect(find.byType(ScanPapersScreen), findsNothing);
      expect(state.examById('ex1')!.submissions, isEmpty);
    });

    testWidgets('cancelling a scan keeps the exam untouched', (tester) async {
      final state = _makeState(students: 24);
      await pumpApp(
        tester,
        const ExamBrandingSetsStudioScreen(examId: 'ex1'),
        role: UserRole.teacher,
        state: state,
      );
      await tester.tap(find.text('Scan preview'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(find.byType(ScanPapersScreen), findsNothing);
      await tester.pump(const Duration(seconds: 8));
      expect(state.examById('ex1')!.submissions, isEmpty);
      expect(state.examById('ex1')!.status, ExamStatus.draft);
    });

    testWidgets('existing scans can be kept or rescanned', (tester) async {
      final state = _makeState(
        questions: 6,
        status: ExamStatus.grading,
        subs: _graded(),
      );
      await pumpApp(
        tester,
        const ExamBrandingSetsStudioScreen(examId: 'ex1'),
        role: UserRole.teacher,
        state: state,
      );
      await tester.tap(find.text('Scan preview'));
      await tester.pumpAndSettle();
      expect(find.text('3 papers already scanned'), findsOneWidget);
      await tester.tap(find.text('Open grading'));
      await tester.pumpAndSettle();
      expect(find.byType(ExamSubmissionsAiGradingScreen), findsOneWidget);
      expect(state.examById('ex1')!.submissions.length, 3);
    });
  });

  group('Grading', () {
    Future<AppState> open(
      WidgetTester tester, {
      Size size = const Size(390, 844),
      ExamStatus status = ExamStatus.grading,
    }) async {
      final state = _makeState(questions: 6, status: status, subs: _graded());
      await pumpApp(
        tester,
        const ExamSubmissionsAiGradingScreen(examId: 'ex1'),
        role: UserRole.teacher,
        size: size,
        state: state,
      );
      return state;
    }

    testWidgets('summary is computed from the submissions', (tester) async {
      await open(tester);
      String stat(String key) => tester
          .widget<Text>(
            find
                .descendant(
                  of: find.byKey(ValueKey(key)),
                  matching: find.byType(Text),
                )
                .first,
          )
          .data!;
      expect(stat('stat-scanned'), '3');
      expect(stat('stat-average'), '50%');
      expect(stat('stat-range'), '100% / 0%');
      expect(stat('stat-review'), '2');
      expect(find.text('3/6 · 1 flagged'), findsOneWidget);
    });

    testWidgets('filters papers', (tester) async {
      await open(tester);
      expect(find.byKey(const ValueKey('paper-s1')), findsOneWidget);
      await tester.tap(find.text('Needs review'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('paper-s1')), findsNothing);
      expect(find.byKey(const ValueKey('paper-s2')), findsOneWidget);
      expect(find.byKey(const ValueKey('paper-s3')), findsOneWidget);
      await tester.tap(find.text('Reviewed'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('paper-s2')), findsNothing);
      expect(
        find.textContaining('No papers have been marked reviewed'),
        findsOneWidget,
      );
      await tester.tap(find.text('All'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('paper-s3')), findsOneWidget);
    });

    testWidgets('question stats are computed per question', (tester) async {
      await open(tester);
      await tester.tap(find.text('Question stats'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Q1 · 67% correct'), findsOneWidget);
      expect(find.text('Q2 · 33% correct'), findsOneWidget);
      expect(find.text('Hard question'), findsWidgets);
    });

    testWidgets('overrides recalculate the score and can be reset', (
      tester,
    ) async {
      final state = await open(tester);
      await tester.tap(find.byKey(const ValueKey('paper-s2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('detail-score')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('detail-score'))).data,
        '3/6',
      );

      await _scrollTo(tester, find.byKey(const ValueKey('override-1')));
      expect(find.textContaining(ExamSets.scanNote('s2', 1)), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('override-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mark correct'));
      await tester.pumpAndSettle();
      expect(state.examById('ex1')!.submissions[1].overrides, {1: true});
      expect(
        state
            .examById('ex1')!
            .submissions[1]
            .score(state.examById('ex1')!.questions),
        4,
      );
      expect(find.text('Teacher override: counted correct'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('override-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset to scanned answer'));
      await tester.pumpAndSettle();
      expect(state.examById('ex1')!.submissions[1].overrides, isEmpty);

      await tester.tap(find.byKey(const ValueKey('override-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mark incorrect'));
      await tester.pumpAndSettle();
      expect(state.examById('ex1')!.submissions[1].overrides, {1: false});
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('detail-score')),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('detail-score'))).data,
        '3/6',
      ); // q1 was already wrong, so forcing it wrong changes nothing
    });

    testWidgets('mark reviewed clears the review state', (tester) async {
      final state = await open(tester);
      await tester.tap(find.byKey(const ValueKey('paper-s2')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mark reviewed'));
      await tester.pumpAndSettle();
      final sub = state.examById('ex1')!.submissions[1];
      expect(sub.reviewed, isTrue);
      expect(sub.needsReview, isFalse);
      expect(find.byType(SubmissionDetailScreen), findsNothing);
      expect(
        tester
            .widget<Text>(
              find
                  .descendant(
                    of: find.byKey(const ValueKey('stat-review')),
                    matching: find.byType(Text),
                  )
                  .first,
            )
            .data,
        '1',
      );
      await _toast(tester);
    });

    testWidgets('publish asks for confirmation with real counts', (
      tester,
    ) async {
      final state = await open(tester);
      await tester.tap(find.text('Publish results'));
      await tester.pumpAndSettle();
      expect(
        find.text('Publish 3 results to Physics 101 · Section A?'),
        findsOneWidget,
      );
      expect(
        find.textContaining('2 papers have flagged marks'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(state.examById('ex1')!.status, ExamStatus.grading);

      await tester.tap(find.text('Publish results'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Publish anyway'));
      await tester.pumpAndSettle();
      expect(state.examById('ex1')!.status, ExamStatus.published);
      expect(state.notifications.first.title, 'Results published');
      expect(find.text('Unpublish results'), findsOneWidget);
      expect(find.text('Publish results'), findsNothing);
      await _toast(tester);

      await tester.tap(find.text('Unpublish results'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unpublish'));
      await tester.pumpAndSettle();
      expect(state.examById('ex1')!.status, ExamStatus.grading);
      await _toast(tester);
    });

    testWidgets('publishing with everything reviewed uses a plain confirm', (
      tester,
    ) async {
      final state = await open(tester);
      final e = state.examById('ex1')!;
      state.updateExam(
        e.copyWith(
          submissions: [
            for (final s in e.submissions) s.copyWith(reviewed: true),
          ],
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('Publish results'));
      await tester.pumpAndSettle();
      expect(find.textContaining('have flagged marks'), findsNothing);
      await tester.tap(find.text('Publish'));
      await tester.pumpAndSettle();
      expect(state.examById('ex1')!.status, ExamStatus.published);
      await _toast(tester);
    });

    testWidgets('published papers are read only', (tester) async {
      await open(tester, status: ExamStatus.published);
      await tester.tap(find.byKey(const ValueKey('paper-s2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('override-1')), findsNothing);
      expect(find.text('Mark reviewed'), findsNothing);
    });

    for (final size in const [Size(320, 568), Size(390, 844)]) {
      testWidgets('grading and detail fit ${size.width.toInt()}pt', (
        tester,
      ) async {
        await open(tester, size: size);
        await _scrollTo(tester, find.text('Question stats'));
        await tester.tap(find.text('Question stats'));
        await tester.pump(const Duration(milliseconds: 400));
        await _top(tester);
        await _scrollTo(tester, find.text('Papers'));
        await tester.tap(find.text('Papers'));
        await tester.pump(const Duration(milliseconds: 400));
        await _scrollTo(tester, find.byKey(const ValueKey('paper-s3')));
        await tester.tap(find.byKey(const ValueKey('paper-s3')));
        await tester.pumpAndSettle();
        await _scrollTo(tester, find.byKey(const ValueKey('q-card-5')));
      });
    }

    testWidgets('empty state offers to scan papers', (tester) async {
      final state = _makeState();
      await pumpApp(
        tester,
        const ExamSubmissionsAiGradingScreen(examId: 'ex1'),
        role: UserRole.teacher,
        state: state,
      );
      expect(find.text('No papers scanned yet'), findsOneWidget);
      await tester.tap(find.text('Scan papers'));
      await tester.pumpAndSettle();
      expect(find.byType(ExamBrandingSetsStudioScreen), findsOneWidget);
    });
  });
}
