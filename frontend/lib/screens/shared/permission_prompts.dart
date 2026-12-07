import 'package:flutter/cupertino.dart';

import '../../core/services/permissions/device_permissions.dart';
import '../../core/widgets/ios_widgets.dart';

/// Shows the system prompt for [permission] and tells the user what happened:
/// a short toast when it was allowed, otherwise an alert that says how to turn
/// it on (with an "Open Settings" shortcut on phones). Returns whether it is
/// allowed, so a switch can follow the answer.
///
/// [announce] turns the "allowed" toast off, for places that go straight on to
/// use the permission. [afterwards] finishes the sentence "Allow it in
/// Settings, then …".
Future<bool> askForPermission(
  BuildContext context,
  DevicePermission permission, {
  bool announce = true,
  String afterwards = 'switch this on again',
}) async {
  final system = DevicePermissions.instance;
  final (name, icon, reason) = switch (permission) {
    DevicePermission.camera => (
      'Camera',
      CupertinoIcons.camera_fill,
      'StudyBuddy needs the camera to scan notes and answer sheets.',
    ),
    DevicePermission.microphone => (
      'Microphone',
      CupertinoIcons.mic_fill,
      'StudyBuddy needs the microphone to turn your voice into a question.',
    ),
    DevicePermission.notifications => (
      'Notifications',
      CupertinoIcons.bell_fill,
      'StudyBuddy needs notifications to send study reminders and exam updates.',
    ),
  };

  final granted = await system.request(permission);
  if (!context.mounted) return granted;

  if (granted) {
    if (announce) AppToast.show(context, '$name allowed', icon: icon);
    return true;
  }

  await showPermissionBlocked(
    context,
    title: system.canOpenSettings ? '$name is off' : '$name is blocked',
    reason: reason,
    afterwards: afterwards,
  );
  return false;
}

/// Explains that a permission is refused and, on phones, offers to open the
/// app's page in Settings.
Future<void> showPermissionBlocked(
  BuildContext context, {
  required String title,
  required String reason,
  String afterwards = 'try again',
}) async {
  final system = DevicePermissions.instance;
  if (system.canOpenSettings) {
    final open = await showAppConfirm(
      context,
      title: title,
      message: '$reason Allow it in Settings, then $afterwards.',
      confirmLabel: 'Open Settings',
      cancelLabel: 'Not now',
    );
    if (open) await system.openSettings();
  } else {
    await showAppAlert(
      context,
      title: title,
      message:
          '$reason Allow it in your browser’s site settings, then $afterwards.',
    );
  }
}
