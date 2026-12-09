import '../../../models/models.dart';
import '../classroom/assignments.dart';
import '../greeting.dart';

/// One local notification to schedule.
class ReminderPlan {
  final int id;
  final DateTime when;
  final String title;
  final String body;

  const ReminderPlan({
    required this.id,
    required this.when,
    required this.title,
    required this.body,
  });

  /// Two plans with the same key need no rescheduling.
  String get key => '$id|${when.millisecondsSinceEpoch}|$title|$body';
}

/// Works out which reminders a student should have queued right now.
///
/// The phone fires them while the app is closed, so they are computed ahead of
/// time and replaced whenever something changes (a quiz finished, a card
/// reviewed, an assignment handed in) or the app is opened again. Looking at
/// most [days] ahead keeps a lapsed student from being nagged forever.
///
/// - One study nudge a day at [minutes] past midnight: the streak when it is
///   at risk, else the flashcards that will be due by then. Days with nothing
///   to say get no notification.
/// - Assignments still open: a heads-up a day before and again two hours
///   before the deadline.
/// - With [greetings]: "Good morning, [name]" at 8 AM and "Good evening" at
///   6 PM for the next [greetingDays] days. A greeting is left out when that
///   day's study nudge is within two hours of it, so the phone never buzzes
///   twice in a row.
List<ReminderPlan> planReminders({
  required DateTime now,
  required int minutes,
  required Iterable<DateTime> practiced,
  required Iterable<Flashcard> cards,
  required Iterable<Assignment> assignments,
  Iterable<StudySession> sessions = const [],
  int days = 7,
  bool greetings = false,
  String name = '',
  int greetingDays = 3,
}) {
  DateTime day(DateTime t) => DateTime(t.year, t.month, t.day);
  final today = day(now);
  final practiceDays = {for (final p in practiced) day(p)};
  final practicedToday = practiceDays.contains(today);

  // A streak counts back from today, or from yesterday while today is still
  // to do, so "at risk" means it is alive but today is not done yet.
  var streak = 0;
  var cursor = practicedToday ? today : today.subtract(const Duration(days: 1));
  while (practiceDays.contains(cursor)) {
    streak++;
    cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
  }

  final plans = <ReminderPlan>[];
  final cardList = cards.toList();

  for (var offset = 0; offset < days; offset++) {
    final d = DateTime(today.year, today.month, today.day + offset);
    final at = DateTime(d.year, d.month, d.day, minutes ~/ 60, minutes % 60);
    if (!at.isAfter(now)) continue;
    if (offset == 0 && practicedToday) continue;
    final due = cardList.where((c) => c.isDue(at)).length;
    final cardLine = due == 0
        ? null
        : '${_count(due, 'flashcard')} ${due == 1 ? 'is' : 'are'} waiting';
    if (streak > 0) {
      plans.add(
        ReminderPlan(
          id: _studyId + offset,
          when: at,
          title: offset == 0
              ? 'Your $streak-day streak is at risk'
              : 'Keep your streak going',
          body: cardLine == null
              ? 'One short quiz keeps it alive.'
              : '$cardLine. A quick review keeps your streak alive.',
        ),
      );
    } else if (cardLine != null) {
      plans.add(
        ReminderPlan(
          id: _studyId + offset,
          when: at,
          title: 'Time for a quick review',
          body: '$cardLine for review.',
        ),
      );
    }
  }

  final open = assignments.where((a) => a.pending && a.dueAt != null).toList()
    ..sort((a, b) => a.dueAt!.compareTo(b.dueAt!));
  var n = 0;
  for (final a in open) {
    if (n >= _maxAssignments) break;
    final due = a.dueAt!;
    for (final (lead, phrase) in const [
      (Duration(days: 1), 'tomorrow'),
      (Duration(hours: 2), 'in 2 hours'),
    ]) {
      final at = due.subtract(lead);
      if (!at.isAfter(now) || _asleep(at)) continue;
      plans.add(
        ReminderPlan(
          id: _assignmentId + n * 2 + (lead.inHours > 2 ? 0 : 1),
          when: at,
          title: '${a.title} is due $phrase',
          body: a.subject.isEmpty
              ? 'Hand it in before the deadline.'
              : '${a.subject} · hand it in before the deadline.',
        ),
      );
    }
    n++;
  }

  // ───────── Scheduled study sessions ─────────
  final rangeEnd = today.add(Duration(days: days));
  final occurrences = <SessionOccurrence>[];
  for (final s in sessions) {
    occurrences.addAll(s.occurrencesBetween(now, rangeEnd, now: now));
  }
  occurrences.sort((a, b) => a.startDateTime.compareTo(b.startDateTime));

  var sessIdx = 0;
  for (final occ in occurrences) {
    if (sessIdx >= _maxSessions) break;
    if (occ.isCompleted || occ.isSkipped) continue;

    // 1) Lead reminder (e.g. 15 minutes before)
    final leadMins = occ.session.reminderMinutes;
    if (leadMins != null && leadMins > 0) {
      final leadAt = occ.startDateTime.subtract(Duration(minutes: leadMins));
      if (leadAt.isAfter(now) && !_asleep(leadAt)) {
        plans.add(
          ReminderPlan(
            id: _sessionId + sessIdx * 2,
            when: leadAt,
            title: '${occ.subject} study session in $leadMins min',
            body: occ.session.title.isNotEmpty
                ? occ.session.title
                : 'Scheduled for ${occ.time} (${occ.durationMinutes} min).',
          ),
        );
      }
    }

    // 2) Starting now notification
    final startAt = occ.startDateTime;
    if (startAt.isAfter(now) && !_asleep(startAt)) {
      plans.add(
        ReminderPlan(
          id: _sessionId + sessIdx * 2 + 1,
          when: startAt,
          title: '${occ.subject} session starting now',
          body: occ.session.title.isNotEmpty
              ? occ.session.title
              : 'Time to study ${occ.subject} (${occ.durationMinutes} min).',
        ),
      );
    }
    sessIdx++;
  }

  // ───────── Good morning / good evening ─────────
  if (greetings) {
    final nudges = [
      for (final p in plans)
        if (p.id >= _studyId && p.id < _assignmentId) p.when,
    ];
    bool nearNudge(DateTime t) =>
        nudges.any((n) => n.difference(t).abs() < const Duration(hours: 2));

    for (var offset = 0; offset < greetingDays; offset++) {
      final d = DateTime(today.year, today.month, today.day + offset);
      // Rotates the line by day so it isn't the same text every morning.
      final pick = d.difference(DateTime(2000)).inDays;

      final morning = DateTime(d.year, d.month, d.day, _morningHour);
      if (morning.isAfter(now) && !nearNudge(morning)) {
        final due = cardList.where((c) => c.isDue(morning)).length;
        plans.add(
          ReminderPlan(
            id: _greetingId + offset * 2,
            when: morning,
            title: greetingWithName(morning, name),
            body: due > 0
                ? '${_count(due, 'flashcard')} ${due == 1 ? 'is' : 'are'} '
                      'ready. A short review is a great start to the day.'
                : _morningLines[pick % _morningLines.length],
          ),
        );
      }

      final evening = DateTime(d.year, d.month, d.day, _eveningHour);
      if (evening.isAfter(now) && !nearNudge(evening)) {
        plans.add(
          ReminderPlan(
            id: _greetingId + offset * 2 + 1,
            when: evening,
            title: greetingWithName(evening, name),
            body: offset == 0 && practicedToday
                ? 'Nice work today. Rest well and pick it up tomorrow.'
                : _eveningLines[pick % _eveningLines.length],
          ),
        );
      }
    }
  }

  plans.sort((a, b) => a.when.compareTo(b.when));
  return plans;
}

const _studyId = 1000;
const _assignmentId = 2000;
const _sessionId = 3000;
const _greetingId = 4000;
const _morningHour = 8;
const _eveningHour = 18;

const _morningLines = [
  'A few focused minutes now make the whole day easier.',
  'Fresh mind, fresh start. What will you learn today?',
  'Start small: one quick quiz is enough to get going.',
];

const _eveningLines = [
  'How did today go? A 5-minute review helps it stick.',
  'Wind down with a few flashcards before bed.',
  'One short quiz tonight keeps your learning on track.',
];
const _maxAssignments = 12;
const _maxSessions = 20;

/// Nobody wants a buzz in the middle of the night.
bool _asleep(DateTime t) => t.hour < 7 || t.hour >= 22;

String _count(int n, String noun) => n == 1 ? '1 $noun' : '$n ${noun}s';
