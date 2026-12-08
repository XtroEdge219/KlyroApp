import 'package:flutter_tts/flutter_tts.dart';

/// Reads text aloud. Swappable so tests don't need a platform speech engine.
abstract class SpeechService {
  /// Starts speaking [text]; [onDone] fires when it finishes, is stopped or
  /// fails. Returns false when this device can't speak.
  Future<bool> speak(String text, {required void Function() onDone});

  Future<void> stop();

  static SpeechService instance = PlatformSpeechService();

  /// Reading speed for the next [speak]: 0.5 is normal, lower is slower.
  static double rate = 0.5;
}

class PlatformSpeechService implements SpeechService {
  FlutterTts? _tts;
  void Function()? _onDone;

  static final _arabicScript = RegExp(r'[؀-ۿ]');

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
      // Urdu script needs an Urdu voice; an English one reads nothing.
      var language = 'en-US';
      if (_arabicScript.hasMatch(text)) {
        try {
          if (await tts.isLanguageAvailable('ur-PK') == true) {
            language = 'ur-PK';
          }
        } catch (_) {}
      }
      await tts.setLanguage(language);
      await tts.setSpeechRate(SpeechService.rate);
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
