/// The daily study target a student picks (minutes per day, saved on the profile).
class StudyTarget {
  StudyTarget._();

  /// Choices offered in onboarding and Profile › Study.
  static const options = [15, 30, 60, 120];

  static const fallback = 30;

  /// 15 → "15 min", 60 → "1 hr", 90 → "1 hr 30 min", 0 → "Not set".
  static String label(int minutes) {
    if (minutes <= 0) return 'Not set';
    if (minutes < 60) return '$minutes min';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '$h hr' : '$h hr $m min';
  }

  /// "About 3 hr 30 min a week" for a daily target.
  static String weekly(int minutes) =>
      minutes <= 0 ? '' : 'About ${label(minutes * 7)} a week';
}
