import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/data/study_targets.dart';
import 'package:studybuddy/core/services/permissions/device_permissions.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/onboarding/onboarding_screens.dart';

import 'auth_screens_test.dart' show pumpAuth, settle;
import 'fake_permissions.dart';

/// Scrolls [text] to the middle of the viewport (clear of the navigation bar
/// and the bottom bar). The list builds lazily, so it may not exist yet.
Future<void> _reveal(WidgetTester tester, String text) async {
  await tester.scrollUntilVisible(
    find.text(text),
    120,
    scrollable: find.byType(Scrollable).first,
  );
  await Scrollable.ensureVisible(
    tester.element(find.text(text)),
    alignment: 0.5,
  );
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  test('StudyTarget labels and weekly totals', () {
    expect(StudyTarget.label(0), 'Not set');
    expect(StudyTarget.label(15), '15 min');
    expect(StudyTarget.label(60), '1 hr');
    expect(StudyTarget.label(90), '1 hr 30 min');
    expect(StudyTarget.weekly(30), 'About 3 hr 30 min a week');
    expect(StudyTarget.weekly(0), '');
  });

  test('daily target travels into the profile', () {
    final data = OnboardingData()..dailyGoalMinutes = 60;
    expect(data.toProfile().dailyGoalMinutes, 60);
    final account = const UserProfile(
      name: 'Ada',
      email: 'a@b.co',
      role: UserRole.student,
    );
    expect(data.applyTo(account).dailyGoalMinutes, 60);
    // Teachers have no study target.
    data.role = UserRole.teacher;
    expect(data.toProfile().dailyGoalMinutes, 0);
  });

  for (final size in const [Size(390, 844), Size(320, 568)]) {
    final w = size.width.toInt();

    testWidgets('studies screen: choices, target and subjects at $w', (
      tester,
    ) async {
      final data = OnboardingData();
      await pumpAuth(
        tester,
        (d) => PersonalizationScreen(data: d),
        size: size,
        data: data,
      );
      expect(find.text('Your studies'), findsWidgets);
      expect(find.text('2/3'), findsOneWidget);
      expect(tester.takeException(), isNull);

      Future<void> tap(String text, {bool reveal = false}) async {
        if (reveal) await _reveal(tester, text);
        await tester.tap(find.text(text));
        await settle(tester, 100);
      }

      await tap('High school');
      expect(data.level, 'High school');
      await tap('Daily revision', reveal: true);
      expect(data.goal, 'Daily revision');

      expect(data.dailyGoalMinutes, 30);
      await tap('1 hr', reveal: true);
      expect(data.dailyGoalMinutes, 60);
      expect(find.textContaining('About 7 hr a week'), findsOneWidget);

      await _reveal(tester, 'Chemistry');
      expect(find.text('2 selected'), findsOneWidget);
      await tap('Chemistry');
      expect(find.text('3 selected'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Continue needs at least one subject', (tester) async {
    final data = OnboardingData()..subjects = {'Physics'};
    await pumpAuth(tester, (d) => PersonalizationScreen(data: d), data: data);

    await _reveal(tester, 'Physics');
    await tester.tap(find.text('Physics'));
    await settle(tester, 100);
    await _reveal(tester, 'Pick at least one subject.');
    expect(find.text('Pick at least one subject.'), findsOneWidget);
    await _reveal(tester, 'Physics');
    await tester.tap(find.text('Continue'));
    await settle(tester);
    expect(find.text('Permissions'), findsNothing);

    await tester.tap(find.text('Physics'));
    await settle(tester, 100);
    await tester.tap(find.text('Continue'));
    await settle(tester);
    expect(find.text('Permissions'), findsWidgets);
    expect(find.text('3 of 3'), findsOneWidget);
  });

  testWidgets('teachers get the classroom form, no study target', (
    tester,
  ) async {
    final data = OnboardingData()..role = UserRole.teacher;
    await pumpAuth(tester, (d) => PersonalizationScreen(data: d), data: data);
    expect(find.text('Your classroom'), findsWidgets);
    expect(find.text('Daily study target'), findsNothing);
    expect(find.text('Academic level'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(390, 844), Size(320, 568)]) {
    final w = size.width.toInt();

    testWidgets('permissions: switches ask the system, skip clears at $w', (
      tester,
    ) async {
      final system = FakeDevicePermissions();
      DevicePermissions.instance = system;
      addTearDown(() => DevicePermissions.instance = FakeDevicePermissions());
      final data = OnboardingData();
      await pumpAuth(
        tester,
        (d) => PermissionsScreen(data: d),
        size: size,
        data: data,
      );
      expect(find.text('3 of 3'), findsOneWidget);
      // Nothing is on (or asked) until the user turns it on.
      expect(data.camera, isFalse);
      expect(data.notifications, isFalse);
      expect(system.asked, isEmpty);
      expect(find.text('Continue'), findsOneWidget);
      expect(find.textContaining('Used only when you scan or study'),
          findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Camera'));
      await settle(tester, 100);
      await tester.tap(find.text('Notifications'));
      await settle(tester, 100);
      expect(system.asked, [
        DevicePermission.camera,
        DevicePermission.notifications,
      ]);
      expect(data.camera, isTrue);
      expect(data.notifications, isTrue);

      // Switching off needs no prompt.
      await tester.tap(find.text('Camera'));
      await settle(tester, 100);
      expect(data.camera, isFalse);
      expect(system.asked.length, 2);

      await tester.tap(find.text('Camera'));
      await settle(tester, 100);
      expect(data.camera, isTrue);
      await tester.tap(find.text('Skip for now'));
      await settle(tester);
      expect(data.camera, isFalse);
      expect(data.notifications, isFalse);
      expect(find.text('Create your account'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('permissions: a refusal keeps the switch off and explains', (
    tester,
  ) async {
    final system = FakeDevicePermissions(allow: false);
    DevicePermissions.instance = system;
    addTearDown(() => DevicePermissions.instance = FakeDevicePermissions());
    final data = OnboardingData();
    await pumpAuth(tester, (d) => PermissionsScreen(data: d), data: data);

    await tester.tap(find.text('Camera'));
    await settle(tester, 100);
    expect(data.camera, isFalse);
    expect(find.text('Camera is off'), findsOneWidget);

    await tester.tap(find.text('Open Settings'));
    await settle(tester, 100);
    expect(system.settingsOpened, 1);
    expect(data.camera, isFalse);

    await tester.tap(find.text('Notifications'));
    await settle(tester, 100);
    expect(data.notifications, isFalse);
    expect(find.text('Notifications is off'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await settle(tester, 100);
    expect(system.settingsOpened, 1);
    expect(tester.takeException(), isNull);
  });
}
