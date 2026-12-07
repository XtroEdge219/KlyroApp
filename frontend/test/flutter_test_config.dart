import 'dart:async';

import 'package:studybuddy/core/services/library/scan_image_ops.dart';
import 'package:studybuddy/core/services/library/scan_session.dart';
import 'package:studybuddy/core/services/permissions/device_permissions.dart';
import 'package:studybuddy/core/services/reminders/reminder_service.dart';
import 'package:studybuddy/core/services/voice_input.dart';

import 'fake_permissions.dart';
import 'fake_reminders.dart';
import 'fake_voice_input.dart';

/// Runs before every test file: no test may reach the real notification or
/// permission plugins. Tests that exercise them install their own fake.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  ReminderService.instance = FakeReminderService(supported: false);
  DevicePermissions.instance = FakeDevicePermissions();
  VoiceInput.instance = FakeVoiceInput();
  // Isolates do not run inside the widget tester's fake clock.
  ScanImageOps.useIsolates = false;
  ScanSessionStore.memory = {};
  await testMain();
}
