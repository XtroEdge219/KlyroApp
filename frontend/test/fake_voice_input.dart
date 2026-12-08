import 'package:studybuddy/core/services/voice_input.dart';

/// Stands in for the speech recognizer: [start] answers with [result]; tests
/// "speak" with [say] and end the session with [finish].
class FakeVoiceInput implements VoiceInput {
  VoiceStart result;
  int started = 0;
  int stopped = 0;

  /// The language the last [start] asked for.
  String? localeId;
  bool _listening = false;
  void Function(String words, bool isFinal)? _onWords;
  void Function()? _onDone;
  void Function(double level)? _onLevel;

  FakeVoiceInput({this.result = VoiceStart.listening});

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
    started++;
    this.localeId = localeId;
    if (result != VoiceStart.listening) return result;
    _listening = true;
    _onWords = onWords;
    _onDone = onDone;
    _onLevel = onLevel;
    return result;
  }

  /// The recognizer heard [words] (the whole transcript so far).
  void say(String words, {bool isFinal = false}) =>
      _onWords?.call(words, isFinal);

  /// The microphone picked up sound this loud.
  void level(double value) => _onLevel?.call(value);

  /// Listening ended on its own (silence).
  void finish() {
    _listening = false;
    final done = _onDone;
    _onDone = null;
    _onWords = null;
    _onLevel = null;
    done?.call();
  }

  @override
  Future<void> stop() async {
    stopped++;
    finish();
  }

  @override
  Future<void> cancel() async {
    _listening = false;
    _onDone = null;
    _onWords = null;
    _onLevel = null;
  }
}
