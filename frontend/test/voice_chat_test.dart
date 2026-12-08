import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:studybuddy/core/services/permissions/device_permissions.dart';
import 'package:studybuddy/core/services/speech_service.dart';
import 'package:studybuddy/core/services/voice_input.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/screens/student/student_home_and_chat.dart';
import 'package:studybuddy/screens/student/voice_chat_screen.dart';

import 'fake_permissions.dart';
import 'fake_voice_input.dart';
import 'test_helpers.dart';

class _FakeSpeech implements SpeechService {
  final bool available;
  final List<String> spoken = [];
  int stops = 0;
  void Function()? _done;

  _FakeSpeech({this.available = true});

  bool get speaking => _done != null;

  /// Reading aloud reached the end.
  void finish() {
    final d = _done;
    _done = null;
    d?.call();
  }

  @override
  Future<bool> speak(String text, {required void Function() onDone}) async {
    if (!available) return false;
    spoken.add(text);
    _done = onDone;
    return true;
  }

  @override
  Future<void> stop() async {
    stops++;
    finish();
  }
}

Future<AppState> _openChat(WidgetTester tester) =>
    pumpApp(tester, const AiStudyChatScreen(docId: 'd1'));

/// The voice screen animates without end, so step the clock instead of settling.
Future<void> _step(WidgetTester tester, [int times = 4]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

Future<void> _startVoiceChat(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel('Start voice chat'));
  await _step(tester);
}

/// Says [words], lets the pause end the turn and waits for the offline answer.
Future<void> _ask(
  WidgetTester tester,
  FakeVoiceInput voice,
  String words,
) async {
  voice.say(words, isFinal: true);
  await tester.pump();
  voice.finish();
  await tester.pump();
  await _step(tester);
}

void main() {
  group('speakableText', () {
    test('drops markdown and LaTeX and reads maths as words', () {
      final s = speakableText(
        '## Answer\n**x = 2**\n- Step 1: 2x + 3 = 7 -> 2x = 4\n'
        r'- Area: \frac{1}{2} b h, and r^2',
      );
      expect(s, isNot(contains('*')));
      expect(s, isNot(contains('#')));
      expect(s, isNot(contains(r'\')));
      expect(s, contains('1 over 2'));
      expect(s, contains('r squared'));
      expect(s, contains('Answer. x = 2. Step 1'));
    });

    test('long answers stop at a sentence and point to the chat', () {
      final long = List.filled(60, 'Photons carry energy.').join(' ');
      final s = speakableText(long, max: 200);
      expect(s.length, lessThan(260));
      expect(s, endsWith('The rest is written in the chat.'));
      expect(s, contains('energy. The rest'));
    });

    test('Urdu answers get an Urdu pointer', () {
      final long = List.filled(40, 'فوٹون روشنی کا ذرہ ہے۔').join(' ');
      expect(
        speakableText(long, max: 120),
        endsWith('باقی جواب چیٹ میں لکھا ہے۔'),
      );
    });
  });

  group('Voice chat', () {
    late FakeVoiceInput voice;
    late _FakeSpeech speech;
    late SpeechService savedSpeech;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      VoiceInput.instance = voice = FakeVoiceInput();
      savedSpeech = SpeechService.instance;
      SpeechService.instance = speech = _FakeSpeech();
    });
    tearDown(() => SpeechService.instance = savedSpeech);

    testWidgets('an empty box offers voice chat, typing brings Send back', (
      tester,
    ) async {
      await _openChat(tester);
      expect(find.bySemanticsLabel('Start voice chat'), findsOneWidget);
      expect(find.bySemanticsLabel('Send message'), findsNothing);
      await tester.enterText(find.byType(CupertinoTextField), 'Hi');
      await tester.pump();
      expect(find.bySemanticsLabel('Send message'), findsOneWidget);
      expect(find.bySemanticsLabel('Start voice chat'), findsNothing);
    });

    testWidgets('listen → answer in the chat → read aloud → listen again', (
      tester,
    ) async {
      final state = await _openChat(tester);
      await _startVoiceChat(tester);
      expect(find.text('Listening…'), findsOneWidget);
      expect(voice.started, 1);
      expect(voice.localeId, 'en_US');

      voice.say('explain');
      await tester.pump();
      expect(find.text('explain'), findsOneWidget);

      voice.say('Explain superposition', isFinal: true);
      voice.finish();
      await tester.pump();
      expect(find.text('Thinking…'), findsOneWidget);
      expect(find.bySemanticsLabel('Thinking'), findsOneWidget);

      await _step(tester);
      final chat = state.chatFor('d1');
      expect(chat, hasLength(2));
      expect(chat.first.fromUser, isTrue);
      expect(chat.first.text, 'Explain superposition');
      expect(chat.last.text, contains('superposition'));

      expect(find.text('Speaking…'), findsOneWidget);
      expect(speech.spoken, hasLength(1));
      expect(speech.spoken.single, contains('superposition'));
      expect(find.text('Saved in your chat'), findsOneWidget);

      speech.finish();
      await _step(tester, 1);
      expect(find.text('Listening…'), findsOneWidget);
      expect(voice.started, 2);

      // End returns to the chat, where both turns are written.
      await tester.tap(find.bySemanticsLabel('End voice chat'));
      await _step(tester);
      expect(find.byType(VoiceChatScreen), findsNothing);
      // The chat scrolls to the answer, so the question may sit above the fold.
      expect(
        find.text('Explain superposition', skipOffstage: false),
        findsOneWidget,
      );
      expect(voice.isListening, isFalse);
    });

    testWidgets('tapping while it speaks interrupts and listens', (
      tester,
    ) async {
      await _openChat(tester);
      await _startVoiceChat(tester);
      await _ask(tester, voice, 'Explain superposition');
      expect(speech.speaking, isTrue);

      await tester.tap(find.bySemanticsLabel('Interrupt'));
      await _step(tester, 1);
      expect(speech.stops, greaterThan(0));
      expect(find.text('Listening…'), findsOneWidget);
      expect(voice.started, 2);

      await tester.tap(find.bySemanticsLabel('End voice chat'));
      await _step(tester);
    });

    testWidgets('silence pauses instead of sending an empty question', (
      tester,
    ) async {
      final state = await _openChat(tester);
      await _startVoiceChat(tester);
      voice.finish();
      await _step(tester, 1);
      expect(find.text('Paused'), findsOneWidget);
      expect(find.textContaining('I didn’t catch that'), findsOneWidget);
      expect(state.chatFor('d1'), isEmpty);

      await tester.tap(find.bySemanticsLabel('Start talking'));
      await _step(tester, 1);
      expect(voice.started, 2);
      expect(find.text('Listening…'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('End voice chat'));
      await _step(tester);
    });

    testWidgets('muted: the answer is only shown, the mic waits for a tap', (
      tester,
    ) async {
      await _openChat(tester);
      await _startVoiceChat(tester);
      await tester.tap(find.bySemanticsLabel('Mute read aloud'));
      await tester.pump();
      expect(find.bySemanticsLabel('Turn read aloud on'), findsOneWidget);

      await _ask(tester, voice, 'Explain superposition');
      expect(speech.spoken, isEmpty);
      expect(find.text('Paused'), findsOneWidget);
      expect(find.textContaining('Read aloud is off'), findsOneWidget);
      expect(voice.started, 1);

      await tester.tap(find.bySemanticsLabel('End voice chat'));
      await _step(tester);
    });

    testWidgets('a device that cannot speak still shows the answer', (
      tester,
    ) async {
      SpeechService.instance = speech = _FakeSpeech(available: false);
      await _openChat(tester);
      await _startVoiceChat(tester);
      await _ask(tester, voice, 'Explain superposition');
      expect(find.textContaining('can’t read answers aloud'), findsOneWidget);
      expect(find.text('Saved in your chat'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('End voice chat'));
      await _step(tester);
    });

    testWidgets('Urdu (in voice settings) restarts listening in Urdu and is '
        'remembered', (tester) async {
      await _openChat(tester);
      await _startVoiceChat(tester);
      // The language lives in the settings sheet, not the header.
      expect(find.text('اردو'), findsNothing);
      await tester.tap(find.bySemanticsLabel('Voice settings'));
      await _step(tester, 2);
      await tester.tap(find.text('اردو'));
      await _step(tester, 2);
      expect(voice.started, 2);
      expect(voice.localeId, 'ur_PK');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('voice_chat_locale_v1'), 'ur_PK');
      await tester.tap(find.text('Done'));
      await _step(tester, 2);
      expect(find.text('مثال کے طور پر کہیں:'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('End voice chat'));
      await _step(tester);
    });

    testWidgets(
      'a suggestion asks without speaking and shows in the transcript',
      (tester) async {
        final state = await _openChat(tester);
        await _startVoiceChat(tester);
        expect(find.text('Try saying something like:'), findsOneWidget);

        await tester.tap(find.text('Summarize this document'));
        await _step(tester);
        // The open microphone was dropped, and the question went to the chat.
        expect(voice.isListening, isFalse);
        expect(state.chatFor('d1').first.text, 'Summarize this document');
        expect(find.text('Speaking…'), findsOneWidget);
        expect(find.text('Try saying something like:'), findsNothing);

        await tester.tap(find.bySemanticsLabel('Show transcript, 1 questions'));
        await _step(tester, 1);
        expect(find.text('Hide transcript'), findsOneWidget);
        expect(find.text('You'), findsOneWidget);
        expect(find.text('Summarize this document'), findsOneWidget);
        expect(find.text('Saved in your chat'), findsOneWidget);

        await tester.tap(find.bySemanticsLabel('End voice chat'));
        await _step(tester);
      },
    );

    testWidgets('settings: without "Keep listening" the mic waits for a tap', (
      tester,
    ) async {
      await _openChat(tester);
      await _startVoiceChat(tester);
      expect(find.textContaining('Hands-free'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Voice settings'));
      await _step(tester, 2);
      await tester.tap(find.text('Keep listening'));
      await _step(tester, 1);
      await tester.tap(find.text('Slow'));
      await _step(tester, 1);
      expect(SpeechService.rate, 0.4);
      await tester.tap(find.text('Done'));
      await _step(tester, 2);
      expect(find.textContaining('Tap to speak'), findsOneWidget);

      await _ask(tester, voice, 'Explain superposition');
      speech.finish();
      await _step(tester, 1);
      expect(find.text('Paused'), findsOneWidget);
      expect(voice.started, 1);

      // Play again reads the last answer once more.
      await tester.tap(find.bySemanticsLabel('Read the answer again'));
      await _step(tester, 1);
      expect(speech.spoken, hasLength(2));
      expect(find.text('Speaking…'), findsOneWidget);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('voice_chat_hands_free_v1'), isFalse);
      expect(prefs.getDouble('voice_chat_rate_v1'), 0.4);

      await tester.tap(find.bySemanticsLabel('End voice chat'));
      await _step(tester);
      expect(SpeechService.rate, 0.5);
    });

    testWidgets('the voice screen fits a small phone', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _openChat(tester);
      await _startVoiceChat(tester);
      voice.say('What is the difference between speed and velocity?');
      await tester.pump();
      voice.finish();
      await _step(tester);
      await tester.tap(find.bySemanticsLabel('Show transcript, 1 questions'));
      await _step(tester, 1);
      expect(tester.takeException(), isNull);
      await tester.tap(find.bySemanticsLabel('End voice chat'));
      await _step(tester);
    });

    testWidgets('a refused microphone never opens voice chat', (tester) async {
      final saved = DevicePermissions.instance;
      DevicePermissions.instance = FakeDevicePermissions(allow: false);
      addTearDown(() => DevicePermissions.instance = saved);
      await _openChat(tester);
      await tester.tap(find.bySemanticsLabel('Start voice chat'));
      await tester.pumpAndSettle();
      expect(find.text('Microphone is off'), findsOneWidget);
      expect(find.byType(VoiceChatScreen), findsNothing);
      expect(voice.started, 0);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
    });

    testWidgets('no recognizer on the device is explained on the screen', (
      tester,
    ) async {
      VoiceInput.instance = voice = FakeVoiceInput(
        result: VoiceStart.unavailable,
      );
      await _openChat(tester);
      await _startVoiceChat(tester);
      expect(find.text('Paused'), findsOneWidget);
      expect(
        find.textContaining('Speech recognition isn’t available'),
        findsOneWidget,
      );
      await tester.tap(find.bySemanticsLabel('End voice chat'));
      await tester.pumpAndSettle();
      expect(find.byType(VoiceChatScreen), findsNothing);
    });
  });
}
