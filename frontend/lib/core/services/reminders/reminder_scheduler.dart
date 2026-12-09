import 'dart:async';

import '../../../models/models.dart';
import '../../state/app_state.dart';
import 'reminder_plan.dart';
import 'reminder_service.dart';

/// Keeps the phone's queued reminders in step with [AppState]: any change that
/// alters what should be queued (a finished quiz, a reviewed card, a new
/// assignment, the reminder time) replaces the queue; signing out or turning
/// reminders off empties it.
class ReminderScheduler {
  final AppState state;
  final ReminderService service;
  final DateTime Function() clock;

  String _applied = '';
  Future<void> _tail = Future.value();

  ReminderScheduler(
    this.state, {
    ReminderService? service,
    this.clock = DateTime.now,
  }) : service = service ?? ReminderService.instance;

  void start() {
    state.addListener(refresh);
    refresh();
  }

  void dispose() => state.removeListener(refresh);

  /// Re-checks what should be queued. Safe to call often: nothing happens
  /// unless the plan changed. Called when the app comes back to the front so
  /// the week of reminders rolls forward.
  Future<void> refresh() {
    if (!service.supported) return Future.value();
    return _tail = _tail.then((_) => _apply()).catchError((_) {});
  }

  List<ReminderPlan> _plan() {
    final s = state.settings;
    if (!state.signedIn ||
        state.profile.role != UserRole.student ||
        !s.notificationPermission) {
      return const [];
    }
    return planReminders(
      now: clock(),
      minutes: s.reminderMinutes,
      practiced: s.studyReminders
          ? state.attempts.map((a) => a.date)
          : const [],
      cards: s.studyReminders ? state.flashcards : const [],
      assignments: state.assignments,
      sessions: state.sessions,
      greetings: s.studyReminders,
      name: state.profile.firstName,
    );
  }

  Future<void> _apply() async {
    final plans = _plan();
    final key =
        '${state.settings.notificationPermission}|'
        '${plans.map((p) => p.key).join(';')}';
    if (key == _applied) return;
    _applied = key;
    if (plans.isEmpty) {
      await service.cancelAll();
    } else if (await service.hasPermission()) {
      await service.replaceAll(plans);
    } else {
      // Not allowed (yet): look again next time rather than remembering this.
      _applied = '';
    }
  }
}
