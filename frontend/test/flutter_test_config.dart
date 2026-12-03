import 'dart:async';

import 'package:studybuddy/core/services/reminders/reminder_service.dart';

import 'fake_reminders.dart';

/// Runs before every test file: no test may reach the real notification
/// plugin. Tests that exercise reminders install their own fake.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  ReminderService.instance = FakeReminderService(supported: false);
  await testMain();
}
