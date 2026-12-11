import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Where question sets, papers and the question bank live between launches
/// in offline demo mode (signed-in accounts keep them on the server).
abstract class PaperStore {
  Future<List<Map<String, Object?>>> load(String key);
  Future<void> save(String key, List<Map<String, Object?>> rows);

  static const sets = 'question_sets_v1';
  static const papers = 'question_papers_v1';
  static const bank = 'question_bank_v1';
}

class PrefsPaperStore implements PaperStore {
  @override
  Future<List<Map<String, Object?>>> load(String key) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return [];
    try {
      return [
        for (final e in jsonDecode(raw) as List)
          if (e is Map) e.cast<String, Object?>(),
      ];
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> save(String key, List<Map<String, Object?>> rows) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(rows));
  }
}

class MemoryPaperStore implements PaperStore {
  final Map<String, List<Map<String, Object?>>> rows = {};

  @override
  Future<List<Map<String, Object?>>> load(String key) async =>
      List.of(rows[key] ?? const []);

  @override
  Future<void> save(String key, List<Map<String, Object?>> list) async =>
      rows[key] = List.of(list);
}
