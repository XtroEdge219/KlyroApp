import 'package:flutter/cupertino.dart';

import '../../core/services/reminders/reminder_permission.dart';
import '../../core/services/reminders/reminder_service.dart';
import '../../core/state/app_state.dart';
import '../../core/widgets/ios_widgets.dart';

/// "7:00 PM" for a minute of the day.
String reminderTimeLabel(int minutes) {
  final h = minutes ~/ 60;
  final m = minutes % 60;
  final hour12 = h % 12 == 0 ? 12 : h % 12;
  return '$hour12:${m.toString().padLeft(2, '0')} ${h < 12 ? 'AM' : 'PM'}';
}

/// Switch for the daily study reminder. Turning it on asks the system for
/// permission and stays off when that is refused.
class StudyRemindersRow extends StatelessWidget {
  const StudyRemindersRow({super.key});

  Future<void> _toggle(BuildContext context, bool on) async {
    final state = AppScope.read(context);
    if (!on) {
      state.updateSettings((s) => s.copyWith(studyReminders: false));
      return;
    }
    if (!ReminderService.instance.supported) {
      state.updateSettings((s) => s.copyWith(studyReminders: true));
      return;
    }
    final granted = await askForReminders(state);
    if (granted) {
      state.updateSettings((s) => s.copyWith(studyReminders: true));
    } else if (context.mounted) {
      await showAppAlert(
        context,
        title: 'Notifications are off',
        message:
            'Allow notifications for StudyBuddy in your device settings, '
            'then turn this on again.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final on = AppScope.of(context).settings.studyReminders;
    return AppSwitchRow(
      icon: CupertinoIcons.alarm_fill,
      title: 'Study reminders',
      subtitle: ReminderService.instance.supported
          ? 'Good morning and good evening messages, plus a nudge when your '
                'streak is at risk, cards are due or a test closes soon'
          : 'Reminders arrive on the iPhone and Android apps',
      value: on,
      onChanged: (v) => _toggle(context, v),
    );
  }
}

/// When the daily reminder fires.
class ReminderTimeRow extends StatelessWidget {
  const ReminderTimeRow({super.key});

  Future<void> _pick(BuildContext context) async {
    final state = AppScope.read(context);
    final current = state.settings.reminderMinutes;
    var picked = current;
    await showAppSheet<void>(
      context,
      title: 'Reminder time',
      builder: (_) => SizedBox(
        height: 216,
        child: CupertinoDatePicker(
          mode: CupertinoDatePickerMode.time,
          initialDateTime: DateTime(2000, 1, 1, current ~/ 60, current % 60),
          onDateTimeChanged: (d) => picked = d.hour * 60 + d.minute,
        ),
      ),
    );
    if (picked != current) {
      state.updateSettings((s) => s.copyWith(reminderMinutes: picked));
    }
  }

  @override
  Widget build(BuildContext context) {
    final minutes = AppScope.of(context).settings.reminderMinutes;
    return AppRow(
      icon: CupertinoIcons.time,
      title: 'Reminder time',
      value: reminderTimeLabel(minutes),
      chevron: true,
      onTap: () => _pick(context),
    );
  }
}
