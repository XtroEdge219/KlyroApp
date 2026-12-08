import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/services/classroom/class_roster.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/teacher/teacher_home_and_classes.dart';
import 'package:studybuddy/screens/teacher/teacher_lesson_and_assessment.dart';
import 'package:studybuddy/screens/teacher/teacher_lessons.dart';

import 'test_helpers.dart';

/// Scrolls the main list by [dy] pixels (negative = down the page).
Future<void> _scroll(WidgetTester tester, double dy) async {
  await tester.drag(find.byType(CustomScrollView).first, Offset(0, dy));
  await tester.pump(const Duration(milliseconds: 300));
}

/// Walks the whole page top to bottom so every lazily built row is laid out.
Future<void> _walkPage(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await _scroll(tester, -350);
  }
  for (var i = 0; i < 8; i++) {
    await _scroll(tester, 350);
  }
}

/// Scrolls [finder] into view inside the open sheet, then taps it.
Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
}

void main() {
  group('TeacherHomeScreen', () {
    testWidgets('renders seeded data at 390 wide', (tester) async {
      final state = await pumpApp(
        tester,
        const TeacherHomeScreen(),
        role: UserRole.teacher,
      );

      expect(
        find.textContaining(
          RegExp(r'^Good (morning|afternoon|evening), Marcus$'),
        ),
        findsWidgets,
      );
      expect(find.text('Awaiting review'), findsOneWidget);
      expect(find.text('Midterm 1: Acoustics & Waves'), findsOneWidget);
      expect(find.textContaining('papers need review'), findsOneWidget);
      // Stat tiles come from state.
      expect(find.text('${state.classes.length}'), findsWidgets);
      expect(find.text('${state.totalStudents}'), findsOneWidget);
      expect(state.totalStudents, 18);

      await _scroll(tester, -500);
      expect(find.text('Physics 101 · Section A'), findsOneWidget);
      expect(find.text('Advanced Mechanics · Honors'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders at 320 wide without overflow', (tester) async {
      await pumpApp(
        tester,
        const TeacherHomeScreen(),
        role: UserRole.teacher,
        size: const Size(320, 568),
      );
      await _walkPage(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('bell sheet lists notifications and marks them read', (
      tester,
    ) async {
      final state = await pumpApp(
        tester,
        const TeacherHomeScreen(),
        role: UserRole.teacher,
      );
      expect(state.unreadCount, 2);

      await tester.tap(find.byIcon(CupertinoIcons.bell));
      await tester.pumpAndSettle();
      expect(find.text('Notifications'), findsOneWidget);
      expect(find.text('Papers scanned'), findsOneWidget);

      await tester.tap(find.text('Mark all as read'));
      await tester.pumpAndSettle();
      expect(state.unreadCount, 0);

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Papers scanned'), findsNothing);
    });

    testWidgets('notification sheet fits a small screen', (tester) async {
      await pumpApp(
        tester,
        const TeacherHomeScreen(),
        role: UserRole.teacher,
        size: const Size(320, 568),
      );
      await tester.tap(find.byIcon(CupertinoIcons.bell));
      await tester.pumpAndSettle();
      expect(find.text('Mark all as read'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('hero actions and links navigate', (tester) async {
      await pumpApp(tester, const TeacherHomeScreen(), role: UserRole.teacher);
      await tester.tap(find.text('New lesson'));
      await tester.pumpAndSettle();
      expect(find.byType(CreateLessonPlanScreen), findsOneWidget);
    });

    testWidgets('create exam hero action opens the generator', (tester) async {
      await pumpApp(tester, const TeacherHomeScreen(), role: UserRole.teacher);
      await tester.tap(find.text('Create exam'));
      await tester.pumpAndSettle();
      expect(find.byType(AssessmentGeneratorSetupScreen), findsOneWidget);
    });

    testWidgets('class row opens the matching class', (tester) async {
      await pumpApp(tester, const TeacherHomeScreen(), role: UserRole.teacher);
      // Which classes are "today" depends on the weekday, so scroll to the row
      // instead of assuming where it lands.
      await tester.scrollUntilVisible(
        find.text('Physics 101 · Section B'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(find.text('Physics 101 · Section B'));
      await tester.pumpAndSettle();
      expect(find.byType(ClassDetailScreen), findsOneWidget);
      expect(find.text('Room 206'), findsOneWidget);
    });

    testWidgets('profile avatar opens the profile page', (tester) async {
      await pumpApp(tester, const TeacherHomeScreen(), role: UserRole.teacher);
      await tester.tap(find.byType(AppAvatar).first);
      await tester.pumpAndSettle();
      expect(find.byType(TeacherProfileScreen), findsOneWidget);
    });

    testWidgets('empty state when there are no classes', (tester) async {
      final state = await pumpApp(
        tester,
        const TeacherHomeScreen(),
        role: UserRole.teacher,
      );
      for (final c in state.classes.map((c) => c.id).toList()) {
        state.removeClass(c);
      }
      await tester.pump();
      await _scroll(tester, -600);
      expect(find.text('No classes yet'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('ClassesListScreen', () {
    testWidgets('lists every class with counts', (tester) async {
      await pumpApp(tester, const ClassesListScreen(), role: UserRole.teacher);
      expect(find.text('Physics 101 · Section A'), findsOneWidget);
      expect(find.text('Physics 101 · Section B'), findsOneWidget);
      expect(find.text('Advanced Mechanics · Honors'), findsOneWidget);
      expect(find.text('8 students'), findsOneWidget);
      expect(find.text('6 students'), findsOneWidget);
      expect(find.text('4 students'), findsOneWidget);
    });

    testWidgets('small screen: list and create sheet do not overflow', (
      tester,
    ) async {
      await pumpApp(
        tester,
        const ClassesListScreen(),
        role: UserRole.teacher,
        size: const Size(320, 568),
      );
      await _walkPage(tester);
      await tester.tap(find.byIcon(CupertinoIcons.add));
      await tester.pumpAndSettle();
      expect(find.text('New class'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('create class validates and then creates end to end', (
      tester,
    ) async {
      final state = await pumpApp(
        tester,
        const ClassesListScreen(),
        role: UserRole.teacher,
      );
      expect(state.classes.length, 3);

      await tester.tap(find.byIcon(CupertinoIcons.add));
      await tester.pumpAndSettle();

      // Empty submit shows validation messages and creates nothing.
      await _tapVisible(tester, find.text('Create class'));
      await tester.pumpAndSettle();
      expect(
        find.text('Enter a class name (at least 2 characters).'),
        findsOneWidget,
      );
      expect(find.text('Choose or enter a subject.'), findsOneWidget);
      expect(find.text('Pick at least one day.'), findsOneWidget);
      expect(state.classes.length, 3);

      // Bad time.
      final fields = find.byType(CupertinoTextField);
      await tester.enterText(fields.at(4), '25:99');
      await _tapVisible(tester, find.text('Create class'));
      await tester.pumpAndSettle();
      expect(find.text('Use 24-hour time, for example 09:00.'), findsOneWidget);

      // Duplicate name + section is rejected.
      await tester.enterText(fields.at(0), 'Physics 101');
      await tester.enterText(fields.at(2), 'Section A');
      await _tapVisible(tester, find.text('Create class'));
      await tester.pumpAndSettle();
      expect(
        find.text('You already have this class and section.'),
        findsOneWidget,
      );

      // Valid form.
      await tester.enterText(fields.at(0), 'Chemistry 11');
      await _tapVisible(tester, find.text('Chemistry'));
      await tester.pump();
      await tester.enterText(fields.at(2), 'Section C');
      await tester.enterText(fields.at(3), 'Lab 5');
      await tester.enterText(fields.at(4), '8:30');
      await _tapVisible(tester, find.text('Mon'));
      await _tapVisible(tester, find.text('Wed'));
      await tester.pump();
      await _tapVisible(tester, find.text('Create class'));
      await tester.pumpAndSettle();

      expect(state.classes.length, 4);
      final created = state.classes.last;
      expect(created.name, 'Chemistry 11');
      expect(created.subject, 'Chemistry');
      expect(created.section, 'Section C');
      expect(created.room, 'Lab 5');
      expect(created.schedule, 'Mon · Wed  08:30');

      // The new class is opened and shows its own data.
      expect(find.byType(ClassDetailScreen), findsOneWidget);
      expect(find.text('Lab 5'), findsOneWidget);
      expect(find.text('No students yet'), findsOneWidget);
      expect(find.text('Section C'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3)); // toast timer
    });

    testWidgets('tapping a class opens that class, not another', (
      tester,
    ) async {
      await pumpApp(tester, const ClassesListScreen(), role: UserRole.teacher);
      await tester.tap(find.text('Advanced Mechanics · Honors'));
      await tester.pumpAndSettle();
      expect(find.byType(ClassDetailScreen), findsOneWidget);
      expect(find.text('Lab 2'), findsOneWidget);
      expect(find.text('Isabella Moretti'), findsOneWidget);
      expect(find.text('Jane Doe'), findsNothing);
    });

    testWidgets('long press delete asks for confirmation', (tester) async {
      final state = await pumpApp(
        tester,
        const ClassesListScreen(),
        role: UserRole.teacher,
      );

      await tester.longPress(find.text('Physics 101 · Section A'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete class'));
      await tester.pumpAndSettle();
      expect(find.text('Delete Physics 101 · Section A?'), findsOneWidget);

      // Cancel keeps the class.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(state.classes.length, 3);

      await tester.longPress(find.text('Physics 101 · Section A'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete class'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(state.classes.length, 2);
      expect(state.classById('c1'), isNull);
      expect(find.text('Physics 101 · Section A'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('swipe to delete confirms first', (tester) async {
      final state = await pumpApp(
        tester,
        const ClassesListScreen(),
        role: UserRole.teacher,
      );

      await tester.drag(
        find.text('Advanced Mechanics · Honors'),
        const Offset(-400, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('Delete Advanced Mechanics · Honors?'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(state.classes.length, 2);
      expect(state.classById('c3'), isNull);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('empty state offers to create a class', (tester) async {
      final state = await pumpApp(
        tester,
        const ClassesListScreen(),
        role: UserRole.teacher,
      );
      for (final id in state.classes.map((c) => c.id).toList()) {
        state.removeClass(id);
      }
      await tester.pump();
      expect(find.text('No classes yet'), findsOneWidget);
      await tester.tap(find.text('Create class'));
      await tester.pumpAndSettle();
      expect(find.text('New class'), findsOneWidget);
    });
  });

  group('ClassDetailScreen', () {
    testWidgets('shows the requested class', (tester) async {
      await pumpApp(
        tester,
        const ClassDetailScreen(classId: 'c2'),
        role: UserRole.teacher,
        size: const Size(390, 1500),
      );
      expect(find.text('Physics 101'), findsWidgets);
      expect(find.text('Section B'), findsOneWidget);
      expect(find.text('Room 206'), findsOneWidget);
      expect(find.text('Tue · Thu  11:00'), findsOneWidget);
      expect(find.text('Hannah Brooks'), findsOneWidget);
      expect(find.text('Jane Doe'), findsNothing);
      expect(find.text('Students (6)'), findsOneWidget);
      // Exam for this class only.
      expect(find.text('Kinematics Quiz'), findsOneWidget);
      expect(find.text('Midterm 1: Acoustics & Waves'), findsNothing);
      // Nothing graded in this class: no invented marks or attendance.
      expect(find.text('No marks'), findsNWidgets(6));
      expect(find.text('No marks yet'), findsNWidgets(6));
      expect(find.textContaining('Attendance'), findsNothing);
      expect(find.text('—'), findsOneWidget); // class average
    });

    testWidgets('marks come from the graded papers', (tester) async {
      final state = await pumpApp(
        tester,
        const ClassDetailScreen(classId: 'c1'),
        role: UserRole.teacher,
        size: const Size(390, 2000),
      );
      final roster = ClassRoster.build(state.classById('c1')!, state.exams);
      expect(roster.every((s) => s.results.length == 1), isTrue);
      for (final s in roster) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('student-${s.id}')),
            matching: find.text('${s.average}%'),
          ),
          findsOneWidget,
          reason: s.name,
        );
      }
      expect(find.text('1 paper graded'), findsNWidgets(8));
      final avg = ClassRoster.paperAverage(state.exams, classId: 'c1');
      expect(find.text('$avg%'), findsWidgets);
    });

    testWidgets('sorts by name and grade and filters by search', (
      tester,
    ) async {
      final state = await pumpApp(
        tester,
        const ClassDetailScreen(classId: 'c1'),
        role: UserRole.teacher,
        size: const Size(390, 2000),
      );

      double y(String name) => tester.getTopLeft(find.text(name)).dy;

      // Name order (A-Z).
      expect(y('Alex Smith') < y('Claire Vance'), isTrue);
      expect(y('Claire Vance') < y('Jane Doe'), isTrue);
      expect(y('Jane Doe') < y('Sofia Rossi'), isTrue);

      // Grade order: highest real mark first.
      final byMark = ClassRoster.build(state.classById('c1')!, state.exams)
        ..sort((a, b) {
          final c = b.average!.compareTo(a.average!);
          return c != 0 ? c : a.name.compareTo(b.name);
        });
      await tester.tap(find.text('Grade'));
      await tester.pumpAndSettle();
      for (var i = 1; i < byMark.length; i++) {
        expect(y(byMark[i - 1].name) < y(byMark[i].name), isTrue);
      }

      // Search.
      await tester.enterText(find.byType(CupertinoTextField), 'priya');
      await tester.pump();
      expect(find.text('Priya Nair'), findsOneWidget);
      expect(find.text('Jane Doe'), findsNothing);

      await tester.enterText(find.byType(CupertinoTextField), 'zzz');
      await tester.pump();
      expect(find.text('No students match “zzz”.'), findsOneWidget);
    });

    testWidgets('student row opens a details sheet with real results', (
      tester,
    ) async {
      final state = await pumpApp(
        tester,
        const ClassDetailScreen(classId: 'c1'),
        role: UserRole.teacher,
        size: const Size(390, 2000),
      );
      final top = (ClassRoster.build(
        state.classById('c1')!,
        state.exams,
      )..sort((a, b) => b.average!.compareTo(a.average!))).first;
      await tester.tap(find.text(top.name));
      await tester.pumpAndSettle();
      expect(find.text('Class rank'), findsOneWidget);
      expect(find.text('1 of 8'), findsOneWidget);
      expect(find.text('Papers graded'), findsOneWidget);
      expect(find.text('RESULTS'), findsOneWidget);
      expect(find.text('Midterm 1: Acoustics & Waves'), findsWidgets);
      expect(find.text('Attendance'), findsNothing);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Class rank'), findsNothing);
    });

    testWidgets('a student without papers is unranked', (tester) async {
      await pumpApp(
        tester,
        const ClassDetailScreen(classId: 'c2'),
        role: UserRole.teacher,
        size: const Size(390, 1500),
      );
      await tester.tap(find.text('Yuki Tanaka'));
      await tester.pumpAndSettle();
      expect(find.text('Unranked'), findsOneWidget);
      expect(find.text('Not graded'), findsOneWidget);
      expect(find.text('No graded papers yet'), findsOneWidget);
    });

    testWidgets('add student validates and updates the roster', (tester) async {
      final state = await pumpApp(
        tester,
        const ClassDetailScreen(classId: 'c2'),
        role: UserRole.teacher,
        size: const Size(390, 1500),
      );
      expect(state.classById('c2')!.students.length, 6);

      await tester.tap(find.text('Add student'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add to class'));
      await tester.pumpAndSettle();
      expect(find.text('Enter the student’s full name.'), findsOneWidget);

      await tester.enterText(
        find.byType(CupertinoTextField).last,
        'hannah brooks',
      );
      await tester.tap(find.text('Add to class'));
      await tester.pumpAndSettle();
      expect(
        find.text('hannah brooks is already in this class.'),
        findsOneWidget,
      );
      expect(state.classById('c2')!.students.length, 6);

      await tester.enterText(
        find.byType(CupertinoTextField).last,
        'Maya Patel',
      );
      await tester.tap(find.text('Add to class'));
      await tester.pumpAndSettle();

      expect(state.classById('c2')!.students.length, 7);
      expect(find.text('Students (7)'), findsOneWidget);
      expect(find.text('Maya Patel'), findsOneWidget);
      // Untouched classes are unchanged.
      expect(state.classById('c1')!.students.length, 8);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('actions open the lesson and exam creators', (tester) async {
      await pumpApp(
        tester,
        const ClassDetailScreen(classId: 'c1'),
        role: UserRole.teacher,
        size: const Size(390, 1500),
      );
      await tester.tap(find.text('Plan lesson'));
      await tester.pumpAndSettle();
      expect(find.byType(CreateLessonPlanScreen), findsOneWidget);
      final screen = tester.widget<CreateLessonPlanScreen>(
        find.byType(CreateLessonPlanScreen),
      );
      expect(screen.classId, 'c1');
    });

    testWidgets('new exam action passes the class', (tester) async {
      await pumpApp(
        tester,
        const ClassDetailScreen(classId: 'c1'),
        role: UserRole.teacher,
        size: const Size(390, 1500),
      );
      await tester.tap(find.text('New exam'));
      await tester.pumpAndSettle();
      final screen = tester.widget<AssessmentGeneratorSetupScreen>(
        find.byType(AssessmentGeneratorSetupScreen),
      );
      expect(screen.classId, 'c1');
    });

    testWidgets('delete class from the detail screen', (tester) async {
      final state = await pumpApp(
        tester,
        const ClassesListScreen(),
        role: UserRole.teacher,
      );
      await tester.tap(find.text('Advanced Mechanics · Honors'));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(CupertinoIcons.ellipsis_circle));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete class'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      expect(state.classById('c3'), isNull);
      expect(state.classes.length, 2);
      expect(find.byType(ClassDetailScreen), findsNothing);
      expect(find.byType(ClassesListScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('small screen does not overflow', (tester) async {
      await pumpApp(
        tester,
        const ClassDetailScreen(classId: 'c1'),
        role: UserRole.teacher,
        size: const Size(320, 568),
      );
      await _walkPage(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('missing class shows a friendly message', (tester) async {
      await pumpApp(
        tester,
        const ClassDetailScreen(classId: 'nope'),
        role: UserRole.teacher,
      );
      expect(find.text('Class not found'), findsOneWidget);
    });
  });

  group('TeacherProfileScreen', () {
    testWidgets('renders at 320 without overflow', (tester) async {
      await pumpApp(
        tester,
        const TeacherProfileScreen(),
        role: UserRole.teacher,
        size: const Size(320, 568),
      );
      await _walkPage(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('edit profile saves and validates', (tester) async {
      final state = await pumpApp(
        tester,
        const TeacherProfileScreen(),
        role: UserRole.teacher,
        size: const Size(390, 1200),
      );
      expect(find.text('Prof. Marcus Vance'), findsOneWidget);

      await tester.tap(find.text('Edit profile'));
      await tester.pumpAndSettle();

      final fields = find.byType(CupertinoTextField);
      await tester.enterText(fields.at(0), '');
      await tester.enterText(fields.at(3), 'not-an-email');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.text('Your name can’t be empty.'), findsOneWidget);
      expect(find.text('Enter a valid email address.'), findsOneWidget);

      await tester.enterText(fields.at(0), 'Prof. Ada Lovelace');
      await tester.enterText(fields.at(1), 'Mathematics Dept');
      await tester.enterText(fields.at(3), 'ada@northfield.edu');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      expect(state.profile.name, 'Prof. Ada Lovelace');
      expect(state.profile.affiliation, 'Mathematics Dept');
      expect(state.profile.email, 'ada@northfield.edu');
      expect(find.text('Prof. Ada Lovelace'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('preference switches update settings', (tester) async {
      final state = await pumpApp(
        tester,
        const TeacherProfileScreen(),
        role: UserRole.teacher,
        size: const Size(390, 1200),
      );
      expect(state.settings.haptics, isTrue);
      await tester.tap(find.text('Haptic feedback'));
      await tester.pump();
      expect(state.settings.haptics, isFalse);

      expect(state.settings.pushNotifications, isTrue);
      await tester.tap(find.text('Notifications'));
      await tester.pump();
      expect(state.settings.pushNotifications, isFalse);
    });

    testWidgets('about and developer rows work', (tester) async {
      await pumpApp(
        tester,
        const TeacherProfileScreen(),
        role: UserRole.teacher,
        size: const Size(390, 1200),
      );
      await tester.tap(find.text('About StudyBuddy'));
      await tester.pumpAndSettle();
      expect(find.text('StudyBuddy for teachers'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(find.text('Developer'), findsNothing);
    });

    testWidgets('switch to student view confirms then switches role', (
      tester,
    ) async {
      final state = await pumpApp(
        tester,
        const TeacherProfileScreen(),
        role: UserRole.teacher,
        size: const Size(390, 1500),
      );
      await tester.tap(find.text('Switch to student view'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(state.role, UserRole.teacher);

      await tester.tap(find.text('Switch to student view'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Switch'));
      await tester.pumpAndSettle();
      expect(state.role, UserRole.student);
    });

    testWidgets('sign out confirms then signs out', (tester) async {
      final state = await pumpApp(
        tester,
        const TeacherProfileScreen(),
        role: UserRole.teacher,
        size: const Size(390, 1500),
      );
      expect(state.signedIn, isTrue);

      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(state.signedIn, isTrue);

      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      // The dialog's destructive button is the last "Sign out" in the tree.
      await tester.tap(find.text('Sign out').last);
      await tester.pumpAndSettle();
      expect(state.signedIn, isFalse);
    });
  });
}
