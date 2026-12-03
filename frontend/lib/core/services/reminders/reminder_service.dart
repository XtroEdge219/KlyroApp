import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'reminder_plan.dart';

/// Schedules local notifications. Swappable so tests don't need a phone.
abstract class ReminderService {
  /// False where scheduled notifications can't work (the web, desktop).
  bool get supported;

  /// Whether the system currently lets this app show notifications.
  Future<bool> hasPermission();

  /// Asks the system (a prompt the first time). Returns whether it is allowed.
  Future<bool> requestPermission();

  /// Replaces everything queued with [plans].
  Future<void> replaceAll(List<ReminderPlan> plans);

  Future<void> cancelAll();

  static ReminderService instance = PlatformReminderService();
}

class PlatformReminderService implements ReminderService {
  final _plugin = FlutterLocalNotificationsPlugin();
  Future<bool>? _ready;

  @override
  bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  Future<bool> _init() => _ready ??= () async {
    if (!supported) return false;
    try {
      tzdata.initializeTimeZones();
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          // The prompt is shown from Settings, not at launch.
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
          macOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
      );
      return true;
    } catch (_) {
      return false;
    }
  }();

  @override
  Future<bool> hasPermission() async {
    if (!await _init()) return false;
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        return await _plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()
                ?.areNotificationsEnabled() ??
            false;
      }
      final options = await _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.checkPermissions();
      return options?.isEnabled ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestPermission() async {
    if (!await _init()) return false;
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        return await _plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()
                ?.requestNotificationsPermission() ??
            false;
      }
      return await _plugin
              .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin
              >()
              ?.requestPermissions(alert: true, sound: true) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'study_reminders',
      'Study reminders',
      channelDescription:
          'Streak nudges, flashcards that are due and assignment deadlines.',
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
    ),
    iOS: DarwinNotificationDetails(),
    macOS: DarwinNotificationDetails(),
  );

  @override
  Future<void> replaceAll(List<ReminderPlan> plans) async {
    if (!await _init()) return;
    try {
      await _plugin.cancelAllPendingNotifications();
      for (final p in plans) {
        await _plugin.zonedSchedule(
          id: p.id,
          title: p.title,
          body: p.body,
          // The instant is what matters, so UTC is as good as any zone.
          scheduledDate: tz.TZDateTime.from(p.when, tz.UTC),
          notificationDetails: _details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        );
      }
    } catch (_) {
      // A reminder that can't be scheduled must never break the app.
    }
  }

  @override
  Future<void> cancelAll() async {
    if (!await _init()) return;
    try {
      await _plugin.cancelAllPendingNotifications();
    } catch (_) {}
  }
}
