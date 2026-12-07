import 'package:studybuddy/core/services/voice_input.dart';

/// Stands in for the speech recognizer: [start] answers with [result]; tests
/// "speak" with [say] and end the session with [finish].
class FakeVoiceInput implements VoiceInput {
  VoiceStart result;
  int started = 0;
  int stopped = 0;
  bool _listening = false;
  void Function(String words, bool isFinal)? _onWords;
  void Function()? _onDone;

  FakeVoiceInput({this.result = VoiceStart.listening});

  @override
  bool get isListening => _listening;

  @override
  Future<VoiceStart> start({
    required void Function(String words, bool isFinal) onWords,
    void Function()? onDone,
  }) async {
    started++;
    if (result != VoiceStart.listening) return result;
    _listening = true;
    _onWords = onWords;
    _onDone = onDone;
    return result;
  }

  /// The recognizer heard [words] (the whole transcript so far).
  void say(String words, {bool isFinal = false}) => _onWords?.call(words, isFinal);

  /// Listening ended on its own (silence).
  void finish() {
    _listening = false;
    final done = _onDone;
    _onDone = null;
    _onWords = null;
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
  }
}
