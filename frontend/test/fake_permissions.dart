import 'package:studybuddy/core/services/permissions/device_permissions.dart';

/// Stands in for the system prompts: answers with [allow] and records what was
/// asked, so tests never touch a plugin.
class FakeDevicePermissions implements DevicePermissions {
  bool allow;
  @override
  final bool canOpenSettings;
  final List<DevicePermission> asked = [];
  int settingsOpened = 0;

  FakeDevicePermissions({this.allow = true, this.canOpenSettings = true});

  @override
  Future<bool> request(DevicePermission permission) async {
    asked.add(permission);
    return allow;
  }

  @override
  Future<bool> openSettings() async {
    settingsOpened++;
    return true;
  }
}
