import '../../state/app_state.dart';
import 'reminder_service.dart';

/// Asks the system for notification permission and records the answer.
/// Returns false when it was refused or this device can't show reminders.
Future<bool> askForReminders(AppState state) async {
  final service = ReminderService.instance;
  if (!service.supported) return false;
  final granted = await service.requestPermission();
  state.updateSettings((s) => s.copyWith(notificationPermission: granted));
  return granted;
}
