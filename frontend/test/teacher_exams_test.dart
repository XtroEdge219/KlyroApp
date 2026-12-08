import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/services/exam_generator.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/widgets/glass.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/teacher/teacher_lesson_and_assessment.dart';

import 'test_helpers.dart';

Future<AppState> _pumpTeacher(
  WidgetTester tester,
  Widget home, {
  Size size = const Size(390, 844),
}) {
  return pumpApp(tester, home, role: UserRole.teacher, size: size);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

bool _onScreen(WidgetTester tester, Finder f) {
  final c = tester.getCenter(f);
  final s = tester.view.physicalSize / tester.view.devicePixelRatio;
  return c.dx >= 0 && c.dy >= 0 && c.dx <= s.width && c.dy <= s.height;
}

Future<void> _tapText(WidgetTester tester, String text) async {
  final f = find.text(text).first;
  if (!_onScreen(tester, f)) {
    await tester.ensureVisible(f);
    await tester.pump();
  }
  await tester.tap(f);
  await _settle(tester);
}

Future<void> _tapChip(WidgetTester tester, String text) async {
  final f = find.text(text).first;
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _settle(tester);
}

Future<void> _tapIcon(WidgetTester tester, IconData icon, {int at = 0}) async {
  final f = find.byIcon(icon).at(at);
  // Long lists build lazily: scroll the control into existence first.
  if (find.byIcon(icon).evaluate().length <= at) {
    await tester.scrollUntilVisible(
      find.text('Marks per question'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _settle(tester);
}

void main() {
  group('ExamGenerator', () {
    test('builds the requested number of questions with marks', () {
      final exam = ExamGenerator.generate(
        id: 'x1',
        title: 'T',
        classId: 'c1',
        subject: 'Physics',
        topics: const ['Waves', 'Mechanics'],
        count: 12,
        marksPerQuestion: 2,
        schoolName: 'S',
        seed: 3,
      );
      expect(exam.questions.length, 12);
      expect(exam.totalMarks, 24);
      expect(exam.status, ExamStatus.draft);
      expect({for (final q in exam.questions) q.id}.length, 12);
      // 6 distinct physics wave/mechanics questions exist, so the first 6 are unique.
      final firstSix = exam.questions.take(6).map((q) => q.text).toSet();
      expect(firstSix.length, 6);
      expect(ExamGenerator.validate(exam), isNull);
    });

    test('validate flags blank questions', () {
      final blank = ExamGenerator.blank(id: 'b', topic: 'Waves');
      final exam = Exam(
        id: 'e',
        title: 't',
        classId: 'c1',
        subject: 'Physics',
        questions: [blank],
        createdAt: DateTime(2026),
      );
      expect(ExamGenerator.validate(exam)!.index, 0);
    });
  });

  group('ExamsListScreen', () {
    testWidgets('filters, status-based actions, duplicate and delete', (
      tester,
    ) async {
      final state = await _pumpTeacher(tester, const ExamsListScreen());
      expect(find.text('Midterm 1: Acoustics & Waves'), findsOneWidget);
      expect(find.text('Kinematics Quiz'), findsOneWidget);
      expect(find.textContaining('scanned'), findsOneWidget);
      expect(find.textContaining('need review'), findsOneWidget);

      await _tapChip(tester, 'Drafts');
      expect(find.text('Kinematics Quiz'), findsOneWidget);
      expect(find.text('Midterm 1: Acoustics & Waves'), findsNothing);

      await _tapChip(tester, 'Grading');
      expect(find.text('Midterm 1: Acoustics & Waves'), findsOneWidget);
      expect(find.text('Kinematics Quiz'), findsNothing);

      await _tapChip(tester, 'Published');
      expect(find.text('No published exams'), findsOneWidget);
      expect(find.text('Create exam'), findsOneWidget);

      await _tapChip(tester, 'All');

      // Duplicate the draft (second card).
      final before = state.exams.length;
      await _tapIcon(tester, CupertinoIcons.ellipsis_circle, at: 1);
      await _tapText(tester, 'Duplicate');
      expect(state.exams.length, before + 1);
      final copy = state.exams.first;
      expect(copy.title, 'Kinematics Quiz (copy)');
      expect(copy.status, ExamStatus.draft);
      expect(copy.id, isNot('e2'));
      expect(copy.questions.length, state.examById('e2')!.questions.length);

      // Delete it again, confirming the dialog.
      await tester.pump(const Duration(seconds: 3));
      await _tapIcon(tester, CupertinoIcons.ellipsis_circle, at: 0);
      await _tapText(tester, 'Delete');
      expect(find.textContaining('will be removed'), findsOneWidget);
      await _tapText(tester, 'Delete');
      expect(state.exams.length, before);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('tapping a draft opens the editor', (tester) async {
      await _pumpTeacher(tester, const ExamsListScreen());
      await _tapText(tester, 'Kinematics Quiz');
      expect(find.text('Edit exam'), findsWidgets);
      expect(find.text('Continue to sets & OMR'), findsOneWidget);
    });

    testWidgets('empty state offers a create action', (tester) async {
      final state = AppState(seed: false);
      await pumpApp(
        tester,
        const ExamsListScreen(),
        role: UserRole.teacher,
        state: state,
      );
      expect(find.text('No exams yet'), findsOneWidget);
      await _tapText(tester, 'Create exam');
      expect(find.text('Generate exam'), findsOneWidget);
    });

    testWidgets('fits 320x568', (tester) async {
      await _pumpTeacher(
        tester,
        const ExamsListScreen(),
        size: const Size(320, 568),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('AssessmentGeneratorSetupScreen', () {
    testWidgets('validates, then generates an exam and opens the editor', (
      tester,
    ) async {
      final state = await _pumpTeacher(
        tester,
        const AssessmentGeneratorSetupScreen(classId: 'c1'),
      );
      expect(find.text('Generate exam'), findsOneWidget);
      // Default title follows the class subject.
      expect(
        find.widgetWithText(CupertinoTextField, 'Physics Quiz'),
        findsOneWidget,
      );

      // Empty title fails.
      await tester.enterText(find.byType(CupertinoTextField).first, '');
      await tester.pump();
      await _tapText(tester, 'Generate exam');
      expect(find.text('Give the exam a title.'), findsOneWidget);
      expect(state.exams.length, 2);

      // No topics fails.
      await tester.enterText(
        find.byType(CupertinoTextField).first,
        'Unit test paper',
      );
      await tester.pump();
      await _tapText(tester, 'Clear');
      await _tapText(tester, 'Generate exam');
      expect(find.text('Pick at least one topic.'), findsOneWidget);
      expect(state.exams.length, 2);
      await tester.pump(const Duration(seconds: 3));

      // Fix it and bump questions 10 -> 15 and marks 1 -> 2.
      await _tapText(tester, 'Select all');
      for (var i = 0; i < 5; i++) {
        await _tapIcon(tester, CupertinoIcons.plus, at: 0);
      }
      await _tapIcon(tester, CupertinoIcons.plus, at: 1);
      await _tapText(tester, 'Generate exam');
      await tester.pump(const Duration(milliseconds: 700));
      await _settle(tester);

      expect(state.exams.length, 3);
      final exam = state.exams.first;
      expect(exam.title, 'Unit test paper');
      expect(exam.questions.length, 15);
      expect(exam.totalMarks, 30);
      expect(exam.status, ExamStatus.draft);
      expect(exam.classId, 'c1');
      expect(find.text('Edit exam'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('the topics card is as wide as the other cards', (
      tester,
    ) async {
      await _pumpTeacher(
        tester,
        const AssessmentGeneratorSetupScreen(classId: 'c1'),
      );
      Rect card(Finder inside) => tester.getRect(
        find.ancestor(of: inside, matching: find.byType(GlassSurface)).first,
      );
      final topics = card(find.byType(Wrap).first);
      final cls = card(find.text('Subject'));
      expect(topics.left, cls.left);
      expect(topics.width, cls.width);
    });

    testWidgets('fits 320x568', (tester) async {
      await _pumpTeacher(
        tester,
        const AssessmentGeneratorSetupScreen(),
        size: const Size(320, 568),
      );
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(ListView), const Offset(0, -2000));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('AssessmentEditorScreen', () {
    testWidgets('edit, add, delete, replace and reorder persist to state', (
      tester,
    ) async {
      final state = await _pumpTeacher(
        tester,
        const AssessmentEditorScreen(examId: 'e2'),
      );
      final original = state.examById('e2')!;
      expect(original.questions.length, 6);

      // Inline title edit.
      await tester.enterText(
        find.byKey(const ValueKey('exam-title')),
        'Kinematics Test',
      );
      await tester.pump();
      expect(state.examById('e2')!.title, 'Kinematics Test');

      // Edit question 1.
      await tester.tap(find.text(original.questions.first.text));
      await _settle(tester);
      expect(find.text('Question 1'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('q-text')).last,
        'Edited question text?',
      );
      await tester.enterText(
        find.byKey(const ValueKey('opt-1')).last,
        'Edited option B',
      );
      await tester.tap(find.byKey(const ValueKey('correct-1')));
      await tester.pump();
      await _tapText(tester, 'Done');
      var q0 = state.examById('e2')!.questions.first;
      expect(q0.text, 'Edited question text?');
      expect(q0.options[1], 'Edited option B');
      expect(q0.correct, 1);
      expect(find.text('Edited question text?'), findsOneWidget);

      // Add a blank question and cancel by closing it blank: it disappears.
      await tester.tap(
        find.widgetWithIcon(AppNavIconButton, CupertinoIcons.add),
      );
      await _settle(tester);
      expect(state.examById('e2')!.questions.length, 7);
      await _tapText(tester, 'Done');
      expect(state.examById('e2')!.questions.length, 6);

      // Add a real question.
      await tester.tap(
        find.widgetWithIcon(AppNavIconButton, CupertinoIcons.add),
      );
      await _settle(tester);
      await tester.enterText(
        find.byKey(const ValueKey('q-text')).last,
        'What is 2 + 2?',
      );
      await tester.enterText(find.byKey(const ValueKey('opt-0')).last, '3');
      await tester.enterText(find.byKey(const ValueKey('opt-1')).last, '4');
      await tester.tap(find.byKey(const ValueKey('correct-1')));
      await tester.pump();
      await _tapText(tester, 'Done');
      var qs = state.examById('e2')!.questions;
      expect(qs.length, 7);
      expect(qs.last.text, 'What is 2 + 2?');
      expect(qs.last.options, ['3', '4']);
      expect(qs.last.correct, 1);
      expect(state.examById('e2')!.totalMarks, 7);

      // Delete it from its sheet (with confirmation).
      await tester.scrollUntilVisible(
        find.text('What is 2 + 2?'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(find.text('What is 2 + 2?'));
      await _settle(tester);
      await _tapText(tester, 'Delete question');
      await _tapText(tester, 'Delete');
      expect(state.examById('e2')!.questions.length, 6);
      await tester.pump(const Duration(seconds: 3));

      // Replace question 2 with another from the bank.
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
      await _settle(tester);
      final oldSecond = state.examById('e2')!.questions[0];
      await tester.ensureVisible(find.text('Replace').at(0));
      await tester.pump();
      await tester.tap(find.text('Replace').at(0));
      await _settle(tester);
      final newSecond = state.examById('e2')!.questions[0];
      expect(newSecond.id, isNot(oldSecond.id));
      expect(newSecond.text, isNot(oldSecond.text));
      await tester.pump(const Duration(seconds: 3));

      // Reorder: drag the first handle down past the second card.
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
      await _settle(tester);
      final before = state.examById('e2')!.questions.map((q) => q.id).toList();
      final handle = find.byKey(const ValueKey('handle-0'));
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await tester.pump(const Duration(milliseconds: 100));
      for (var i = 0; i < 12; i++) {
        await gesture.moveBy(const Offset(0, 40));
        await tester.pump(const Duration(milliseconds: 30));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      await _settle(tester);
      final after = state.examById('e2')!.questions.map((q) => q.id).toList();
      expect(after.length, before.length);
      expect(after, isNot(before));
      expect(after.first, isNot(before.first));
      expect(after.toSet(), before.toSet());
    });

    testWidgets('continue validates, marks ready and opens sets studio', (
      tester,
    ) async {
      final state = await _pumpTeacher(
        tester,
        const AssessmentEditorScreen(examId: 'e2'),
      );
      // Blank out question 1 text so validation blocks.
      final e = state.examById('e2')!;
      state.updateExam(
        e.copyWith(
          questions: [
            e.questions.first.copyWith(text: ''),
            ...e.questions.skip(1),
          ],
        ),
      );
      await tester.pump();
      expect(find.text('Needs attention'), findsOneWidget);
      await _tapText(tester, 'Continue to sets & OMR');
      expect(find.text('Question 1 needs question text.'), findsOneWidget);
      expect(state.examById('e2')!.status, ExamStatus.draft);
      await _tapText(tester, 'OK');
      // The fix sheet opened for question 1.
      expect(find.text('Question 1'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('q-text')).last,
        'Fixed question?',
      );
      await tester.pump();
      await _tapText(tester, 'Done');
      expect(state.examById('e2')!.questions.first.text, 'Fixed question?');

      await _tapText(tester, 'Continue to sets & OMR');
      expect(state.examById('e2')!.status, ExamStatus.ready);
      // Draft toast
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('exams with scanned papers lock structure', (tester) async {
      await _pumpTeacher(tester, const AssessmentEditorScreen(examId: 'e1'));
      expect(find.textContaining('scanned papers attached'), findsOneWidget);
      expect(find.text('Replace'), findsNothing);
      expect(find.byIcon(CupertinoIcons.line_horizontal_3), findsNothing);
    });

    testWidgets('fits 320x568 with the edit sheet open', (tester) async {
      await _pumpTeacher(
        tester,
        const AssessmentEditorScreen(examId: 'e2'),
        size: const Size(320, 568),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(
        find.text(
          AppScope.read(tester.element(find.byType(AssessmentEditorScreen)))
              .examById('e2')!
              .questions
              .first
              .text,
        ),
      );
      await _settle(tester);
      expect(find.text('Delete question'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _tapText(tester, 'Done');
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}
