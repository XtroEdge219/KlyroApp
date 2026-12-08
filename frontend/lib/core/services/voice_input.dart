import 'package:speech_to_text/speech_to_text.dart';

/// How a [VoiceInput.start] call went.
enum VoiceStart {
  /// The microphone is open; words arrive through `onWords`.
  listening,

  /// The user (or the browser) refused the microphone or speech recognition.
  denied,

  /// No speech recognizer here (old browser, no Google app on Android, …).
  unavailable,
}

/// Speech-to-text for typing by voice (Study Chat's microphone button).
/// Swappable so tests never touch the plugin.
abstract class VoiceInput {
  /// Opens the microphone. [onWords] gets the whole transcript so far each time
  /// it changes (`isFinal` once recognition settled); [onDone] runs once when
  /// listening ends on its own (silence, time limit, error) or after [stop].
  /// [localeId] picks the language (`en_US`, `ur_PK`; null = the device's) and
  /// [pauseFor] how much silence ends the turn. [onLevel] gets the raw input
  /// loudness while listening (platform-specific scale; none on the web).
  Future<VoiceStart> start({
    required void Function(String words, bool isFinal) onWords,
    void Function()? onDone,
    void Function(double level)? onLevel,
    String? localeId,
    Duration pauseFor = const Duration(seconds: 4),
  });

  /// Stops listening and keeps what was heard so far.
  Future<void> stop();

  /// Stops listening and throws the transcript away.
  Future<void> cancel();

  bool get isListening;

  static VoiceInput instance = PlatformVoiceInput();
}

/// [VoiceInput] on the device's own recognizer (`speech_to_text`): Siri's
/// engine on iOS, Google's on Android, the Web Speech API in Chrome/Edge/Safari.
class PlatformVoiceInput implements VoiceInput {
  final SpeechToText _speech = SpeechToText();
  bool _ready = false;
  bool _listening = false;
  String? _lastError;
  void Function()? _onDone;

  static const _deniedErrors = {
    'error_permission',
    'error_insufficient_permissions',
    'not-allowed',
    'service-not-allowed',
  };

  void _finish() {
    _listening = false;
    final done = _onDone;
    _onDone = null;
    done?.call();
  }

  Future<bool> _init() async {
    if (_ready) return true;
    try {
      _ready = await _speech.initialize(
        onError: (e) {
          _lastError = e.errorMsg;
          if (e.permanent) _finish();
        },
        // "done" comes after the final words ("notListening" can come before).
        onStatus: (status) {
          if (status == SpeechToText.doneStatus) _finish();
        },
      );
    } catch (_) {
      _ready = false;
    }
    return _ready;
  }

  @override
  bool get isListening => _listening;

  @override
  Future<VoiceStart> start({
    required void Function(String words, bool isFinal) onWords,
    void Function()? onDone,
    void Function(double level)? onLevel,
    String? localeId,
    Duration pauseFor = const Duration(seconds: 4),
  }) async {
    _lastError = null;
    if (!await _init()) {
      return _deniedErrors.contains(_lastError)
          ? VoiceStart.denied
          : VoiceStart.unavailable;
    }
    _onDone = onDone;
    _listening = true;
    try {
      await _speech.listen(
        onResult: (r) => onWords(r.recognizedWords, r.finalResult),
        onSoundLevelChange: onLevel,
        listenOptions: SpeechListenOptions(
          partialResults: true,
          cancelOnError: true,
          listenMode: ListenMode.dictation,
          listenFor: const Duration(minutes: 1),
          pauseFor: pauseFor,
          localeId: localeId,
        ),
      );
    } catch (_) {
      _listening = false;
      _onDone = null;
      return _deniedErrors.contains(_lastError)
          ? VoiceStart.denied
          : VoiceStart.unavailable;
    }
    return VoiceStart.listening;
  }

  @override
  Future<void> stop() async {
    try {
      await _speech.stop();
    } catch (_) {}
    _finish();
  }

  @override
  Future<void> cancel() async {
    _onDone = null;
    try {
      await _speech.cancel();
    } catch (_) {}
    _listening = false;
  }
}
