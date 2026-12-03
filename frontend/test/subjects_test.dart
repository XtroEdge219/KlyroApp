import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/data/question_bank.dart';
import 'package:studybuddy/core/data/subject_catalog.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/student/student_library_and_upload.dart';
import 'package:studybuddy/screens/student/student_solver_and_mcqs.dart';
import 'package:studybuddy/screens/student/student_tests_and_profile.dart';
import 'package:studybuddy/screens/student/subjects_screen.dart';

import 'test_helpers.dart';

const _student = UserProfile(
  name: 'Jane Doe',
  email: 'jane.doe@oxford.edu',
  role: UserRole.student,
  affiliation: 'Undergraduate · Year 2',
  institution: 'Oxford',
);

AppState _fresh({List<String> subjects = const []}) {
  final s = AppState(seed: false);
  s.signIn(_student.copyWith(subjects: subjects));
  return s;
}

SavedQuiz _quiz(String subject, {String id = 'qz1'}) => SavedQuiz(
  id: id,
  title: '$subject quiz',
  createdAt: DateTime(2026, 3, 1),
  difficulty: 2,
  sourceNames: const ['notes.pdf'],
  sourceText: 'Some notes about $subject. ' * 8,
  questions: [
    for (var i = 0; i < 3; i++)
      McqQuestion(
        id: '$id-q$i',
        subject: subject,
        topic: 'Basics',
        text: '$subject question ${i + 1}?',
        options: const ['A', 'B', 'C', 'D'],
        correct: 0,
        explanation: 'Because.',
      ),
  ],
);

const _tall = Size(390, 1800);

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle(const Duration(milliseconds: 100));
  // Let any toast time out so no timers are left behind.
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

void main() {
  group('SubjectCatalog', () {
    test('clean collapses spacing; canonical fixes known spellings only', () {
      expect(SubjectCatalog.clean('  data   science '), 'data science');
      expect(SubjectCatalog.canonical('physics'), 'Physics');
      expect(SubjectCatalog.canonical(' organic  chemistry'), 'organic chemistry');
    });

    test('validate refuses empty, long, reserved and duplicate names', () {
      expect(SubjectCatalog.validate('  ', const []), isNotNull);
      expect(SubjectCatalog.validate('x' * 41, const []), isNotNull);
      expect(SubjectCatalog.validate('Mixed', const []), isNotNull);
      expect(SubjectCatalog.validate('other', const []), isNotNull);
      expect(SubjectCatalog.validate('physics', ['Physics']), contains('already'));
      expect(SubjectCatalog.validate('Latin', ['Physics']), isNull);
      // Renaming a subject to its own name (or new casing) is fine.
      expect(
        SubjectCatalog.validate('PHYSICS', ['Physics'], except: 'Physics'),
        isNull,
      );
    });

    test('hasBank is true only for the offline bank subjects', () {
      for (final s in QuestionBank.subjects) {
        expect(SubjectCatalog.hasBank(s), isTrue, reason: s);
      }
      expect(SubjectCatalog.hasBank('physics'), isTrue);
      expect(SubjectCatalog.hasBank('Latin'), isFalse);
    });

    test('remainingSuggestions skips what the student already has', () {
      final left = SubjectCatalog.remainingSuggestions(['physics', 'Law']);
      expect(left, isNot(contains('Physics')));
      expect(left, isNot(contains('Law')));
      expect(left, contains('Chemistry'));
    });
  });

  group('AppState subjects', () {
    test('no subjects yet → pickers offer the bank subjects', () {
      final s = _fresh();
      expect(s.mySubjects, isEmpty);
      expect(s.studySubjects, QuestionBank.subjects);
    });

    test('add: stores proper spelling, rejects duplicates and bad names', () {
      final s = _fresh();
      expect(s.addSubject('physics'), 'Physics');
      expect(s.addSubject('  Organic   Chemistry '), 'Organic Chemistry');
      expect(s.addSubject('PHYSICS'), isNull);
      expect(s.addSubject(''), isNull);
      expect(s.addSubject('Mixed'), isNull);
      expect(s.mySubjects, ['Physics', 'Organic Chemistry']);
      expect(s.studySubjects, ['Physics', 'Organic Chemistry']);
    });

    test('there is a cap on how many subjects one student can keep', () {
      final s = _fresh();
      for (var i = 0; i < SubjectCatalog.maxSubjects; i++) {
        expect(s.addSubject('Subject $i'), isNotNull);
      }
      expect(s.addSubject('One more'), isNull);
      expect(s.subjectError('One more'), contains('up to'));
    });

    test('remove keeps library items labelled', () {
      final s = _fresh(subjects: ['Latin', 'Physics']);
      s.addDoc(
        title: 'Declensions',
        subject: 'Latin',
        pages: 2,
        kind: DocKind.pdf,
        summary: '',
        topics: const [],
      );
      s.removeSubject('latin');
      expect(s.mySubjects, ['Physics']);
      expect(s.docs.single.subject, 'Latin');
    });

    test('rename re-files library items and saved quiz questions', () {
      final s = _fresh(subjects: ['Latin', 'Physics']);
      s.addDoc(
        title: 'Declensions',
        subject: 'Latin',
        pages: 2,
        kind: DocKind.pdf,
        summary: '',
        topics: const [],
      );
      s.saveQuiz(_quiz('Latin'));
      expect(s.renameSubject('Latin', 'Classical Latin'), 'Classical Latin');
      expect(s.mySubjects, ['Classical Latin', 'Physics']);
      expect(s.docs.single.subject, 'Classical Latin');
      expect(
        s.savedQuizzes.single.questions.every(
          (q) => q.subject == 'Classical Latin',
        ),
        isTrue,
      );
      // A clash with another subject is refused and changes nothing.
      expect(s.renameSubject('Classical Latin', 'physics'), isNull);
      expect(s.mySubjects, ['Classical Latin', 'Physics']);
    });

    test('ensureSubject adds once and ignores teachers', () {
      final s = _fresh(subjects: ['Physics']);
      s.ensureSubject('physics');
      s.ensureSubject('Latin');
      s.ensureSubject('LATIN');
      expect(s.mySubjects, ['Physics', 'Latin']);

      final t = AppState(seed: false)
        ..signIn(
          const UserProfile(
            name: 'Prof',
            email: 'p@school.edu',
            role: UserRole.teacher,
            affiliation: 'x',
            institution: 'y',
          ),
        );
      t.ensureSubject('Latin');
      expect(t.mySubjects, isEmpty);
    });

    test('practice pool = bank + the student\'s saved quizzes', () {
      final s = _fresh(subjects: ['Physics', 'Latin']);
      final bank = s.practicePoolFor('Physics').length;
      expect(bank, greaterThan(0));
      expect(s.practicePoolFor('Latin'), isEmpty);
      s.saveQuiz(_quiz('Latin'));
      s.saveQuiz(_quiz('physics', id: 'qz2'));
      expect(s.practicePoolFor('Latin'), hasLength(3));
      expect(s.practicePoolFor('Physics').length, bank + 3);
    });
  });

  group('QuestionBank.pickFrom', () {
    test('empty source gives no questions', () {
      expect(QuestionBank.pickFrom(const []), isEmpty);
    });

    test('small pools are cycled up to the requested count', () {
      final pool = _quiz('Latin').questions;
      final picked = QuestionBank.pickFrom(pool, count: 7);
      expect(picked, hasLength(7));
      expect({for (final q in picked) q.id}, {for (final q in pool) q.id});
    });
  });

  group('Subjects screen', () {
    testWidgets('empty state offers to add a subject', (tester) async {
      await pumpApp(tester, const SubjectsScreen());
      expect(find.text('No subjects yet'), findsOneWidget);
      expect(find.text('Add a subject'), findsOneWidget);
    });

    testWidgets('add a custom subject through the sheet', (tester) async {
      final s = await pumpApp(tester, const SubjectsScreen());
      await tester.tap(find.text('Add a subject'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(CupertinoTextField), 'Organic Chemistry');
      await tester.pump();
      await tester.tap(find.text('Add subject'));
      await tester.pumpAndSettle();
      expect(s.mySubjects, ['Organic Chemistry']);
      expect(find.text('Organic Chemistry'), findsOneWidget);
      await _settle(tester);
    });

    testWidgets('a duplicate shows the reason and adds nothing', (tester) async {
      final s = _fresh(subjects: ['Physics']);
      await pumpApp(tester, const SubjectsScreen(), state: s);
      await tester.tap(find.bySemanticsLabel('Add subject'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(CupertinoTextField), 'physics');
      await tester.pump();
      expect(find.text('You already have “Physics”.'), findsOneWidget);
      await tester.tap(find.text('Add subject'));
      await tester.pumpAndSettle();
      expect(s.mySubjects, ['Physics']);
      // Sheet is still open.
      expect(find.text('New subject'), findsOneWidget);
    });

    testWidgets('a suggestion chip adds the subject', (tester) async {
      final s = _fresh(subjects: ['Physics']);
      await pumpApp(tester, const SubjectsScreen(), state: s);
      await tester.tap(find.text('Chemistry'));
      await tester.pumpAndSettle();
      expect(s.mySubjects, ['Physics', 'Chemistry']);
      await _settle(tester);
    });

    testWidgets('rename and remove from the row menu', (tester) async {
      final s = _fresh(subjects: ['Latin', 'Physics']);
      await pumpApp(tester, const SubjectsScreen(), state: s);

      await tester.tap(find.text('Latin'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(CupertinoTextField), 'Greek');
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(s.mySubjects, ['Greek', 'Physics']);
      await _settle(tester);

      await tester.tap(find.text('Greek'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      // Confirm dialog.
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();
      expect(s.mySubjects, ['Physics']);
      await _settle(tester);
    });

    testWidgets('practising a subject with no questions explains why', (
      tester,
    ) async {
      final s = _fresh(subjects: ['Latin']);
      await pumpApp(tester, const SubjectsScreen(), state: s);
      await tester.tap(find.text('Latin'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Practice'));
      await tester.pumpAndSettle();
      expect(find.text('No questions for Latin yet'), findsOneWidget);
      expect(find.byType(McqPracticeScreen), findsNothing);
    });

    testWidgets('practising a subject with saved-quiz questions starts', (
      tester,
    ) async {
      final s = _fresh(subjects: ['Latin']);
      s.saveQuiz(_quiz('Latin'));
      await pumpApp(tester, const SubjectsScreen(), state: s);
      await tester.tap(find.text('Latin'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Practice'));
      await tester.pumpAndSettle();
      expect(find.byType(McqPracticeScreen), findsOneWidget);
    });
  });

  group('Where subjects show up', () {
    testWidgets('Practice tab lists my subjects and can add one', (
      tester,
    ) async {
      final s = _fresh(subjects: ['Latin', 'Physics']);
      await pumpApp(tester, const GenerateMcqsSetupScreen(), state: s, size: _tall);
      expect(find.text('Latin'), findsOneWidget);
      expect(find.text('Chemistry'), findsNothing);
      expect(find.text('Manage'), findsOneWidget);

      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(CupertinoTextField), 'Greek');
      await tester.pump();
      await tester.tap(find.text('Add subject'));
      await tester.pumpAndSettle();
      expect(s.mySubjects, ['Latin', 'Physics', 'Greek']);
      expect(find.text('Greek'), findsOneWidget);
      await _settle(tester);
    });

    testWidgets('Practice tab warns when a subject has no questions', (
      tester,
    ) async {
      final s = _fresh(subjects: ['Latin', 'Physics']);
      await pumpApp(tester, const GenerateMcqsSetupScreen(), state: s, size: _tall);
      await tester.tap(find.text('Latin'));
      await tester.pump();
      expect(find.textContaining('No practice questions for Latin'), findsOneWidget);
    });

    testWidgets('Practice tab falls back to the bank subjects', (tester) async {
      await pumpApp(tester, const GenerateMcqsSetupScreen(), size: _tall);
      for (final subject in QuestionBank.subjects) {
        expect(find.text(subject), findsWidgets, reason: subject);
      }
    });

    testWidgets('Mock test chips follow my subjects', (tester) async {
      final s = _fresh(subjects: ['Latin', 'Physics']);
      await pumpApp(tester, const CreateTestScreen(), state: s);
      expect(find.text('Latin'), findsOneWidget);
      expect(find.text('Physics'), findsOneWidget);
      expect(find.text('Mixed'), findsWidgets);
      expect(find.text('Biology'), findsNothing);
    });

    testWidgets('Library: change a document\'s subject', (tester) async {
      final s = _fresh(subjects: ['Latin', 'Physics']);
      s.addDoc(
        title: 'Declensions',
        subject: 'Physics',
        pages: 2,
        kind: DocKind.pdf,
        summary: '',
        topics: const [],
      );
      await pumpApp(tester, const MyLibraryScreen(), state: s);
      await tester.longPress(find.text('Declensions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change subject'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Latin'));
      await tester.pumpAndSettle();
      expect(s.docs.single.subject, 'Latin');
      await _settle(tester);
    });

    testWidgets('Profile links to My subjects', (tester) async {
      final s = _fresh(subjects: ['Latin', 'Physics']);
      await pumpApp(tester, const ProfileAndSettingsScreen(), state: s);
      await tester.scrollUntilVisible(
        find.text('My subjects'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('My subjects'), findsOneWidget);
      await tester.tap(find.text('My subjects'));
      await tester.pumpAndSettle();
      expect(find.byType(SubjectsScreen), findsOneWidget);
    });
  });
}
