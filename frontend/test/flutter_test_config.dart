import 'dart:async';

import 'package:studybuddy/core/services/permissions/device_permissions.dart';
import 'package:studybuddy/core/services/reminders/reminder_service.dart';

import 'fake_permissions.dart';
import 'fake_reminders.dart';

/// Runs before every test file: no test may reach the real notification or
/// permission plugins. Tests that exercise them install their own fake.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  ReminderService.instance = FakeReminderService(supported: false);
  DevicePermissions.instance = FakeDevicePermissions();
  await testMain();
}
