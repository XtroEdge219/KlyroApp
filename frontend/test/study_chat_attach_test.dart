import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:studybuddy/core/services/library/scan_camera.dart';
import 'package:studybuddy/core/services/permissions/device_permissions.dart';
import 'package:studybuddy/core/services/quiz/ai_settings.dart';
import 'package:studybuddy/core/services/quiz/mcq_generation.dart';
import 'package:studybuddy/core/services/quiz/quiz_pipeline.dart';
import 'package:studybuddy/core/services/quiz/quiz_services.dart';
import 'package:studybuddy/core/services/quiz/quiz_source_file.dart';
import 'package:studybuddy/core/services/quiz/text_extraction.dart';
import 'package:studybuddy/core/services/voice_input.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/screens/student/student_home_and_chat.dart';

import 'fake_permissions.dart';
import 'fake_voice_input.dart';
import 'test_helpers.dart';

const _notes =
    'Photons are packets of light. Each photon carries energy E = hf, where h '
    'is the Planck constant and f is the frequency of the light.';

Uint8List _pdf() =>
    Uint8List.fromList([...'%PDF-1.7\n'.codeUnits, ...List.filled(64, 0x20)]);

/// A decodable photo, so the page editor can show and process it.
Uint8List _photo() {
  final image = img.Image(width: 60, height: 80);
  for (var y = 0; y < 80; y++) {
    for (var x = 0; x < 60; x++) {
      final v = ((x ~/ 6 + y ~/ 8) % 2 == 0) ? 40 : 215;
      image.setPixelRgb(x, y, v, v, v);
    }
  }
  return Uint8List.fromList(img.encodeJpg(image));
}

class _Picker implements QuizFilePicker {
  final List<PickedQuizFile> next;
  int opened = 0;
  _Picker(this.next);

  @override
  Future<List<PickedQuizFile>> pick({
    int maxFiles = QuizFileLimits.maxFiles,
  }) async {
    opened++;
    return next;
  }
}

class _Camera implements ScanCamera {
  int shots;
  int opened = 0;
  _Camera(this.shots);

  @override
  Future<PickedQuizFile?> capture({
    required int page,
    ScanSource source = ScanSource.camera,
  }) async {
    opened++;
    if (shots <= 0) return null;
    shots--;
    return PickedQuizFile.memory('camera.jpg', _photo());
  }

  @override
  Future<List<PickedQuizFile>> pickFromGallery({
    required int firstPage,
    required int limit,
  }) async {
    opened++;
    if (shots <= 0) return const [];
    shots--;
    return [PickedQuizFile.memory('library.jpg', _photo())];
  }

  @override
  Future<PickedQuizFile?> recoverLost({int page = 1}) async => null;
}

/// Reads every file as [_notes].
class _Extractor extends DocumentTextExtractor {
  final List<String> read = [];

  @override
  Future<ExtractedSource> extract(QuizSourceFile file) async {
    read.add(file.name);
    return ExtractedSource(
      name: file.name,
      text: _notes,
      pages: 1,
      usedOcr: file.kind == QuizFileKind.image,
    );
  }
}

class _Rig {
  final AppState state;
  final _Picker picker;
  final _Camera camera;
  final _Extractor extractor;
  _Rig(this.state, this.picker, this.camera, this.extractor);
}

/// The chat for document d1, with fake files, camera and text reading.
/// [ai] false leaves no way to read photos.
Future<_Rig> _pump(
  WidgetTester tester, {
  List<PickedQuizFile> files = const [],
  int shots = 0,
  bool ai = true,
}) async {
  final picker = _Picker(files);
  final camera = _Camera(shots);
  final extractor = _Extractor();
  final services = QuizServices(
    picker: picker,
    camera: camera,
    aiSettings: AiSettingsController(
      initial: const AiSettings(baseUrl: '', apiKey: '', model: ''),
    ),
    pipelineOverride: ai
        ? () => QuizPipeline(
            extractor: extractor,
            generator: OfflineMcqGenerator(),
          )
        : null,
  );
  final state = await pumpApp(
    tester,
    QuizServicesScope(
      services: services,
      child: const AiStudyChatScreen(docId: 'd1'),
    ),
  );
  return _Rig(state, picker, camera, extractor);
}

Future<void> _settleToasts(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 4));
}

String _field(WidgetTester tester) =>
    tester.widget<CupertinoTextField>(find.byType(CupertinoTextField)).controller!.text;

void main() {
  group('Attach to chat', () {
    testWidgets('a file is read, shown as a chip and sent with the question', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        files: [PickedQuizFile.memory('Light notes.pdf', _pdf())],
      );
      await tester.tap(find.bySemanticsLabel('Attach a file'));
      await tester.pumpAndSettle();
      expect(find.text('Attach to chat'), findsOneWidget);
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();

      expect(rig.picker.opened, 1);
      expect(rig.extractor.read, ['Light notes.pdf']);
      expect(find.text('1 page read · ask anything about it'), findsOneWidget);
      // Not added to the library.
      expect(rig.state.docs.where((d) => d.title == 'Light notes'), isEmpty);

      await tester.enterText(
        find.byType(CupertinoTextField),
        'What energy does a photon carry?',
      );
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Send message'));
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();

      final sent = rig.state.chatFor('d1').first.text;
      expect(sent, startsWith('Attached: '));
      expect(sent, endsWith('What energy does a photon carry?'));
      expect(find.text('1 page read · ask anything about it'), findsNothing);
      expect(rig.state.chatFor('d1'), hasLength(2));
      expect(find.bySemanticsLabel(RegExp('^Attachment ')), findsOneWidget);
    });

    testWidgets('an empty box still sends the attachment', (tester) async {
      final rig = await _pump(
        tester,
        files: [PickedQuizFile.memory('Light notes.pdf', _pdf())],
      );
      await tester.tap(find.bySemanticsLabel('Attach a file'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Send message'));
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();
      expect(
        rig.state.chatFor('d1').first.text,
        endsWith('Explain what this file is about.'),
      );
    });

    testWidgets('the attachment can be removed before sending', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        files: [PickedQuizFile.memory('Light notes.pdf', _pdf())],
      );
      await tester.tap(find.bySemanticsLabel('Attach a file'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Remove attachment'));
      await tester.pumpAndSettle();
      expect(find.text('1 page read · ask anything about it'), findsNothing);
      expect(rig.state.chatFor('d1'), isEmpty);
    });

    testWidgets('a wrong file type is refused with a reason', (tester) async {
      final rig = await _pump(
        tester,
        files: [
          PickedQuizFile.memory('notes.docx', Uint8List.fromList([1, 2, 3])),
        ],
      );
      await tester.tap(find.bySemanticsLabel('Attach a file'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      expect(rig.extractor.read, isEmpty);
      expect(find.text('1 page read · ask anything about it'), findsNothing);
      await _settleToasts(tester);
    });
  });

  group('Scan with camera', () {
    testWidgets('takes a photo, edits it and attaches its text', (
      tester,
    ) async {
      final rig = await _pump(tester, shots: 1);
      await tester.tap(find.bySemanticsLabel('Scan with camera'));
      await tester.pumpAndSettle();
      expect(rig.camera.opened, 1);
      expect(find.text('Scan for chat'), findsOneWidget);
      await tester.tap(find.text('Attach photo'));
      await tester.pumpAndSettle();

      expect(rig.extractor.read, ['Scan.jpg']);
      expect(find.text('1 page read · ask anything about it'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Send message'));
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();
      expect(
        rig.state.chatFor('d1').first.text,
        endsWith('Explain this photo and solve any questions in it.'),
      );
    });

    testWidgets('without AI it explains instead of opening the camera', (
      tester,
    ) async {
      final rig = await _pump(tester, shots: 1, ai: false);
      await tester.tap(find.bySemanticsLabel('Scan with camera'));
      await tester.pump();
      expect(rig.camera.opened, 0);
      expect(find.textContaining('Reading photos needs AI'), findsOneWidget);
      await _settleToasts(tester);
    });

    testWidgets('a refused camera permission says how to allow it', (
      tester,
    ) async {
      final saved = DevicePermissions.instance;
      DevicePermissions.instance = FakeDevicePermissions(allow: false);
      addTearDown(() => DevicePermissions.instance = saved);
      final rig = await _pump(tester, shots: 1);
      await tester.tap(find.bySemanticsLabel('Scan with camera'));
      await tester.pumpAndSettle();
      expect(find.text('Camera is off'), findsOneWidget);
      expect(rig.camera.opened, 0);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
    });
  });

  group('Voice input', () {
    late FakeVoiceInput voice;
    setUp(() => VoiceInput.instance = voice = FakeVoiceInput());

    testWidgets('spoken words fill the box until stopped', (tester) async {
      await _pump(tester);
      await tester.tap(find.bySemanticsLabel('Voice input'));
      await tester.pumpAndSettle();
      expect(voice.started, 1);
      expect(find.bySemanticsLabel('Stop voice input'), findsOneWidget);
      // The field takes the whole row and shows a short one-line prompt.
      expect(find.text('Listening…'), findsOneWidget);
      expect(find.bySemanticsLabel('Attach a file'), findsNothing);
      expect(find.bySemanticsLabel('Scan with camera'), findsNothing);

      voice.say('what is a');
      await tester.pump();
      voice.say('what is a photon');
      await tester.pump();
      expect(_field(tester), 'what is a photon');

      await tester.tap(find.bySemanticsLabel('Stop voice input'));
      await tester.pumpAndSettle();
      expect(voice.stopped, 1);
      expect(find.bySemanticsLabel('Voice input'), findsOneWidget);
      expect(find.bySemanticsLabel('Attach a file'), findsOneWidget);
      expect(_field(tester), 'what is a photon');
    });

    testWidgets('silence ends listening and keeps typed text in front', (
      tester,
    ) async {
      await _pump(tester);
      await tester.enterText(find.byType(CupertinoTextField), 'Explain');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Voice input'));
      await tester.pumpAndSettle();
      voice.say('photons', isFinal: true);
      voice.finish();
      await tester.pumpAndSettle();
      expect(_field(tester), 'Explain photons');
      expect(find.bySemanticsLabel('Voice input'), findsOneWidget);
    });

    testWidgets('a refused microphone says how to allow it', (tester) async {
      final saved = DevicePermissions.instance;
      DevicePermissions.instance = FakeDevicePermissions(allow: false);
      addTearDown(() => DevicePermissions.instance = saved);
      await _pump(tester);
      await tester.tap(find.bySemanticsLabel('Voice input'));
      await tester.pumpAndSettle();
      expect(find.text('Microphone is off'), findsOneWidget);
      expect(voice.started, 0);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
    });

    testWidgets('speech recognition refused by the system', (tester) async {
      VoiceInput.instance = voice = FakeVoiceInput(result: VoiceStart.denied);
      await _pump(tester);
      await tester.tap(find.bySemanticsLabel('Voice input'));
      await tester.pumpAndSettle();
      expect(find.text('Microphone is off'), findsOneWidget);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
    });

    testWidgets('no recognizer on the device is explained', (tester) async {
      VoiceInput.instance = voice = FakeVoiceInput(
        result: VoiceStart.unavailable,
      );
      await _pump(tester);
      await tester.tap(find.bySemanticsLabel('Voice input'));
      await tester.pump();
      expect(find.textContaining('Voice input isn’t available'), findsOneWidget);
      await _settleToasts(tester);
    });
  });
}
