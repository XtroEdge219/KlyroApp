import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/services/greeting.dart';
import 'package:studybuddy/core/services/reminders/reminder_plan.dart';
import 'package:studybuddy/core/widgets/greeting_builder.dart';

// A Wednesday morning.
final _now = DateTime(2026, 3, 4, 9);

List<ReminderPlan> _greetings({
  DateTime? now,
  int minutes = 21 * 60,
  Iterable<DateTime> practiced = const [],
  String name = 'Amir',
}) => planReminders(
  now: now ?? _now,
  minutes: minutes,
  practiced: practiced,
  cards: const [],
  assignments: const [],
  greetings: true,
  name: name,
);

void main() {
  group('greetingFor', () {
    test('follows the time of day', () {
      String at(int h, [int m = 0]) => greetingFor(DateTime(2026, 3, 4, h, m));
      expect(at(5), 'Good morning');
      expect(at(11, 59), 'Good morning');
      expect(at(12), 'Good afternoon');
      expect(at(16, 59), 'Good afternoon');
      expect(at(17), 'Good evening');
      expect(at(23), 'Good evening');
      expect(at(2), 'Good evening');
    });

    test('adds the name when there is one', () {
      final t = DateTime(2026, 3, 4, 8);
      expect(greetingWithName(t, 'Amir'), 'Good morning, Amir');
      expect(greetingWithName(t, '  '), 'Good morning');
    });

    test('the next change is the next boundary or midnight', () {
      expect(
        nextGreetingChange(DateTime(2026, 3, 4, 3)),
        DateTime(2026, 3, 4, 5),
      );
      expect(
        nextGreetingChange(DateTime(2026, 3, 4, 9)),
        DateTime(2026, 3, 4, 12),
      );
      expect(
        nextGreetingChange(DateTime(2026, 3, 4, 12)),
        DateTime(2026, 3, 4, 17),
      );
      expect(
        nextGreetingChange(DateTime(2026, 3, 4, 20)),
        DateTime(2026, 3, 5),
      );
    });
  });

  group('greeting notifications', () {
    test('off by default', () {
      final plans = planReminders(
        now: _now,
        minutes: 21 * 60,
        practiced: const [],
        cards: const [],
        assignments: const [],
      );
      expect(plans, isEmpty);
    });

    test('good evening today, then morning and evening for two more days', () {
      final plans = _greetings();
      expect(plans.map((p) => p.when), [
        DateTime(2026, 3, 4, 18),
        DateTime(2026, 3, 5, 8),
        DateTime(2026, 3, 5, 18),
        DateTime(2026, 3, 6, 8),
        DateTime(2026, 3, 6, 18),
      ]);
      expect(plans.first.title, 'Good evening, Amir');
      expect(plans[1].title, 'Good morning, Amir');
      expect(plans.map((p) => p.id).toSet(), hasLength(5));
    });

    test('works without a name', () {
      expect(_greetings(name: '').first.title, 'Good evening');
    });

    test('praises a day that is already done', () {
      final plans = _greetings(practiced: [DateTime(2026, 3, 4, 8)]);
      expect(plans.first.title, 'Good evening, Amir');
      expect(plans.first.body, contains('Nice work today'));
    });

    test('a study nudge close by replaces the greeting', () {
      // Streak at risk → nudge at 7 PM every day; 6 PM greetings drop out.
      final plans = _greetings(
        minutes: 19 * 60,
        practiced: [DateTime(2026, 3, 3, 10)],
      );
      expect(plans.where((p) => p.title.startsWith('Good evening')), isEmpty);
      expect(
        plans.where((p) => p.title.startsWith('Good morning')),
        hasLength(2),
      );
    });
  });

  testWidgets('GreetingBuilder updates when the greeting changes', (
    tester,
  ) async {
    var now = DateTime(2026, 3, 4, 11, 59, 58);
    GreetingBuilder.clock = () => now;
    addTearDown(() => GreetingBuilder.clock = DateTime.now);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: GreetingBuilder(builder: (_, t) => Text(greetingFor(t))),
      ),
    );
    expect(find.text('Good morning'), findsOneWidget);

    now = DateTime(2026, 3, 4, 12, 0, 1);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Good afternoon'), findsOneWidget);
  });
}
