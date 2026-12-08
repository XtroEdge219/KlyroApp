import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/navigation/tab_nav.dart';
import 'package:studybuddy/core/services/lesson_generator.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/teacher/teacher_analytics.dart';
import 'package:studybuddy/screens/teacher/teacher_lessons.dart';

import 'test_helpers.dart';

/// Lets queued toast timers (2.2 s) finish so no timer is left pending.
Future<void> drainToast(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 3));

/// A small exam where "Diffraction" is always answered wrongly and
/// "Reflection" always correctly.
AppState weakTopicState() {
  final s = AppState(seed: false);
  final cls = s.addClass(
    name: 'Physics 101',
    subject: 'Physics',
    section: 'Section A',
    room: 'Room 1',
    schedule: 'Mon 09:00',
  );
  final qs = [
    for (var i = 0; i < 4; i++)
      ExamQuestion(
        id: 'q$i',
        topic: i < 2 ? 'Diffraction' : 'Reflection',
        text: 'Question $i',
        options: const ['A', 'B', 'C', 'D'],
        correct: 0,
      ),
  ];
  s.addExam(
    Exam(
      id: 'ex1',
      title: 'Optics check',
      classId: cls.id,
      subject: 'Physics',
      questions: qs,
      status: ExamStatus.grading,
      createdAt: DateTime.now(),
      submissions: const [
        Submission(id: 'a', studentName: 'Ana Ruiz', answers: [1, 1, 0, 0]),
        Submission(id: 'b', studentName: 'Ben Cole', answers: [2, 1, 0, 1]),
        Submission(id: 'c', studentName: 'Cy Park', answers: [0, 1, 0, 0]),
      ],
    ),
  );
  return s;
}

void main() {
  group('LessonGenerator', () {
    test('section minutes always sum to the duration', () {
      for (final style in LessonStyle.values) {
        for (
          var d = LessonGenerator.minMinutes;
          d <= LessonGenerator.maxMinutes;
          d += 5
        ) {
          for (final topic in [
            'Standing waves',
            'Quadratic equations',
            'Mitosis',
            'Recursion in Python',
            'The French Revolution',
          ]) {
            final plan = LessonGenerator.generate(
              id: 'x',
              topic: topic,
              subject: 'Other',
              grade: 'Grade 9',
              durationMinutes: d,
              style: style,
            );
            final sum = plan.sections.fold<int>(0, (a, s) => a + s.minutes);
            expect(sum, d, reason: '$topic / $style / $d');
            expect(plan.sections.length, 5);
            expect(plan.sections.every((s) => s.minutes >= 3), isTrue);
            expect(plan.sections.first.title, 'Hook');
            expect(plan.sections.last.title, 'Exit ticket');
            expect(plan.objectives.length, greaterThanOrEqualTo(3));
          }
        }
      }
    });

    test('is topic aware, style aware and deterministic', () {
      LessonPlan make(String topic, LessonStyle st, {int variant = 0}) =>
          LessonGenerator.generate(
            id: 'x',
            topic: topic,
            subject: 'Other',
            grade: 'Grade 10',
            durationMinutes: 45,
            style: st,
            variant: variant,
            createdAt: DateTime(2026, 1, 1),
          );
      final a = make('Newton laws of motion', LessonStyle.lecture);
      final b = make('Newton laws of motion', LessonStyle.lecture);
      expect(
        a.sections.map((s) => s.body).toList(),
        b.sections.map((s) => s.body).toList(),
      );
      expect(a.sections[1].body, contains('Newton laws of motion'));
      expect(a.sections[4].body, contains('Newton laws of motion'));
      expect(a.objectives.first, contains('units'));
      expect(
        make('Mitosis', LessonStyle.lecture).sections[1].body,
        contains('diagram'),
      );
      expect(
        make('Python loops', LessonStyle.lecture).sections[2].body,
        anyOf(contains('program'), contains('snippets'), contains('Pair')),
      );
      expect(
        make('Algebra', LessonStyle.lecture).objectives.first,
        contains('notation'),
      );
      expect(
        make('Poetry', LessonStyle.handsOn).sections[3].title,
        'Hands-on activity',
      );
      expect(
        LessonGenerator.styleOf(make('Poetry', LessonStyle.inquiry)),
        LessonStyle.inquiry,
      );
    });

    test('regenerate changes wording, keeps timing and objectives', () {
      var plan = LessonGenerator.generate(
        id: 'x',
        topic: 'Cell division',
        subject: 'Biology',
        grade: 'Grade 9',
        durationMinutes: 55,
        style: LessonStyle.inquiry,
        notes: 'link to lab\n- bring microscopes',
      );
      expect(plan.objectives.length, 5);
      expect(plan.objectives.last, 'Bring microscopes.');
      for (var i = 0; i < 4; i++) {
        final next = LessonGenerator.regenerate(plan);
        expect(
          next.sections.map((s) => s.body).toList(),
          isNot(plan.sections.map((s) => s.body).toList()),
        );
        expect(
          next.sections.map((s) => s.minutes).toList(),
          plan.sections.map((s) => s.minutes).toList(),
        );
        expect(next.objectives, plan.objectives);
        expect(next.id, plan.id);
        plan = next;
      }
    });
  });

  group('Lessons tab', () {
    testWidgets('lists lessons and deletes by swipe with confirmation', (
      tester,
    ) async {
      final s = await pumpApp(
        tester,
        const LessonsScreen(),
        role: UserRole.teacher,
      );
      expect(find.text('Introduction to Standing Waves'), findsOneWidget);
      expect(find.text('Physics · Grade 11 · 50 min'), findsOneWidget);
      expect(find.textContaining('Physics 101 · Section A'), findsOneWidget);

      await tester.drag(find.byType(Dismissible), const Offset(-400, 0));
      await tester.pumpAndSettle();
      expect(find.text('Delete this lesson plan?'), findsOneWidget);

      // Cancel keeps it.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(s.lessons.length, 1);
      expect(find.text('Introduction to Standing Waves'), findsOneWidget);

      await tester.drag(find.byType(Dismissible), const Offset(-400, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(s.lessons, isEmpty);
      expect(find.text('No lesson plans yet'), findsOneWidget);
      await drainToast(tester);
    });

    testWidgets('long press offers delete', (tester) async {
      final s = await pumpApp(
        tester,
        const LessonsScreen(),
        role: UserRole.teacher,
      );
      await tester.longPress(find.text('Introduction to Standing Waves'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(s.lessons, isEmpty);
      await drainToast(tester);
    });

    testWidgets('empty state CTA opens the create form', (tester) async {
      await pumpApp(
        tester,
        const LessonsScreen(),
        role: UserRole.teacher,
        state: AppState(seed: false),
      );
      expect(find.text('No lesson plans yet'), findsOneWidget);
      await tester.tap(find.text('Create lesson plan'));
      await tester.pumpAndSettle();
      expect(find.text('New lesson plan'), findsOneWidget);
      expect(find.text('Generate plan'), findsOneWidget);
    });

    testWidgets('plus button opens the create form', (tester) async {
      await pumpApp(tester, const LessonsScreen(), role: UserRole.teacher);
      await tester.tap(find.byIcon(CupertinoIcons.add));
      await tester.pumpAndSettle();
      expect(find.text('Generate plan'), findsOneWidget);
    });
  });

  group('Create and generated lesson', () {
    testWidgets('the topic hint follows the chosen subject', (tester) async {
      await pumpApp(
        tester,
        const CreateLessonPlanScreen(),
        role: UserRole.teacher,
      );
      expect(find.text('e.g. Standing waves on a string'), findsOneWidget);
      await tester.tap(find.text('Mathematics'));
      await tester.pump();
      expect(find.text('e.g. Solving quadratic equations'), findsOneWidget);
      expect(find.text('e.g. Standing waves on a string'), findsNothing);
      await tester.tap(find.text('Other'));
      await tester.pump();
      expect(find.text('What will this lesson cover?'), findsOneWidget);
    });

    testWidgets('validates, generates, saves and shows the plan', (
      tester,
    ) async {
      final s = await pumpApp(
        tester,
        const CreateLessonPlanScreen(classId: 'c1'),
        role: UserRole.teacher,
      );
      final before = s.lessons.length;

      await tester.tap(find.text('Generate plan'));
      await tester.pump();
      expect(find.text('Enter a topic for the lesson.'), findsOneWidget);
      expect(s.lessons.length, before);

      await tester.enterText(
        find.byType(CupertinoTextField).first,
        'Interference of waves',
      );
      await tester.ensureVisible(find.text('Hands-on'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hands-on'));
      await tester.pump(const Duration(milliseconds: 400));
      // Stepper: 50 -> 55.
      await tester.ensureVisible(find.byIcon(CupertinoIcons.plus));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(CupertinoIcons.plus));
      await tester.pump();
      expect(find.text('55 min'), findsOneWidget);

      await tester.tap(find.text('Generate plan'));
      await tester.pump(const Duration(milliseconds: 300));
      // Generating state: nothing saved yet.
      expect(find.text('Building your timeline…'), findsOneWidget);
      expect(s.lessons.length, before);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(s.lessons.length, before + 1);
      final plan = s.lessons.first;
      expect(plan.title, 'Interference of waves');
      expect(plan.subject, 'Physics');
      expect(plan.classId, 'c1');
      expect(plan.durationMinutes, 55);
      expect(plan.sections.fold<int>(0, (a, e) => a + e.minutes), 55);
      expect(plan.sections[3].title, 'Hands-on activity');

      // Landed on the generated plan.
      expect(find.text('Interference of waves'), findsOneWidget);
      expect(find.text('Timeline · 55 min'), findsOneWidget);
      expect(find.text('Hook'), findsOneWidget);
    });

    testWidgets('prefills topic and class, and supports Other subject', (
      tester,
    ) async {
      await pumpApp(
        tester,
        const CreateLessonPlanScreen(
          initialTopic: 'Diffraction',
          classId: 'c2',
        ),
        role: UserRole.teacher,
      );
      expect(
        find.widgetWithText(CupertinoTextField, 'Diffraction'),
        findsOneWidget,
      );
      expect(find.text('Physics 101 · Section B'), findsOneWidget);
      await tester.tap(find.text('Other'));
      await tester.pump();
      await tester.tap(find.text('Generate plan'));
      await tester.pump();
      expect(find.text('Enter the subject name.'), findsOneWidget);
    });

    testWidgets('copy, regenerate, create exam and delete', (tester) async {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          calls.add(call);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      final s = await pumpApp(
        tester,
        const GeneratedLessonScreen(lessonId: 'l1'),
        role: UserRole.teacher,
      );
      expect(find.text('Introduction to Standing Waves'), findsOneWidget);
      expect(find.text('Timeline · 50 min'), findsOneWidget);
      expect(find.text('Direct instruction'), findsOneWidget);

      Future<void> reveal(String text) async {
        await tester.scrollUntilVisible(
          find.text(text),
          200,
          scrollable: find.byType(Scrollable).first,
        );
      }

      await reveal('Copy plan');
      await tester.tap(find.text('Copy plan'));
      await tester.pump();
      final set = calls.lastWhere((c) => c.method == 'Clipboard.setData');
      final copied = (set.arguments as Map)['text'] as String;
      expect(copied, contains('Introduction to Standing Waves'));
      expect(copied, contains('Objectives'));
      expect(copied, contains('Exit ticket (10 min'));
      expect(find.text('Lesson plan copied'), findsOneWidget);
      await drainToast(tester);

      // Regenerate (confirm) updates the stored plan.
      final oldBodies = s.lessons.first.sections.map((e) => e.body).toList();
      await reveal('Regenerate');
      await tester.tap(find.text('Regenerate'));
      await tester.pumpAndSettle();
      expect(find.text('Regenerate this plan?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(s.lessons.first.sections.map((e) => e.body).toList(), oldBodies);
      await tester.tap(find.text('Regenerate'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Regenerate').last);
      await tester.pumpAndSettle();
      expect(
        s.lessons.first.sections.map((e) => e.body).toList(),
        isNot(oldBodies),
      );
      expect(
        s.lessons.first.sections.fold<int>(0, (a, e) => a + e.minutes),
        50,
      );
      await drainToast(tester);

      // Create exam opens the assessment setup for the lesson's class.
      await reveal('Create exam from this lesson');
      await tester.tap(find.text('Create exam from this lesson'));
      await tester.pumpAndSettle();
      expect(find.text('Lesson plan'), findsNothing);
      Navigator.of(tester.element(find.byType(CupertinoPageScaffold).last))
          .pop();
      await tester.pumpAndSettle();

      // Delete (confirm) removes it and leaves the screen.
      await reveal('Delete lesson');
      await tester.tap(find.text('Delete lesson'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(s.lessons, isEmpty);
      await drainToast(tester);
    });

    testWidgets('missing lesson shows a message', (tester) async {
      await pumpApp(
        tester,
        const GeneratedLessonScreen(lessonId: 'nope'),
        role: UserRole.teacher,
      );
      expect(find.text('Lesson plan not found'), findsOneWidget);
    });
  });

  group('Reports tab', () {
    testWidgets('numbers match the seeded exam', (tester) async {
      final s = await pumpApp(
        tester,
        const TeacherAnalyticsReportsScreen(),
        role: UserRole.teacher,
      );
      final e = s.examById('e1')!;

      // Independent computation.
      final pcts = <double>[];
      final byName = <String, double>{};
      final buckets = [0, 0, 0, 0];
      final topicRight = <String, int>{};
      final topicTotal = <String, int>{};
      for (final sub in e.submissions) {
        var score = 0;
        for (var i = 0; i < e.questions.length; i++) {
          final q = e.questions[i];
          final ok = sub.overrides[i] ?? (sub.answers[i] == q.correct);
          if (ok) score += q.marks;
          topicTotal[q.topic] = (topicTotal[q.topic] ?? 0) + 1;
          if (ok) topicRight[q.topic] = (topicRight[q.topic] ?? 0) + 1;
        }
        final pct = score * 100 / e.totalMarks;
        pcts.add(pct);
        byName[sub.studentName] = pct;
        buckets[pct < 40
            ? 0
            : pct < 60
            ? 1
            : pct < 80
            ? 2
            : 3]++;
      }
      final avg = (pcts.reduce((a, b) => a + b) / pcts.length).round();
      final pass = (pcts.where((p) => p >= 50).length * 100 / pcts.length)
          .round();
      final topName =
          (byName.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
              .first;

      final d = ReportData.compute([e]);
      expect(d.papers, pcts.length);
      expect(d.average, avg);
      expect(d.passRate, pass);
      expect(d.buckets, buckets);
      expect(d.top!.percent, topName.value.round());
      expect(d.top!.average, topName.value);
      for (final t in d.topics) {
        expect(t.attempts, topicTotal[t.topic]);
        expect(t.correct, topicRight[t.topic]);
      }

      expect(find.text('Reports'), findsWidgets);
      expect(find.text('$avg%'), findsWidgets);
      expect(find.text('$pass%'), findsWidgets);
      expect(find.text('${pcts.length}'), findsWidgets);
      expect(find.text(d.top!.name), findsWidgets);
      expect(find.text('Class average'), findsOneWidget);
      expect(find.text('Score distribution'), findsOneWidget);
      for (var i = 0; i < 4; i++) {
        expect(find.text('${buckets[i]}'), findsWidgets);
      }
      expect(find.text('Topic mastery'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.textContaining('Computed on this device'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('Computed on this device'), findsOneWidget);
    });

    testWidgets('class filter narrows to graded exams of that class', (
      tester,
    ) async {
      await pumpApp(
        tester,
        const TeacherAnalyticsReportsScreen(),
        role: UserRole.teacher,
      );
      // c2 has only an ungraded draft exam.
      await tester.ensureVisible(find.text('Physics 101 · Section B'));
      await tester.tap(find.text('Physics 101 · Section B'));
      await tester.pumpAndSettle();
      expect(find.text('No graded papers here'), findsOneWidget);
      await tester.ensureVisible(find.text('Physics 101 · Section A'));
      await tester.tap(find.text('Physics 101 · Section A'));
      await tester.pumpAndSettle();
      expect(find.text('Class average'), findsOneWidget);
      await tester.ensureVisible(find.text('All classes'));
      await tester.tap(find.text('All classes'));
      await tester.pumpAndSettle();
      expect(find.text('Class average'), findsOneWidget);
    });

    testWidgets('empty state sends the teacher to the Exams tab', (
      tester,
    ) async {
      var target = -1;
      final s = AppState(seed: false);
      await pumpApp(
        tester,
        Builder(
          builder: (context) => TabNav(
            currentIndex: 4,
            goTo: (i) => target = i,
            child: const TeacherAnalyticsReportsScreen(),
          ),
        ),
        role: UserRole.teacher,
        state: s,
      );
      expect(find.text('No graded exams yet'), findsOneWidget);
      await tester.tap(find.text('Go to Exams'));
      await tester.pump();
      expect(target, 3);
    });

    testWidgets('weak topic is flagged and opens a prefilled remedial lesson', (
      tester,
    ) async {
      final s = weakTopicState();
      final d = ReportData.compute(s.exams);
      expect(d.topics.first.topic, 'Diffraction');
      expect(d.topics.first.percent, 17); // 1 of 6 answers correct
      expect(d.topics.first.weak, isTrue);
      expect(d.topics.last.weak, isFalse);

      await pumpApp(
        tester,
        const TeacherAnalyticsReportsScreen(),
        role: UserRole.teacher,
        state: s,
      );
      await tester.scrollUntilVisible(
        find.text('Create remedial lesson'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Weak topic'), findsOneWidget);
      expect(find.text('Create remedial lesson'), findsOneWidget);
      await tester.tap(find.text('Create remedial lesson'));
      await tester.pumpAndSettle();

      expect(find.text('New lesson plan'), findsOneWidget);
      expect(
        find.widgetWithText(CupertinoTextField, 'Diffraction'),
        findsOneWidget,
      );
      // Class carried over from the graded exam.
      expect(find.text('Physics 101 · Section A'), findsOneWidget);
    });

    testWidgets('exports a plain-text report to the clipboard', (tester) async {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          calls.add(call);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await pumpApp(
        tester,
        const TeacherAnalyticsReportsScreen(),
        role: UserRole.teacher,
        state: weakTopicState(),
      );
      await tester.tap(find.byIcon(CupertinoIcons.share));
      await tester.pump();
      final text =
          (calls.lastWhere((c) => c.method == 'Clipboard.setData').arguments
                  as Map)['text']
              as String;
      expect(text, contains('StudyBuddy report'));
      expect(text, contains('Diffraction: 17% (1/6) - weak'));
      expect(text, contains('Needs attention'));
      expect(find.text('Report copied to clipboard'), findsOneWidget);
      await drainToast(tester);
    });
  });

  group('Small screen (320x568)', () {
    const small = Size(320, 568);

    testWidgets('lessons list', (tester) async {
      await pumpApp(
        tester,
        const LessonsScreen(),
        role: UserRole.teacher,
        size: small,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('lessons empty state', (tester) async {
      await pumpApp(
        tester,
        const LessonsScreen(),
        role: UserRole.teacher,
        size: small,
        state: AppState(seed: false),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('create form incl. other subject and errors', (tester) async {
      await pumpApp(
        tester,
        const CreateLessonPlanScreen(
          classId: 'c1',
          initialTopic: 'Diffraction',
        ),
        role: UserRole.teacher,
        size: small,
      );
      await tester.tap(find.text('Other'));
      await tester.pump();
      await tester.tap(find.text('Generate plan'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('generated lesson', (tester) async {
      await pumpApp(
        tester,
        const GeneratedLessonScreen(lessonId: 'l1'),
        role: UserRole.teacher,
        size: small,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('reports (seeded and weak topics)', (tester) async {
      await pumpApp(
        tester,
        const TeacherAnalyticsReportsScreen(),
        role: UserRole.teacher,
        size: small,
      );
      await scrollThrough(tester);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await pumpApp(
        tester,
        const TeacherAnalyticsReportsScreen(),
        role: UserRole.teacher,
        size: small,
        state: weakTopicState(),
      );
      await scrollThrough(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('reports empty', (tester) async {
      await pumpApp(
        tester,
        const TeacherAnalyticsReportsScreen(),
        role: UserRole.teacher,
        size: small,
        state: AppState(seed: false),
      );
      expect(tester.takeException(), isNull);
    });
  });
}

/// Scrolls a lazily built page to the bottom so every item gets laid out.
Future<void> scrollThrough(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -350));
    await tester.pump(const Duration(milliseconds: 100));
  }
}
