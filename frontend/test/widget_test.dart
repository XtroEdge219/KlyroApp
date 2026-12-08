import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:studybuddy/core/widgets/glass.dart';
import 'package:studybuddy/core/navigation/tab_scaffolds.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/main.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/onboarding/onboarding_screens.dart';

import 'test_helpers.dart';

void main() {
  testWidgets('app starts on the splash and moves on to the welcome screen', (
    tester,
  ) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const StudyBuddyApp());
    expect(find.text('StudyBuddy'), findsWidgets);
    expect(find.byType(SplashScreen), findsOneWidget);

    // Logo and name only, for the full five seconds.
    await tester.pump(const Duration(milliseconds: 4800));
    expect(find.byType(SplashScreen), findsOneWidget);
    expect(find.text('Get started'), findsNothing);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SplashScreen), findsNothing);
    expect(find.text('Get started'), findsOneWidget);
  });

  testWidgets('signing out goes to the welcome page without the splash', (
    tester,
  ) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const StudyBuddyApp());
    await tester.pump(const Duration(seconds: 6));
    final state = tester.widget<AppScope>(find.byType(AppScope)).notifier!;
    state.signIn(
      const UserProfile(
        name: 'Jane Doe',
        email: 'jane@x.edu',
        role: UserRole.student,
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Get started'), findsNothing);

    state.signOut();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(SplashScreen), findsNothing);
    expect(find.text('Get started'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('student shell shows five tabs and switches between them', (
    tester,
  ) async {
    await pumpApp(tester, const StudentMainTabScaffold());
    for (final label in ['Home', 'Library', 'Solver', 'Practice', 'Profile']) {
      expect(find.text(label), findsWidgets);
    }
    await tester.tap(find.text('Library').last);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Library'), findsWidgets);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('teacher shell shows five tabs and switches between them', (
    tester,
  ) async {
    await pumpApp(
      tester,
      const TeacherMainTabScaffold(),
      role: UserRole.teacher,
    );
    for (final label in ['Home', 'Classes', 'Lessons', 'Exams', 'Reports']) {
      expect(find.text(label), findsWidgets);
    }
    await tester.tap(find.text('Exams').last);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Midterm 1: Acoustics & Waves'), findsWidgets);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets("every student tab opens its page at 320pt and 390pt", (
    tester,
  ) async {
    for (final size in const [Size(320, 568), Size(390, 844)]) {
      await pumpApp(tester, const StudentMainTabScaffold(), size: size);
      const expected = {
        'Library': "Search title, subject or topic",
        'Solver': "Solve",
        'Practice': "Mock test",
        'Profile': "Edit profile",
        'Home': "Quick actions",
      };
      for (final e in expected.entries) {
        await tester.tap(find.text(e.key).last);
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.textContaining(e.value, skipOffstage: false),
          findsWidgets,
          reason: "${e.key} at $size",
        );
        expect(tester.takeException(), isNull);
      }
      await tester.pump(const Duration(seconds: 3));
    }
  });

  testWidgets("every teacher tab opens its page at 320pt and 390pt", (
    tester,
  ) async {
    for (final size in const [Size(320, 568), Size(390, 844)]) {
      await pumpApp(
        tester,
        const TeacherMainTabScaffold(),
        role: UserRole.teacher,
        size: size,
      );
      const expected = {
        'Classes': "Physics 101",
        'Lessons': "Introduction to Standing Waves",
        'Exams': "Midterm 1: Acoustics & Waves",
        'Reports': "Score distribution",
        'Home': "Quick links",
      };
      for (final e in expected.entries) {
        await tester.tap(find.text(e.key).last);
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.textContaining(e.value, skipOffstage: false),
          findsWidgets,
          reason: "${e.key} at $size",
        );
        expect(tester.takeException(), isNull);
      }
      await tester.pump(const Duration(seconds: 3));
    }
  });

  testWidgets("practice tab links to mock test, flashcards and history", (
    tester,
  ) async {
    await pumpApp(tester, const StudentMainTabScaffold());
    await tester.tap(find.text('Practice').last);
    await tester.pump(const Duration(milliseconds: 400));
    for (final row in ['Mock test', 'Flashcards', 'History']) {
      await tester.tap(find.text(row).first);
      await tester.pumpAndSettle();
      expect(find.text(row), findsWidgets);
      await tester.tap(find.byType(GlassBackButton));
      await tester.pumpAndSettle();
    }
    await tester.pump(const Duration(seconds: 3));
  });

  test('sign out clears the user and role switch keeps data', () {
    final s = AppState();
    s.signIn(
      const UserProfile(
        name: 'Jane Doe',
        email: 'jane@x.edu',
        role: UserRole.student,
      ),
    );
    expect(s.signedIn, isTrue);
    s.switchRole(UserRole.teacher);
    expect(s.user!.role, UserRole.teacher);
    s.signOut();
    expect(s.signedIn, isFalse);
  });
}
