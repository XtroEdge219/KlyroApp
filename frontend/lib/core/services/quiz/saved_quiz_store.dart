import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/models.dart';

/// Where saved quizzes live between launches.
abstract class SavedQuizStore {
  Future<List<SavedQuiz>> load();
  Future<void> save(List<SavedQuiz> quizzes);
}

class PrefsSavedQuizStore implements SavedQuizStore {
  static const _key = 'saved_quizzes_v1';

  @override
  Future<List<SavedQuiz>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      final out = <SavedQuiz>[];
      for (final e in list) {
        try {
          out.add(SavedQuiz.fromJson((e as Map).cast<String, Object?>()));
        } catch (_) {
          // Skip a damaged entry rather than losing every saved quiz.
        }
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> save(List<SavedQuiz> quizzes) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode([for (final q in quizzes) q.toJson()]),
    );
  }
}

class MemorySavedQuizStore implements SavedQuizStore {
  List<SavedQuiz> stored;
  MemorySavedQuizStore([this.stored = const []]);

  @override
  Future<List<SavedQuiz>> load() async => List.of(stored);

  @override
  Future<void> save(List<SavedQuiz> quizzes) async => stored = List.of(quizzes);
}
