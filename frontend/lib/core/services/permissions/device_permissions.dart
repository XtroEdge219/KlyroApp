import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart' as ph;

import '../reminders/reminder_service.dart';
import 'browser_permissions.dart';

enum DevicePermission { camera, notifications, microphone }

/// Asks the system for a permission, showing its prompt the first time.
/// Swappable so tests don't need a phone.
abstract class DevicePermissions {
  /// True when the user allowed it (now or earlier).
  Future<bool> request(DevicePermission permission);

  /// Opens this app's page in the system settings (where a refused permission
  /// can be switched back on). False where that isn't possible.
  Future<bool> openSettings();

  /// Whether [openSettings] does anything here (phones only).
  bool get canOpenSettings;

  static DevicePermissions instance = const PlatformDevicePermissions();
}

class PlatformDevicePermissions implements DevicePermissions {
  const PlatformDevicePermissions();

  bool get _isPhone =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  bool get canOpenSettings => _isPhone;

  @override
  Future<bool> request(DevicePermission permission) async {
    try {
      switch (permission) {
        case DevicePermission.camera:
          if (kIsWeb) return await requestBrowserCamera();
          // Desktop has no per-app camera prompt; the photo chooser handles it.
          if (!_isPhone) return true;
          final status = await ph.Permission.camera.request();
          return status.isGranted || status.isLimited;
        case DevicePermission.microphone:
          if (kIsWeb) return await requestBrowserMicrophone();
          if (!_isPhone) return true;
          final mic = await ph.Permission.microphone.request();
          if (!mic.isGranted) return false;
          // iOS also asks separately for speech recognition.
          if (defaultTargetPlatform == TargetPlatform.iOS) {
            final speech = await ph.Permission.speech.request();
            return speech.isGranted;
          }
          return true;
        case DevicePermission.notifications:
          if (kIsWeb) return await requestBrowserNotifications();
          final reminders = ReminderService.instance;
          if (!reminders.supported) return true;
          return await reminders.requestPermission();
      }
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openSettings() async {
    if (!_isPhone) return false;
    try {
      return await ph.openAppSettings();
    } catch (_) {
      return false;
    }
  }
}
