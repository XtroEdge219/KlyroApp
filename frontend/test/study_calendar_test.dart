import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/services/api/codec.dart';
import 'package:studybuddy/core/services/reminders/reminder_plan.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/student/student_tests_and_profile.dart';
import 'package:studybuddy/screens/student/study_calendar_screen.dart';

import 'test_helpers.dart';

String _d(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

StudySession _session({
  String id = 's1',
  String subject = 'Physics',
  String title = '',
  required String startDate,
  String startTime = '10:00',
  int duration = 60,
  RepeatRule repeat = RepeatRule.none,
  List<int> weekdays = const [],
  String? untilDate,
  int? reminderMinutes = 15,
  Map<String, SessionOverride> overrides = const {},
}) => StudySession(
  id: id,
  subject: subject,
  title: title,
  startDate: startDate,
  startTime: startTime,
  durationMinutes: duration,
  repeat: repeat,
  weekdays: weekdays,
  untilDate: untilDate,
  reminderMinutes: reminderMinutes,
  overrides: overrides,
  createdAt: DateTime(2026, 1, 1),
);

const _tall = Size(390, 1600);

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle(const Duration(milliseconds: 100));
  // Let any toast time out so no timers are left behind.
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

void main() {
  group('recurrence', () {
    test('weekly repeats on the chosen weekdays until the end date', () {
      // 2026-03-02 is a Monday.
      final s = _session(
        startDate: '2026-03-02',
        repeat: RepeatRule.weekly,
        weekdays: const [1, 3],
        untilDate: '2026-03-15',
      );
      final days = s
          .occurrencesBetween(DateTime(2026, 3, 1), DateTime(2026, 3, 31))
          .map((o) => o.date)
          .toList();
      expect(days, ['2026-03-02', '2026-03-04', '2026-03-09', '2026-03-11']);
    });

    test('daily lists each day once and honours cancellations', () {
      final s = _session(
        startDate: '2026-10-30',
        repeat: RepeatRule.daily,
        overrides: const {'2026-11-01': SessionOverride(cancelled: true)},
      );
      final days = s
          .occurrencesBetween(DateTime(2026, 10, 30), DateTime(2026, 11, 3))
          .map((o) => o.date)
          .toList();
      expect(days, ['2026-10-30', '2026-10-31', '2026-11-02', '2026-11-03']);
    });

    test('monthly on the 31st falls back to the last day of short months', () {
      final s = _session(startDate: '2026-01-31', repeat: RepeatRule.monthly);
      final days = s
          .occurrencesBetween(DateTime(2026, 1, 1), DateTime(2026, 4, 30))
          .map((o) => o.date)
          .toList();
      expect(days, ['2026-01-31', '2026-02-28', '2026-03-31', '2026-04-30']);
    });

    test('a rescheduled occurrence shows on its new day only', () {
      final s = _session(
        startDate: '2026-03-02',
        repeat: RepeatRule.weekly,
        overrides: const {
          '2026-03-09': SessionOverride(date: '2026-03-20', time: '18:30'),
        },
      );
      final week2 = s.occurrencesBetween(
        DateTime(2026, 3, 9),
        DateTime(2026, 3, 15),
      );
      expect(week2, isEmpty);
      // The original day (9th) is outside this range, the new one is in it.
      final moved = s.occurrencesBetween(
        DateTime(2026, 3, 18),
        DateTime(2026, 3, 21),
      );
      expect(moved.map((o) => '${o.date} ${o.time}'), ['2026-03-20 18:30']);
      expect(moved.single.originalDate, '2026-03-09');
    });

    test('status follows the clock unless the student set one', () {
      final s = _session(
        startDate: '2026-03-02',
        repeat: RepeatRule.daily,
        overrides: const {
          '2026-03-02': SessionOverride(status: OccurrenceStatus.completed),
        },
      );
      final now = DateTime(2026, 3, 4, 10, 30);
      final byDay = {
        for (final o in s.occurrencesBetween(
          DateTime(2026, 3, 2),
          DateTime(2026, 3, 5),
          now: now,
        ))
          o.date: o.status,
      };
      expect(byDay['2026-03-02'], OccurrenceStatus.completed);
      expect(byDay['2026-03-03'], OccurrenceStatus.missed);
      expect(byDay['2026-03-04'], OccurrenceStatus.inProgress);
      expect(byDay['2026-03-05'], OccurrenceStatus.upcoming);
    });

    test('survives the server round trip', () {
      final s = _session(
        startDate: '2026-03-02',
        title: 'Optics',
        repeat: RepeatRule.weekly,
        weekdays: const [1, 5],
        untilDate: '2026-06-01',
        reminderMinutes: 10,
        overrides: const {
          '2026-03-06': SessionOverride(status: OccurrenceStatus.skipped),
        },
      );
      final back = scheduleFromApi({...scheduleToApi(s), 'id': s.id});
      expect(back.title, 'Optics');
      expect(back.repeat, RepeatRule.weekly);
      expect(back.weekdays, [1, 5]);
      expect(back.untilDate, '2026-06-01');
      expect(back.reminderMinutes, 10);
      expect(back.overrides['2026-03-06']?.status, OccurrenceStatus.skipped);
    });
  });

  group('AppState schedule', () {
    test('complete, reschedule, cancel and delete', () {
      final state = AppState(seed: false);
      state.addSession(
        _session(startDate: '2026-03-02', repeat: RepeatRule.daily),
      );
      DateTime day(int d) => DateTime(2026, 3, d);

      state.setOccurrenceStatus('s1', '2026-03-02', OccurrenceStatus.completed);
      expect(state.occurrencesForDay(day(2)).single.isCompleted, isTrue);

      state.rescheduleOccurrence('s1', '2026-03-03', '2026-03-03', '16:00');
      expect(state.occurrencesForDay(day(3)).single.time, '16:00');

      state.cancelOccurrence('s1', '2026-03-04');
      expect(state.occurrencesForDay(day(4)), isEmpty);
      expect(state.occurrencesForDay(day(5)), hasLength(1));

      state.deleteSession('s1');
      expect(state.sessions, isEmpty);
      expect(state.occurrencesForDay(day(5)), isEmpty);
    });
  });

  group('reminders', () {
    test('sessions get a heads-up and a start notification', () {
      final now = DateTime(2026, 3, 2, 8);
      final plans = planReminders(
        now: now,
        minutes: 19 * 60,
        practiced: const [],
        cards: const [],
        assignments: const [],
        sessions: [
          _session(
            startDate: '2026-03-02',
            startTime: '10:00',
            reminderMinutes: 15,
          ),
          _session(
            id: 's2',
            subject: 'Maths',
            startDate: '2026-03-02',
            startTime: '12:00',
            reminderMinutes: null,
            overrides: const {},
          ),
        ],
      );
      final session = plans.where((p) => p.id >= 3000).toList();
      expect(session.map((p) => p.when), [
        DateTime(2026, 3, 2, 9, 45),
        DateTime(2026, 3, 2, 10),
        DateTime(2026, 3, 2, 12),
      ]);
      expect(session.first.title, 'Physics study session in 15 min');
      expect(session[1].title, 'Physics session starting now');
    });

    test('completed or skipped sessions are not announced', () {
      final plans = planReminders(
        now: DateTime(2026, 3, 2, 8),
        minutes: 19 * 60,
        practiced: const [],
        cards: const [],
        assignments: const [],
        sessions: [
          _session(
            startDate: '2026-03-02',
            overrides: const {
              '2026-03-02': SessionOverride(status: OccurrenceStatus.skipped),
            },
          ),
        ],
      );
      expect(plans.where((p) => p.id >= 3000), isEmpty);
    });
  });

  group('calendar screen', () {
    // A day safely in the future, so sessions on it are "upcoming".
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day + 3);

    testWidgets('schedule, complete and delete a session from Day view', (
      tester,
    ) async {
      final state = await pumpApp(
        tester,
        StudyCalendarScreen(
          initialMode: CalendarViewMode.day,
          initialDate: day,
        ),
        state: AppState(seed: false),
        size: _tall,
      );
      expect(find.text('Study Calendar'), findsOneWidget);
      expect(find.text('No study sessions scheduled'), findsOneWidget);

      await tester.tap(find.text('Schedule'));
      await tester.pumpAndSettle();
      expect(find.text('Schedule Study Session'), findsOneWidget);
      await tester.tap(find.text('Biology').first);
      await tester.pump();
      await tester.tap(find.text('90 min'));
      await tester.pump();
      final save = find.text('Schedule Session');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await _settle(tester);

      expect(state.sessions, hasLength(1));
      final s = state.sessions.single;
      expect(s.subject, 'Biology');
      expect(s.startDate, _d(day));
      expect(s.durationMinutes, 90);
      expect(find.text('10:00 • 90 min'), findsOneWidget);

      await tester.tap(find.text('10:00 • 90 min'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mark as Completed'));
      await _settle(tester);
      expect(
        state.occurrencesForDay(day).single.status,
        OccurrenceStatus.completed,
      );

      await tester.tap(find.text('10:00 • 90 min'));
      await tester.pumpAndSettle();
      final del = find.text('Delete Entire Series');
      await tester.ensureVisible(del);
      await tester.tap(del);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete All'));
      await _settle(tester);
      expect(state.sessions, isEmpty);
      expect(find.text('No study sessions scheduled'), findsOneWidget);
    });

    testWidgets('switches between Day, Week, Month and Progress', (
      tester,
    ) async {
      final state = AppState(seed: false)
        ..addSession(
          _session(
            subject: 'Maths',
            title: 'Integration drills',
            startDate: _d(day),
          ),
        );
      await pumpApp(
        tester,
        StudyCalendarScreen(initialDate: day),
        state: state,
        size: _tall,
      );

      // Week is the default and lists the selected day's agenda.
      expect(find.text('Week Completion'), findsOneWidget);
      expect(find.text('Integration drills'), findsOneWidget);

      await tester.tap(find.text('Month'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Agenda'), findsOneWidget);
      expect(find.text('Integration drills'), findsOneWidget);

      await tester.tap(find.text('Day'));
      await tester.pumpAndSettle();
      expect(find.text('Timeline'), findsOneWidget);

      await tester.tap(find.text('Progress'));
      await tester.pumpAndSettle();
      expect(find.text('Scheduled'), findsOneWidget);
      expect(find.text('Missed'), findsOneWidget);
      await _settle(tester);
    });

    testWidgets('skip then reset an occurrence of a weekly series', (
      tester,
    ) async {
      final state = AppState(seed: false)
        ..addSession(
          _session(
            startDate: _d(day),
            repeat: RepeatRule.weekly,
            startTime: '17:00',
          ),
        );
      await pumpApp(
        tester,
        StudyCalendarScreen(
          initialMode: CalendarViewMode.day,
          initialDate: day,
        ),
        state: state,
        size: _tall,
      );
      await tester.tap(find.text('17:00 • 60 min'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skip This Session'));
      await _settle(tester);
      expect(state.occurrencesForDay(day).single.isSkipped, isTrue);
      // Next week is untouched.
      final next = DateTime(day.year, day.month, day.day + 7);
      expect(state.occurrencesForDay(next).single.isUpcoming, isTrue);

      await tester.tap(find.text('17:00 • 60 min'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset Status'));
      await _settle(tester);
      expect(state.occurrencesForDay(day).single.isUpcoming, isTrue);
    });

    testWidgets('every view fits a 320 pt phone', (tester) async {
      final state = AppState(seed: false)
        ..addSession(
          _session(
            subject: 'Computer Science',
            title: 'Graph algorithms and shortest paths revision',
            startDate: _d(day),
            repeat: RepeatRule.weekly,
          ),
        );
      await pumpApp(
        tester,
        StudyCalendarScreen(initialDate: day),
        state: state,
        size: const Size(320, 640),
      );
      for (final tab in ['Day', 'Month', 'Progress', 'Week']) {
        await tester.tap(find.text(tab));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: tab);
      }
      await _settle(tester);
    });

    testWidgets('Profile opens the calendar', (tester) async {
      await pumpApp(
        tester,
        const ProfileAndSettingsScreen(),
        state: AppState(seed: false),
        size: _tall,
      );
      final row = find.text('Study calendar');
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byType(StudyCalendarScreen), findsOneWidget);
      await _settle(tester);
    });
  });
}
