import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/services/classroom/assignments.dart';
import 'package:studybuddy/core/services/reminders/reminder_plan.dart';
import 'package:studybuddy/core/services/reminders/reminder_scheduler.dart';
import 'package:studybuddy/core/services/reminders/reminder_service.dart';
import 'package:studybuddy/core/services/srs.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/shared/reminder_settings.dart';
import 'package:studybuddy/screens/student/student_tests_and_profile.dart';

import 'fake_reminders.dart';
import 'test_helpers.dart';

// A Wednesday morning.
final _now = DateTime(2026, 3, 4, 9);
const _evening = 19 * 60;

DateTime _day(int offset, [int hour = 12]) =>
    DateTime(2026, 3, 4 + offset, hour);

Assignment _assignment({DateTime? due, bool closed = false, String? title}) =>
    Assignment(
      ref: 't:e',
      title: title ?? 'Waves quiz',
      subject: 'Physics',
      className: '11A',
      teacherName: 'Prof. Vance',
      durationMinutes: 20,
      questionCount: 5,
      totalMarks: 5,
      dueAt: due,
      closed: closed,
    );

List<ReminderPlan> _plan({
  Iterable<DateTime> practiced = const [],
  Iterable<Flashcard> cards = const [],
  Iterable<Assignment> assignments = const [],
  int minutes = _evening,
  DateTime? now,
}) => planReminders(
  now: now ?? _now,
  minutes: minutes,
  practiced: practiced,
  cards: cards,
  assignments: assignments,
);

void main() {
  group('planReminders · daily nudge', () {
    test('nothing to say means nothing is scheduled', () {
      expect(_plan(), isEmpty);
    });

    test('a streak not yet extended today is flagged at the set time', () {
      final plans = _plan(practiced: [_day(-1), _day(-2), _day(-3)]);
      final today = plans.first;
      expect(today.when, DateTime(2026, 3, 4, 19));
      expect(today.title, 'Your 3-day streak is at risk');
      expect(today.body, 'One short quiz keeps it alive.');
      // The days after get a softer message, one per day, a week in all.
      expect(plans.length, 7);
      expect(plans[1].title, 'Keep your streak going');
    });

    test('practising today skips today but not the days ahead', () {
      final plans = _plan(practiced: [_day(0, 8), _day(-1)]);
      expect(plans.first.when, DateTime(2026, 3, 5, 19));
      expect(plans.length, 6);
    });

    test('a broken streak is not mentioned', () {
      // Last practised three days ago: the streak is gone.
      expect(_plan(practiced: [_day(-3), _day(-4)]), isEmpty);
    });

    test('due flashcards are counted as of each reminder', () {
      final cards = [
        const Flashcard(id: 'a', front: 'Q', back: 'A'),
        const Flashcard(id: 'b', front: 'Q', back: 'A'),
        // Comes due tomorrow morning.
        Flashcard(
          id: 'c',
          front: 'Q',
          back: 'A',
          dueAt: DateTime(2026, 3, 5, 8),
          reps: 1,
        ),
      ];
      final plans = _plan(cards: cards);
      expect(plans.first.title, 'Time for a quick review');
      expect(plans.first.body, '2 flashcards are waiting for review.');
      expect(plans[1].body, '3 flashcards are waiting for review.');
    });

    test('with a streak at stake the cards ride along', () {
      final plans = _plan(
        practiced: [_day(-1)],
        cards: [const Flashcard(id: 'a', front: 'Q', back: 'A')],
      );
      expect(plans.first.title, 'Your 1-day streak is at risk');
      expect(
        plans.first.body,
        '1 flashcard is waiting. A quick review keeps your streak alive.',
      );
    });

    test('a time that already passed today moves to tomorrow', () {
      final plans = _plan(
        practiced: [_day(-1)],
        minutes: 8 * 60,
        now: _day(0, 10),
      );
      expect(plans.first.when, DateTime(2026, 3, 5, 8));
    });

    test('ids are unique', () {
      final plans = _plan(
        practiced: [_day(-1)],
        assignments: [_assignment(due: _day(3, 17))],
      );
      expect(plans.map((p) => p.id).toSet().length, plans.length);
    });
  });

  group('planReminders · assignments', () {
    test('a heads-up a day before and again two hours before', () {
      final plans = _plan(assignments: [_assignment(due: _day(3, 17))]);
      expect(plans.map((p) => p.when), [
        DateTime(2026, 3, 6, 17),
        DateTime(2026, 3, 7, 15),
      ]);
      expect(plans.first.title, 'Waves quiz is due tomorrow');
      expect(plans.first.body, 'Physics · hand it in before the deadline.');
      expect(plans.last.title, 'Waves quiz is due in 2 hours');
    });

    test('only the lead times still ahead are scheduled', () {
      final plans = _plan(assignments: [_assignment(due: _day(0, 17))]);
      expect(plans.single.when, DateTime(2026, 3, 4, 15));
    });

    test('handed in, closed or undated assignments are left alone', () {
      final done = Assignment(
        ref: 't:e',
        title: 'Done',
        subject: '',
        className: '',
        teacherName: '',
        durationMinutes: 10,
        questionCount: 1,
        totalMarks: 1,
        dueAt: _day(2),
        result: AssignmentResult(
          score: 1,
          total: 1,
          durationSeconds: 60,
          submittedAt: _now,
          revealed: false,
        ),
      );
      expect(
        _plan(
          assignments: [
            done,
            _assignment(due: _day(2), closed: true),
            _assignment(),
          ],
        ),
        isEmpty,
      );
    });

    test('nothing fires in the middle of the night', () {
      // Due 3 am: both lead times (3 am the day before, 1 am) are asleep.
      expect(_plan(assignments: [_assignment(due: _day(3, 3))]), isEmpty);
    });
  });

  group('ReminderScheduler', () {
    late FakeReminderService service;
    late AppState state;
    late ReminderScheduler scheduler;

    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    setUp(() {
      service = FakeReminderService(allowed: true);
      state = AppState();
      state.signIn(
        const UserProfile(
          name: 'Jane',
          email: 'j@x.edu',
          role: UserRole.student,
          affiliation: 'Undergraduate',
          institution: 'Oxford',
        ),
      );
      state.updateSettings((s) => s.copyWith(notificationPermission: true));
      scheduler = ReminderScheduler(state, service: service, clock: () => _now);
    });

    tearDown(() => scheduler.dispose());

    test('queues reminders for a student with cards due', () async {
      scheduler.start();
      await settle();
      expect(service.queued, isNotEmpty);
      expect(service.queued.first.title, 'Time for a quick review');
      expect(
        service.queued.map((p) => p.title),
        contains('Good morning, Jane'),
      );
    });

    test('an unchanged plan is not queued twice', () async {
      scheduler.start();
      await settle();
      final n = service.replaced.length;
      state.markAllNotificationsRead(); // unrelated change
      await scheduler.refresh();
      await settle();
      expect(service.replaced.length, n);
    });

    test('reviewing every due card changes the plan', () async {
      scheduler.start();
      await settle();
      final before = service.queued.first.body;
      for (final c in state.flashcards) {
        state.reviewFlashcard(c.id, SrsRating.easy);
      }
      await settle();
      expect(service.queued.map((p) => p.body), isNot(contains(before)));
    });

    test('turning reminders off clears the queue', () async {
      scheduler.start();
      await settle();
      state.updateSettings((s) => s.copyWith(studyReminders: false));
      await settle();
      expect(service.queued, isEmpty);
      expect(service.cancels, greaterThan(0));
    });

    test('changing the time moves the nudges', () async {
      state.updateSettings((s) => s.copyWith(reminderMinutes: 8 * 60 + 30));
      scheduler.start();
      await settle();
      final nudge = service.queued.firstWhere(
        (p) => !p.title.startsWith('Good '),
      );
      expect(nudge.when.hour, 8);
      expect(nudge.when.minute, 30);
      // The 8 AM greeting gives way to a nudge half an hour later.
      expect(
        service.queued.where((p) => p.title.startsWith('Good morning')),
        isEmpty,
      );
    });

    test('nothing is queued without system permission, then it retries', () async {
      service.allowed = false;
      scheduler.start();
      await settle();
      expect(service.replaced, isEmpty);
      service.allowed = true;
      await scheduler.refresh();
      await settle();
      expect(service.queued, isNotEmpty);
    });

    test('teachers get no study reminders', () async {
      state.signOut();
      state.signIn(
        const UserProfile(
          name: 'Prof',
          email: 'p@x.edu',
          role: UserRole.teacher,
          affiliation: 'Physics',
          institution: 'Northfield',
        ),
      );
      state.updateSettings((s) => s.copyWith(notificationPermission: true));
      scheduler.start();
      await settle();
      expect(service.queued, isEmpty);
    });

    test('an unsupported device is left alone', () async {
      service.supported = false;
      scheduler.start();
      await settle();
      expect(service.replaced, isEmpty);
      expect(service.cancels, 0);
    });
  });

  group('reminder settings', () {
    late FakeReminderService service;
    final original = ReminderService.instance;

    setUp(() => service = FakeReminderService(allowed: false));
    tearDown(() => ReminderService.instance = original);

    Future<void> scrollTo(WidgetTester tester, String text) async {
      await tester.scrollUntilVisible(
        find.text(text),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 200));
    }

    testWidgets('turning reminders on asks the system and keeps the answer', (
      tester,
    ) async {
      ReminderService.instance = service;
      final state = await pumpApp(tester, const ProfileAndSettingsScreen());
      state.updateSettings((s) => s.copyWith(studyReminders: false));
      await tester.pump();

      await scrollTo(tester, 'Study reminders');
      await tester.tap(find.text('Study reminders'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(service.prompts, 1);
      expect(state.settings.studyReminders, isTrue);
      expect(state.settings.notificationPermission, isTrue);
      expect(find.text('Reminder time'), findsOneWidget);
      expect(find.text('7:00 PM'), findsOneWidget);
    });

    testWidgets('a refusal leaves reminders off and says why', (tester) async {
      service.willGrant = false;
      ReminderService.instance = service;
      final state = await pumpApp(tester, const ProfileAndSettingsScreen());
      state.updateSettings((s) => s.copyWith(studyReminders: false));
      await tester.pump();

      await scrollTo(tester, 'Study reminders');
      await tester.tap(find.text('Study reminders'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Notifications are off'), findsOneWidget);
      expect(state.settings.studyReminders, isFalse);
      await tester.tap(find.text('OK'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Reminder time'), findsNothing);
    });

    testWidgets('the reminder time can be changed', (tester) async {
      ReminderService.instance = service;
      final state = await pumpApp(tester, const ProfileAndSettingsScreen());
      await scrollTo(tester, 'Reminder time');
      await tester.tap(find.text('Reminder time'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(CupertinoDatePicker), findsOneWidget);
      // Spinning the wheels is the picker's own business; report 8 PM.
      tester
          .widget<CupertinoDatePicker>(find.byType(CupertinoDatePicker))
          .onDateTimeChanged(DateTime(2000, 1, 1, 20));
      await tester.tap(find.text('Done'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(state.settings.reminderMinutes, 20 * 60);
    });
  });

  test('reminderTimeLabel formats a minute of the day', () {
    expect(reminderTimeLabel(0), '12:00 AM');
    expect(reminderTimeLabel(9 * 60 + 5), '9:05 AM');
    expect(reminderTimeLabel(12 * 60), '12:00 PM');
    expect(reminderTimeLabel(19 * 60), '7:00 PM');
  });
}
