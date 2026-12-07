import 'package:flutter/cupertino.dart';

import '../../core/services/permissions/device_permissions.dart';
import '../../core/widgets/ios_widgets.dart';

/// Shows the system prompt for [permission] and tells the user what happened:
/// a short toast when it was allowed, otherwise an alert that says how to turn
/// it on (with an "Open Settings" shortcut on phones). Returns whether it is
/// allowed, so a switch can follow the answer.
Future<bool> askForPermission(
  BuildContext context,
  DevicePermission permission,
) async {
  final system = DevicePermissions.instance;
  final camera = permission == DevicePermission.camera;
  final name = camera ? 'Camera' : 'Notifications';

  final granted = await system.request(permission);
  if (!context.mounted) return granted;

  if (granted) {
    AppToast.show(
      context,
      '$name allowed',
      icon: camera ? CupertinoIcons.camera_fill : CupertinoIcons.bell_fill,
    );
    return true;
  }

  final reason = camera
      ? 'StudyBuddy needs the camera to scan notes and answer sheets.'
      : 'StudyBuddy needs notifications to send study reminders and exam updates.';
  if (system.canOpenSettings) {
    final open = await showAppConfirm(
      context,
      title: '$name is off',
      message:
          '$reason Allow it in Settings, then switch this on again.',
      confirmLabel: 'Open Settings',
      cancelLabel: 'Not now',
    );
    if (open) await system.openSettings();
  } else {
    await showAppAlert(
      context,
      title: '$name is blocked',
      message:
          '$reason Allow it in your browser’s site settings, then switch this on again.',
    );
  }
  return false;
}
