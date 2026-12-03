import 'package:flutter_tts/flutter_tts.dart';

/// Reads text aloud. Swappable so tests don't need a platform speech engine.
abstract class SpeechService {
  /// Starts speaking [text]; [onDone] fires when it finishes, is stopped or
  /// fails. Returns false when this device can't speak.
  Future<bool> speak(String text, {required void Function() onDone});

  Future<void> stop();

  static SpeechService instance = PlatformSpeechService();
}

class PlatformSpeechService implements SpeechService {
  FlutterTts? _tts;
  void Function()? _onDone;

  FlutterTts _engine() {
    final existing = _tts;
    if (existing != null) return existing;
    final tts = FlutterTts();
    void finished() {
      final done = _onDone;
      _onDone = null;
      done?.call();
    }

    tts.setCompletionHandler(finished);
    tts.setCancelHandler(finished);
    tts.setErrorHandler((_) => finished());
    return _tts = tts;
  }

  @override
  Future<bool> speak(String text, {required void Function() onDone}) async {
    try {
      final tts = _engine();
      // A new request replaces whatever is being read.
      final previous = _onDone;
      _onDone = null;
      previous?.call();
      await tts.stop();
      _onDone = onDone;
      await tts.setLanguage('en-US');
      await tts.setSpeechRate(0.5);
      final result = await tts.speak(text);
      if (result == 1 || result == true) return true;
      _onDone = null;
      return false;
    } catch (_) {
      _onDone = null;
      return false;
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _tts?.stop();
    } catch (_) {
      // Nothing was speaking.
    }
    final done = _onDone;
    _onDone = null;
    done?.call();
  }
}
