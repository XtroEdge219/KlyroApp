import 'package:flutter/cupertino.dart';

import 'app_theme.dart';

/// Subject color definitions for the study calendar, tags, and progress charts.
/// Uses high-contrast, premium iOS Liquid Glass hues that adapt smoothly to dark mode.
class SubjectColor {
  final Color primary;
  final Color lightTint;
  final Color darkTint;
  final Color border;

  const SubjectColor({
    required this.primary,
    required this.lightTint,
    required this.darkTint,
    required this.border,
  });

  Color get fill => AppColors.dark ? darkTint : lightTint;

  static const List<SubjectColor> palette = [
    // 0: Emerald Green (Biology / Science)
    SubjectColor(
      primary: Color(0xFF10B981),
      lightTint: Color(0x1810B981),
      darkTint: Color(0x2810B981),
      border: Color(0x4010B981),
    ),
    // 1: Sapphire Blue (Physics / Technology)
    SubjectColor(
      primary: Color(0xFF3B82F6),
      lightTint: Color(0x183B82F6),
      darkTint: Color(0x283B82F6),
      border: Color(0x403B82F6),
    ),
    // 2: Royal Purple / Violet (Maths / Logic)
    SubjectColor(
      primary: Color(0xFF8B5CF6),
      lightTint: Color(0x188B5CF6),
      darkTint: Color(0x288B5CF6),
      border: Color(0x408B5CF6),
    ),
    // 3: Warm Amber / Sunset (History / Humanities)
    SubjectColor(
      primary: Color(0xFFF59E0B),
      lightTint: Color(0x18F59E0B),
      darkTint: Color(0x28F59E0B),
      border: Color(0x40F59E0B),
    ),
    // 4: Coral Rose (Chemistry / Medicine)
    SubjectColor(
      primary: Color(0xFFF43F5E),
      lightTint: Color(0x18F43F5E),
      darkTint: Color(0x28F43F5E),
      border: Color(0x40F43F5E),
    ),
    // 5: Cyan / Teal (Computer Science / Engineering)
    SubjectColor(
      primary: Color(0xFF06B6D4),
      lightTint: Color(0x1806B6D4),
      darkTint: Color(0x2806B6D4),
      border: Color(0x4006B6D4),
    ),
    // 6: Deep Indigo (Literature / Languages)
    SubjectColor(
      primary: Color(0xFF6366F1),
      lightTint: Color(0x186366F1),
      darkTint: Color(0x286366F1),
      border: Color(0x406366F1),
    ),
    // 7: Magenta / Fuchsia (Arts / Music)
    SubjectColor(
      primary: Color(0xFFD946EF),
      lightTint: Color(0x18D946EF),
      darkTint: Color(0x28D946EF),
      border: Color(0x40D946EF),
    ),
  ];

  /// Resolves a consistent [SubjectColor] for [subjectName].
  /// Matches common subject keywords first, then falls back to list index or hash.
  static SubjectColor forSubject(String subjectName, [List<String>? knownSubjects]) {
    final clean = subjectName.trim().toLowerCase();
    if (clean.contains('bio') || clean.contains('life') || clean.contains('nature')) {
      return palette[0]; // Emerald
    }
    if (clean.contains('phys') || clean.contains('elect') || clean.contains('tech')) {
      return palette[1]; // Sapphire Blue
    }
    if (clean.contains('math') || clean.contains('calc') || clean.contains('stat') || clean.contains('algeb')) {
      return palette[2]; // Violet
    }
    if (clean.contains('chem') || clean.contains('medic') || clean.contains('health')) {
      return palette[4]; // Coral Rose
    }
    if (clean.contains('hist') || clean.contains('geog') || clean.contains('soci') || clean.contains('econ')) {
      return palette[3]; // Amber
    }
    if (clean.contains('cs') || clean.contains('comp') || clean.contains('code') || clean.contains('data')) {
      return palette[5]; // Cyan
    }
    if (clean.contains('eng') || clean.contains('lit') || clean.contains('lang')) {
      return palette[6]; // Indigo
    }

    if (knownSubjects != null && knownSubjects.isNotEmpty) {
      final idx = knownSubjects.indexWhere((s) => s.toLowerCase() == clean);
      if (idx >= 0) return palette[idx % palette.length];
    }

    var hash = 0;
    for (final rune in subjectName.runes) {
      hash = (hash * 31 + rune) & 0x7FFFFFFF;
    }
    return palette[hash % palette.length];
  }
}
