/// Time-of-day greeting shared by the Home screens and the daily greeting
/// notifications, so the app never says "Good morning" in one place and
/// "Good afternoon" in another at the same moment.
///
/// 05:00–11:59 morning, 12:00–16:59 afternoon, 17:00–04:59 evening.
String greetingFor(DateTime t) {
  final h = t.hour;
  if (h >= 5 && h < 12) return 'Good morning';
  if (h >= 12 && h < 17) return 'Good afternoon';
  return 'Good evening';
}

/// "Good morning, Amir", or just "Good morning" when there is no name yet.
String greetingWithName(DateTime t, String name) {
  final first = name.trim();
  return first.isEmpty ? greetingFor(t) : '${greetingFor(t)}, $first';
}

/// The next moment the greeting (or the date) changes: 05:00, 12:00, 17:00 or
/// midnight, whichever comes first after [t].
DateTime nextGreetingChange(DateTime t) {
  for (final h in const [5, 12, 17]) {
    final at = DateTime(t.year, t.month, t.day, h);
    if (at.isAfter(t)) return at;
  }
  return DateTime(t.year, t.month, t.day + 1);
}
