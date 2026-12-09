import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:studybuddy/core/services/api/codec.dart';
import 'package:studybuddy/core/services/library/material_ingest.dart';
import 'package:studybuddy/core/services/library/scan_camera.dart';
import 'package:studybuddy/core/services/permissions/device_permissions.dart';
import 'package:studybuddy/core/services/quiz/ai_settings.dart';
import 'package:studybuddy/core/services/quiz/mcq_generation.dart';
import 'package:studybuddy/core/services/quiz/quiz_errors.dart';
import 'package:studybuddy/core/services/quiz/quiz_pipeline.dart';
import 'package:studybuddy/core/services/quiz/quiz_services.dart';
import 'package:studybuddy/core/services/quiz/quiz_source_file.dart';
import 'package:studybuddy/core/services/quiz/text_extraction.dart';
import 'package:studybuddy/core/services/study_ai.dart';
import 'package:studybuddy/core/services/subscription/plan_catalog.dart';
import 'package:studybuddy/core/services/subscription/subscription_controller.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/core/widgets/glass.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/main.dart';
import 'package:studybuddy/screens/student/student_library_and_upload.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_permissions.dart';

const _bio =
    'Photosynthesis happens in the chloroplast of plant cells. Cells use DNA '
    'and proteins, and every organism relies on mitochondria for energy.';

Uint8List _pdfBytes() =>
    Uint8List.fromList([...'%PDF-1.7\n'.codeUnits, ...List.filled(64, 0x20)]);

PickedQuizFile _pdf(String name) => PickedQuizFile.memory(name, _pdfBytes());

class _Picker implements QuizFilePicker {
  List<PickedQuizFile> next;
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

/// A page that decodes (the editor reads the picture) and is not blank.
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

/// Hands out one small photo per call; null once [shots] is used up (= cancelled).
class _Camera implements ScanCamera {
  int shots;
  int opened = 0;

  /// Thrown by the next capture, once.
  ScanCameraException? fail;

  /// Returned by [recoverLost] (a photo Android never delivered).
  PickedQuizFile? lost;
  final List<PickedQuizFile> gallery = [];
  _Camera(this.shots);

  @override
  Future<PickedQuizFile?> capture({
    required int page,
    ScanSource source = ScanSource.camera,
  }) async {
    opened++;
    final e = fail;
    if (e != null) {
      fail = null;
      throw e;
    }
    if (shots <= 0) return null;
    shots--;
    return PickedQuizFile.memory('Scan page $page.jpg', _photo());
  }

  @override
  Future<List<PickedQuizFile>> pickFromGallery({
    required int firstPage,
    required int limit,
  }) async {
    opened++;
    return gallery.take(limit).toList();
  }

  @override
  Future<PickedQuizFile?> recoverLost({int page = 1}) async {
    final l = lost;
    lost = null;
    return l;
  }
}

/// Reads whatever [texts] says for a file, or fails like a scan with no text.
class _Extractor extends DocumentTextExtractor {
  final Map<String, String> texts;
  _Extractor(this.texts);

  @override
  Future<ExtractedSource> extract(QuizSourceFile file) async {
    final text = texts[file.name];
    if (text == null) {
      throw QuizException(QuizErrorKind.noText, '"${file.name}" has no selectable text.');
    }
    return ExtractedSource(
      name: file.name,
      text: text,
      pages: 3,
      usedOcr: false,
    );
  }
}

class _Harness {
  final AppState state;
  final _Picker picker;
  final _Camera camera;
  _Harness(this.state, this.picker, this.camera);
}

/// A page with a button, so the upload screen has somewhere to pop back to.
class _Launcher extends StatelessWidget {
  final bool resume;
  const _Launcher({this.resume = false});

  @override
  Widget build(BuildContext context) => CupertinoPageScaffold(
    child: Center(
      child: CupertinoButton(
        child: const Text('open upload'),
        onPressed: () => Navigator.of(context).push(
          CupertinoPageRoute<void>(builder: (_) => UploadMaterialScreen(
            initialSource: resume ? UploadSource.scan : UploadSource.files,
            resumeScan: resume,
          ),
        ),
        ),
      ),
    ),
  );
}

Future<_Harness> _pump(
  WidgetTester tester, {
  PlanId plan = PlanId.pro,
  List<PickedQuizFile> files = const [],
  Map<String, String> texts = const {},
  http.Client Function()? client,
  AppState? state,
  Size size = const Size(390, 1300),
  int shots = 0,
  bool aiReady = true,
  PickedQuizFile? lost,
}) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  final picker = _Picker(files);
  final camera = _Camera(shots)..lost = lost;
  final services = QuizServices(
    picker: picker,
    camera: camera,
    aiSettings: aiReady
        ? null
        : AiSettingsController(
            initial: const AiSettings(baseUrl: '', apiKey: '', model: ''),
          ),
    httpClient: client,
    pipelineOverride: aiReady
        ? () => QuizPipeline(
            extractor: _Extractor(texts),
            generator: OfflineMcqGenerator(),
          )
        : null,
  );
  final s =
      state ??
      AppState(
        seed: false,
        subscription: SubscriptionController.preview(plan),
      );
  if (!s.signedIn) {
    s.signIn(
      const UserProfile(
        name: 'Jane Doe',
        email: 'jane@oxford.edu',
        role: UserRole.student,
        affiliation: 'Undergraduate',
        institution: 'Oxford',
      ),
    );
  }
  await tester.pumpWidget(
    AppScope(
      state: s,
      child: QuizServicesScope(
        services: services,
        child: CupertinoApp(
          debugShowCheckedModeBanner: false,
          theme: appCupertinoTheme,
          home: _Launcher(resume: lost != null),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open upload'));
  await tester.pumpAndSettle();
  return _Harness(s, picker, camera);
}

/// Lets toasts expire so no timer outlives the test.
Future<void> _drain(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 6));
}

AppButton _addButton(WidgetTester tester, [String label = 'Add to library']) =>
    tester.widget<AppButton>(find.widgetWithText(AppButton, label));

bool _chipSelected(WidgetTester tester, String label) =>
    tester.widget<AppChip>(find.widgetWithText(AppChip, label)).selected;

String _titleField(WidgetTester tester) => tester
    .widget<CupertinoTextField>(
      find.byWidgetPredicate(
        (w) =>
            w is CupertinoTextField &&
            w.placeholder == 'e.g. Biology Chapter 3 notes',
      ),
    )
    .controller!
    .text;

void main() {
  group('Add material · files', () {
    testWidgets('reads a PDF, names it, guesses the subject and keeps the text', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        files: [_pdf('Plant_Biology Notes.pdf')],
        texts: {'Plant_Biology Notes.pdf': _bio},
      );
      expect(_addButton(tester).onPressed, isNull);

      await tester.tap(find.text('Choose files'));
      await tester.pumpAndSettle();

      expect(find.text('Plant_Biology Notes.pdf'), findsOneWidget);
      expect(_titleField(tester), 'Plant Biology Notes');
      expect(_chipSelected(tester, 'Biology'), isTrue);
      expect(_addButton(tester).onPressed, isNotNull);

      await tester.tap(find.text('Add to library'));
      await tester.pump(const Duration(milliseconds: 400));

      final doc = h.state.docs.first;
      expect(doc.title, 'Plant Biology Notes');
      expect(doc.subject, 'Biology');
      expect(doc.kind, DocKind.pdf);
      expect(doc.pages, 3);
      expect(doc.content, _bio);
      expect(doc.summary, startsWith('Photosynthesis happens'));
      expect(doc.topics, isNotEmpty);

      // The post-add screen offers the next steps.
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('Start chatting'), findsOneWidget);
      // Flashcards were auto-generated, so only Practice is still offered.
      expect(find.text('Generated for you'), findsOneWidget);
      expect(find.text('Flashcards'), findsNothing);
      expect(find.text('Practice'), findsOneWidget);
    });

    testWidgets('a picture added from files shows its preview, not an icon', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        files: [PickedQuizFile.memory('Cell diagram.jpg', _photo())],
        texts: {'Cell diagram.jpg': _bio},
      );
      await tester.tap(find.text('Choose files'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add to library'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));

      final doc = h.state.docs.first;
      expect(doc.kind, DocKind.image);
      expect(h.state.docPreview(doc), isNotNull);
      expect(find.byKey(const ValueKey('preview')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Picture of')), findsOneWidget);
      await _drain(tester);
    });

    testWidgets('a title the user typed is not overwritten by later files', (
      tester,
    ) async {
      await _pump(
        tester,
        files: [_pdf('Cells.pdf')],
        texts: {'Cells.pdf': _bio},
      );
      await tester.enterText(
        find.byWidgetPredicate(
          (w) =>
              w is CupertinoTextField &&
              w.placeholder == 'e.g. Biology Chapter 3 notes',
        ),
        'My own title',
      );
      await tester.pump();
      await tester.tap(find.text('Choose files'));
      await tester.pumpAndSettle();
      expect(_titleField(tester), 'My own title');
    });

    testWidgets('several files become separate library items (Starter)', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        files: [_pdf('Cells.pdf'), _pdf('Genetics.pdf')],
        texts: {'Cells.pdf': _bio, 'Genetics.pdf': '$_bio More DNA and genes.'},
      );
      await tester.tap(find.text('Choose files'));
      await tester.pumpAndSettle();

      expect(find.text('Cells.pdf'), findsOneWidget);
      expect(find.text('Genetics.pdf'), findsOneWidget);
      expect(
        find.text('Each file is added as its own item, named after the file.'),
        findsOneWidget,
      );
      expect(_addButton(tester, 'Add 2 items to library').onPressed, isNotNull);

      await tester.tap(find.text('Add 2 items to library'));
      await tester.pumpAndSettle();
      expect(h.state.docs.map((d) => d.title).toSet(), {'Cells', 'Genetics'});
      expect(find.text('open upload'), findsOneWidget); // back on the launcher
      await _drain(tester);
    });

    testWidgets('Free takes one file at a time and says why', (tester) async {
      await _pump(
        tester,
        plan: PlanId.free,
        files: [_pdf('A.pdf'), _pdf('B.pdf')],
        texts: {'A.pdf': _bio, 'B.pdf': _bio},
      );
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      expect(find.text('A.pdf'), findsOneWidget);
      expect(find.text('B.pdf'), findsNothing);
      expect(find.textContaining('up to 1 file'), findsWidgets);
    });

    testWidgets('a file that cannot be read shows why and can be removed', (
      tester,
    ) async {
      await _pump(tester, files: [_pdf('Scan.pdf')], texts: const {});
      await tester.tap(find.text('Choose files'));
      await tester.pumpAndSettle();
      expect(find.textContaining('no selectable text'), findsOneWidget);
      expect(_addButton(tester).onPressed, isNull);

      await tester.tap(find.bySemanticsLabel('Remove Scan.pdf'));
      await tester.pumpAndSettle();
      expect(find.text('Scan.pdf'), findsNothing);
    });

    testWidgets('an unsupported file is refused before it is read', (
      tester,
    ) async {
      await _pump(
        tester,
        files: [PickedQuizFile.memory('notes.docx', Uint8List(32))],
      );
      await tester.tap(find.text('Choose files'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Unsupported file type'), findsOneWidget);
    });
  });

  group('Add material · library limit', () {
    AppState fullLibrary() {
      final s = AppState(
        seed: false,
        subscription: SubscriptionController.preview(PlanId.free),
      );
      for (var i = 0; i < limitsFor(PlanId.free).maxLibraryDocs; i++) {
        s.addDoc(
          title: 'Doc $i',
          subject: 'Physics',
          pages: 1,
          kind: DocKind.note,
        );
      }
      return s;
    }

    testWidgets('shows the meter and blocks adding when the plan is full', (
      tester,
    ) async {
      final h = await _pump(tester, state: fullLibrary());
      expect(find.text('Library full · 10 of 10 items'), findsOneWidget);
      expect(find.text('Upgrade'), findsOneWidget);

      await tester.tap(find.text('Paste text'));
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(CupertinoTextField, 'Paste your notes here'),
        _bio,
      );
      await tester.pump();
      expect(
        find.text(
          'Your library is full. Delete something or upgrade to add more.',
        ),
        findsOneWidget,
      );
      expect(_addButton(tester).onPressed, isNull);

      await tester.tap(find.text('Files'));
      await tester.pump();
      await tester.tap(find.text('Choose files'));
      await tester.pumpAndSettle();
      expect(find.text('Your library is full'), findsOneWidget);
      expect(h.picker.opened, 0, reason: 'no point opening the chooser');
    });

    testWidgets('the meter counts what the library holds', (tester) async {
      final s = AppState(
        seed: false,
        subscription: SubscriptionController.preview(PlanId.pro),
      );
      for (var i = 0; i < 3; i++) {
        s.addDoc(title: 'Doc $i', subject: 'Physics', pages: 1, kind: DocKind.note);
      }
      await _pump(tester, state: s);
      expect(find.text('3 of 100 library items'), findsOneWidget);
      expect(find.text('See plans'), findsNothing);
    });
  });

  group('Add material · scan', () {
    const page1 = 'Cell biology\n\n$_bio';
    const page2 = 'The nucleus stores DNA and directs the cell.';

    /// Walks the editor after a photo: waits for the picture, then confirms.
    Future<void> usePage(WidgetTester tester) async {
      await tester.pumpAndSettle();
      expect(find.text('Use this page'), findsOneWidget);
      await tester.tap(find.text('Use this page'));
      await tester.pumpAndSettle();
    }

    testWidgets('pages taken one after another become a single item', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        shots: 2,
        texts: const {'Scan page 1.jpg': page1, 'Scan page 2.jpg': page2},
      );
      await tester.tap(find.text('Scan'));
      await tester.pump();
      await tester.tap(find.text('Scan a page'));
      await usePage(tester);
      expect(find.text('Page 1'), findsOneWidget);
      await tester.tap(find.text('Scan another page'));
      await usePage(tester);
      expect(find.text('Page 2'), findsOneWidget);
      expect(_titleField(tester), 'Cell biology');

      await tester.tap(find.text('Add to library'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(h.state.docs.where((d) => d.title == 'Cell biology'), hasLength(1));
      final doc = h.state.docs.first;
      expect(doc.kind, DocKind.image);
      expect(doc.content, contains('mitochondria'));
      expect(doc.content, contains('nucleus'));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('with no subject guessed, Add shows where to pick one', (
      tester,
    ) async {
      // Handwritten notes with no clear subject: the photo of the bug report.
      const notes =
          'Monday plan\n\nFinish the reading, call Sara about the trip and '
          'buy a new notebook before the weekend.';
      final h = await _pump(
        tester,
        shots: 1,
        size: const Size(390, 844),
        texts: const {'Scan page 1.jpg': notes},
      );
      await tester.tap(find.text('Scan'));
      await tester.pump();
      await tester.tap(find.text('Scan a page'));
      await usePage(tester);
      expect(find.text('Page 1'), findsOneWidget);
      expect(find.text('Choose a subject below to add this.'), findsOneWidget);

      // The button is not dead: it explains and scrolls to the subjects.
      expect(_addButton(tester).onPressed, isNotNull);
      await tester.tap(find.text('Add to library'));
      await tester.pumpAndSettle();
      expect(h.state.docs, isEmpty);
      final error = find.text('Choose a subject so you can find this later.');
      expect(error, findsOneWidget);
      final viewport = tester.getRect(find.byType(Scrollable).first);
      expect(viewport.contains(tester.getCenter(error)), isTrue);

      await tester.tap(find.byType(AppChip).first);
      await tester.pump();
      expect(error, findsNothing);
      await tester.tap(find.text('Add to library'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(h.state.docs, hasLength(1));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('the photo stays on a review screen until it is confirmed', (
      tester,
    ) async {
      await _pump(tester, shots: 1, texts: const {'Scan page 1.jpg': page1});
      await tester.tap(find.text('Scan'));
      await tester.pump();
      await tester.tap(find.text('Scan a page'));
      await tester.pumpAndSettle();
      // Not on the library, not on Home: the editor with its actions.
      expect(find.text('Use this page'), findsOneWidget);
      expect(find.text('Retake'), findsOneWidget);
      expect(find.text('Scan another page'), findsNothing, reason: 'nothing added yet');
      await tester.tap(find.text('Use this page'));
      await tester.pumpAndSettle();
      expect(find.text('Page 1'), findsOneWidget);
      expect(find.text('Add material'), findsWidgets);
    });

    testWidgets('Retake opens the camera again without adding a page', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        shots: 2,
        texts: const {'Scan page 1.jpg': page1},
      );
      await tester.tap(find.text('Scan'));
      await tester.pump();
      await tester.tap(find.text('Scan a page'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retake'));
      await tester.pumpAndSettle();
      expect(h.camera.opened, 2);
      expect(find.text('Use this page'), findsOneWidget);
      await tester.tap(find.text('Use this page'));
      await tester.pumpAndSettle();
      expect(find.text('Page 1'), findsOneWidget);
      expect(find.text('Page 2'), findsNothing);
    });

    testWidgets('says AI scan is ready, with no setup popup', (tester) async {
      await _pump(tester, shots: 1);
      await tester.tap(find.text('Scan'));
      await tester.pump();
      expect(find.text('AI scan is ready'), findsOneWidget);
      expect(find.text('Custom AI model'), findsNothing);
    });

    testWidgets('without any AI it points to Settings, not a popup', (
      tester,
    ) async {
      final h = await _pump(tester, shots: 1, aiReady: false);
      await tester.tap(find.text('Scan'));
      await tester.pump();
      expect(find.text('AI scan is ready'), findsNothing);
      expect(find.textContaining('Sign in to your account'), findsOneWidget);

      await tester.tap(find.text('Scan a page'));
      await tester.pump();
      expect(h.camera.opened, 0, reason: 'no photo is taken without AI');
      expect(find.text('Custom AI model'), findsNothing);
      await _drain(tester);
    });

    testWidgets('a cancelled capture adds nothing and a page can be removed', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        shots: 1,
        texts: const {'Scan page 1.jpg': page1},
      );
      await tester.tap(find.text('Scan'));
      await tester.pump();
      await tester.tap(find.text('Scan a page'));
      await usePage(tester);
      await tester.tap(find.text('Scan another page'));
      await tester.pumpAndSettle();
      expect(h.camera.opened, 2);
      expect(find.text('Page 1'), findsOneWidget);
      expect(find.text('Page 2'), findsNothing);
      expect(find.text('Add material'), findsWidgets, reason: 'still here');

      await tester.tap(find.bySemanticsLabel('Remove page 1'));
      await tester.pumpAndSettle();
      expect(find.text('Page 1'), findsNothing);
      expect(find.text('Scan a page'), findsOneWidget);
      expect(_addButton(tester).onPressed, isNull);
    });

    testWidgets('a camera that cannot open explains itself and stays put', (
      tester,
    ) async {
      final h = await _pump(tester, shots: 1);
      h.camera.fail = const ScanCameraException(
        ScanCameraProblem.unavailable,
        'No camera is available on this device.',
      );
      await tester.tap(find.text('Scan'));
      await tester.pump();
      await tester.tap(find.text('Scan a page'));
      await tester.pumpAndSettle();
      expect(find.textContaining('No camera is available'), findsOneWidget);
      expect(find.text('Scan a page'), findsOneWidget);
      expect(find.text('Add material'), findsWidgets);
    });

    testWidgets('an unreadable photo is never added', (tester) async {
      final h = await _pump(tester, shots: 0);
      h.camera.gallery.add(
        PickedQuizFile.memory('Scan page 1.jpg', Uint8List.fromList([1, 2, 3])),
      );
      await tester.tap(find.text('Scan'));
      await tester.pump();
      await tester.tap(find.text('Choose from photos'));
      await tester.pumpAndSettle();
      expect(find.text('Use this page'), findsNothing);
      expect(find.text('Try again'), findsOneWidget);
      await tester.tap(find.text('Skip photo'));
      await tester.pumpAndSettle();
      expect(find.text('Choose from photos'), findsOneWidget);
      expect(find.text('Scan another page'), findsNothing);
      expect(h.state.docs, isEmpty);
    });

    testWidgets('a page that could not be read can be tried again', (
      tester,
    ) async {
      // No text for the first read; the second read finds it.
      final texts = <String, String>{};
      await _pump(tester, shots: 1, texts: texts);
      await tester.tap(find.text('Scan'));
      await tester.pump();
      await tester.tap(find.text('Scan a page'));
      await usePage(tester);
      expect(find.textContaining('couldn’t be read'), findsOneWidget);
      texts['Scan page 1.jpg'] = page1;
      await tester.tap(find.bySemanticsLabel('Try page 1 again'));
      await tester.pumpAndSettle();
      expect(find.textContaining('couldn’t be read'), findsNothing);
      expect(find.textContaining('words'), findsWidgets);
    });

    testWidgets('after a restart the lost photo comes back for review', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        shots: 0,
        texts: const {'Scan page 1.jpg': page1},
        lost: PickedQuizFile.memory('Scan page 1.jpg', _photo()),
      );
      await tester.pumpAndSettle();
      expect(h.camera.lost, isNull, reason: 'recovered on open');
      expect(find.text('Use this page'), findsOneWidget);
      await tester.tap(find.text('Use this page'));
      await tester.pumpAndSettle();
      expect(find.text('Page 1'), findsOneWidget);
    });

    testWidgets('a refused camera is explained and the camera stays closed', (
      tester,
    ) async {
      final permissions = FakeDevicePermissions(allow: false);
      DevicePermissions.instance = permissions;
      addTearDown(() => DevicePermissions.instance = FakeDevicePermissions());
      final h = await _pump(tester, shots: 1);
      await tester.tap(find.text('Scan'));
      await tester.pump();
      await tester.tap(find.text('Scan a page'));
      await tester.pumpAndSettle();
      expect(permissions.asked, [DevicePermission.camera]);
      expect(h.camera.opened, 0);
      expect(find.text('Camera is off'), findsOneWidget);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(find.text('Scan a page'), findsOneWidget, reason: 'still here');
    });

    testWidgets('a scan offers to make a quiz from it once it is added', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        shots: 1,
        texts: const {'Scan page 1.jpg': page1},
      );
      await tester.tap(find.text('Scan'));
      await tester.pump();
      await tester.tap(find.text('Scan a page'));
      await usePage(tester);
      await tester.tap(find.text('Add to library'));
      await tester.pumpAndSettle();
      expect(find.text('Make a quiz from this scan'), findsOneWidget);
      expect(find.text('Start chatting'), findsOneWidget);
      await tester.tap(find.text('Make a quiz from this scan'));
      await tester.pumpAndSettle();
      expect(find.text('Make a quiz'), findsWidgets);
      expect(find.text('Cell biology'), findsOneWidget);
      expect(find.textContaining('Generate'), findsOneWidget);
      expect(h.state.docs.single.content, contains('mitochondria'));
    });
  });

  group('Add material · auto generate', () {
    Future<void> paste(WidgetTester tester) async {
      await tester.tap(find.text('Paste text'));
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(CupertinoTextField, 'Paste your notes here'),
        'Cell biology\n\n$_bio',
      );
      await tester.pump();
    }

    testWidgets('summary and flashcards are on, the practice quiz is off', (
      tester,
    ) async {
      await _pump(tester);
      expect(find.text('Auto generate'), findsOneWidget);
      final switches = tester
          .widgetList<GlassSwitch>(find.byType(GlassSwitch))
          .map((w) => w.value)
          .toList();
      expect(switches.sublist(switches.length - 3), [true, true, false]);
    });

    testWidgets('flashcards are added to the deck and shown as generated', (
      tester,
    ) async {
      final h = await _pump(tester);
      final before = h.state.flashcards.length;
      await paste(tester);
      await tester.tap(find.text('Add to library'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 4));
      expect(h.state.flashcards.length, greaterThan(before));
      expect(find.text('Generated for you'), findsOneWidget);
      expect(find.textContaining('added to your deck'), findsOneWidget);
    });

    testWidgets('turned off, nothing is generated', (tester) async {
      final h = await _pump(tester);
      await paste(tester);
      await tester.tap(find.text('Flashcards'));
      await tester.pump();
      await tester.tap(find.text('Summary'));
      await tester.pump();
      await tester.tap(find.text('Add to library'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 8));
      expect(h.state.flashcards, isEmpty);
      expect(h.state.docs.first.summary, isEmpty);
    });

    testWidgets('the practice quiz becomes the main next step', (tester) async {
      await _pump(tester);
      await paste(tester);
      await tester.tap(find.text('Practice Quiz'));
      await tester.pump();
      await tester.tap(find.text('Add to library'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 8));
      expect(find.text('Start practice quiz'), findsOneWidget);
    });

    bool quizSwitch(WidgetTester tester) =>
        tester.widgetList<GlassSwitch>(find.byType(GlassSwitch)).last.value;

    testWidgets('turned on, it stays on when the page is opened again', (
      tester,
    ) async {
      final h = await _pump(tester);
      expect(quizSwitch(tester), isFalse);
      await tester.tap(find.text('Practice Quiz'));
      await tester.pump();
      expect(quizSwitch(tester), isTrue);
      expect(h.state.settings.autoPracticeQuiz, isTrue);

      // Leave the page and come back: the switch is still on.
      Navigator.of(tester.element(find.text('Auto generate'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('open upload'));
      await tester.pumpAndSettle();
      expect(quizSwitch(tester), isTrue);

      // Signing out and back in keeps it too.
      h.state.signOut();
      h.state.signIn(
        const UserProfile(
          name: 'Jane Doe',
          email: 'jane@oxford.edu',
          role: UserRole.student,
        ),
      );
      expect(h.state.settings.autoPracticeQuiz, isTrue);

      // Only the student turns it off.
      await tester.tap(find.text('Practice Quiz'));
      await tester.pump();
      expect(h.state.settings.autoPracticeQuiz, isFalse);
      expect(quizSwitch(tester), isFalse);
    });

    testWidgets('writes a quiz from the material for a subject with no bank', (
      tester,
    ) async {
      final h = await _pump(tester);
      h.state.updateSettings((s) => s.copyWith(autoPracticeQuiz: true));
      await paste(tester);
      await tester.tap(find.text('Other'));
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(CupertinoTextField, 'Subject name'),
        'Cell Science',
      );
      await tester.pump();
      await tester.tap(find.text('Add to library'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 600));
      // Loading: the extra step is listed while the questions are written.
      expect(find.text('Generating practice quiz'), findsOneWidget);
      expect(find.text('Start practice quiz'), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 4));
      expect(find.textContaining('Practice quiz ready'), findsOneWidget);
      expect(find.text('Start practice quiz'), findsOneWidget);
      expect(find.text('Practice quiz not ready'), findsNothing);
    });

    testWidgets('too little text explains why no quiz was made', (
      tester,
    ) async {
      final h = await _pump(tester);
      h.state.updateSettings((s) => s.copyWith(autoPracticeQuiz: true));
      await tester.tap(find.text('Paste text'));
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(CupertinoTextField, 'Paste your notes here'),
        'Pottery glazes\n\nCeladon is a green glaze.',
      );
      await tester.pump();
      await tester.tap(find.text('Other'));
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(CupertinoTextField, 'Subject name'),
        'Ceramics',
      );
      await tester.pump();
      await tester.tap(find.text('Add to library'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 4));
      expect(h.state.docs.single.title, 'Pottery glazes');
      expect(find.text('Practice quiz not ready'), findsOneWidget);
      expect(find.textContaining('enough text'), findsOneWidget);
      // More text is needed, so retrying would not help.
      expect(find.text('Try again'), findsNothing);
      expect(find.text('Start practice quiz'), findsNothing);
    });

    testWidgets('turned off, no quiz step is shown', (tester) async {
      await _pump(tester);
      await paste(tester);
      await tester.tap(find.text('Add to library'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Building study index'), findsOneWidget);
      expect(find.text('Generating practice quiz'), findsNothing);
      await tester.pump(const Duration(seconds: 8));
      expect(find.text('Start practice quiz'), findsNothing);
      expect(find.textContaining('Practice quiz ready'), findsNothing);
    });

    test('the setting travels with the account', () {
      const on = AppSettings(autoPracticeQuiz: true);
      expect(settingsToApi(on)['autoPracticeQuiz'], isTrue);
      // The server's copy wins over this device…
      expect(
        settingsFromApi({'autoPracticeQuiz': false}, on).autoPracticeQuiz,
        isFalse,
      );
      expect(
        settingsFromApi({
          'autoPracticeQuiz': true,
        }, const AppSettings()).autoPracticeQuiz,
        isTrue,
      );
      // …and an account that never saved it keeps the device's value.
      expect(settingsFromApi(<String, Object?>{}, on).autoPracticeQuiz, isTrue);
    });

    test('the device copy is applied at launch, never over the account', () {
      final s = AppState(seed: false);
      s.restoreDeviceSettings((x) => x.copyWith(autoPracticeQuiz: true));
      expect(s.settings.autoPracticeQuiz, isTrue);
    });

    testWidgets('the app restores it from device storage at start', (
      tester,
    ) async {
      GoogleFonts.config.allowRuntimeFetching = false;
      SharedPreferences.setMockInitialValues({'auto_practice_quiz_v1': true});
      await tester.pumpWidget(const StudyBuddyApp());
      await tester.pump(const Duration(milliseconds: 100));
      final state = tester.widget<AppScope>(find.byType(AppScope)).notifier!;
      expect(state.settings.autoPracticeQuiz, isTrue);

      state.updateSettings((s) => s.copyWith(autoPracticeQuiz: false));
      await tester.pump(const Duration(milliseconds: 100));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('auto_practice_quiz_v1'), isFalse);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('Add material · pasted text', () {
    testWidgets('names the notes, guesses the subject, counts the text', (
      tester,
    ) async {
      final h = await _pump(tester);
      await tester.tap(find.text('Paste text'));
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(CupertinoTextField, 'Paste your notes here'),
        'Cell biology\n\n$_bio',
      );
      await tester.pump();

      expect(_titleField(tester), 'Cell biology');
      expect(_chipSelected(tester, 'Biology'), isTrue);
      expect(find.textContaining('words ·'), findsOneWidget);
      expect(find.textContaining('characters'), findsOneWidget);

      await tester.tap(find.text('Add to library'));
      await tester.pump(const Duration(milliseconds: 400));
      final doc = h.state.docs.first;
      expect(doc.title, 'Cell biology');
      expect(doc.kind, DocKind.note);
      expect(doc.content, contains('mitochondria'));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('pastes from the clipboard, appending to what is there', (
      tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData'
            ? <String, Object?>{'text': _bio}
            : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _pump(tester);
      await tester.tap(find.text('Paste text'));
      await tester.pump();
      await tester.tap(find.text('Paste'));
      await tester.pumpAndSettle();
      expect(find.text(_bio), findsOneWidget);
      expect(_addButton(tester).onPressed, isNotNull);
    });

    testWidgets('warns when the text is longer than what chat keeps', (
      tester,
    ) async {
      await _pump(tester);
      await tester.tap(find.text('Paste text'));
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(CupertinoTextField, 'Paste your notes here'),
        'Mitochondria make energy for the cell. ' * 400,
      );
      await tester.pump();
      expect(
        find.textContaining('Chat answers use the first 12,000 characters.'),
        findsOneWidget,
      );
    });

    testWidgets('flags a duplicate title and asks before adding it again', (
      tester,
    ) async {
      final s = AppState(
        seed: false,
        subscription: SubscriptionController.preview(PlanId.pro),
      );
      s.addDoc(
        title: 'Cell biology',
        subject: 'Biology',
        pages: 1,
        kind: DocKind.note,
        content: 'old',
      );
      await _pump(tester, state: s);
      await tester.tap(find.text('Paste text'));
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(CupertinoTextField, 'Paste your notes here'),
        'Cell biology\n\n$_bio',
      );
      await tester.pump();
      expect(
        find.text('You already have “Cell biology” in your library.'),
        findsOneWidget,
      );

      await tester.tap(find.text('Add to library'));
      await tester.pumpAndSettle();
      expect(find.text('Already in your library'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(s.docs, hasLength(1));

      await tester.tap(find.text('Add to library'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add anyway'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(s.docs, hasLength(2));
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('Add material · web link', () {
    const page = '''
<html><head><title>Mitosis &amp; the cell cycle</title>
<style>body{color:red}</style></head>
<body><nav>Home About</nav>
<article><h1>Mitosis</h1>
<p>Mitosis is the process in which a cell divides into two identical cells.
Each cell inherits the same DNA. The cell cycle has several phases, and
every organism relies on it for growth and repair of tissue.</p>
<script>var x = 1;</script></article></body></html>''';

    http.Client Function() ok(String body, {String type = 'text/html'}) =>
        () => MockClient(
          (req) async => http.Response(body, 200, headers: {'content-type': type}),
        );

    testWidgets('reads the page, takes its title and keeps the text', (
      tester,
    ) async {
      final h = await _pump(tester, client: ok(page));
      await tester.tap(find.text('Web link'));
      await tester.pump();
      expect(_addButton(tester).onPressed, isNull);

      await tester.enterText(
        find.widgetWithText(
          CupertinoTextField,
          'https://example.com/lecture-notes',
        ),
        'https://example.com/mitosis',
      );
      await tester.pump();
      await tester.tap(find.text('Read page'));
      await tester.pumpAndSettle();

      expect(find.textContaining('read from example.com'), findsOneWidget);
      expect(_titleField(tester), 'Mitosis & the cell cycle');
      expect(_chipSelected(tester, 'Biology'), isTrue);

      await tester.tap(find.text('Add to library'));
      await tester.pump(const Duration(milliseconds: 400));
      final doc = h.state.docs.first;
      expect(doc.kind, DocKind.link);
      expect(doc.content, contains('divides into two identical cells'));
      expect(doc.content, isNot(contains('var x')));
      expect(doc.content, isNot(contains('Home About')));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('says so when the page cannot be read', (tester) async {
      await _pump(
        tester,
        client: () => MockClient((req) async => http.Response('nope', 404)),
      );
      await tester.tap(find.text('Web link'));
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(
          CupertinoTextField,
          'https://example.com/lecture-notes',
        ),
        'https://example.com/missing',
      );
      await tester.pump();
      await tester.tap(find.text('Read page'));
      await tester.pumpAndSettle();
      expect(find.textContaining('error (404)'), findsOneWidget);
      expect(_addButton(tester).onPressed, isNull);
    });

    testWidgets('editing the address forgets the page that was read', (
      tester,
    ) async {
      await _pump(tester, client: ok(page));
      await tester.tap(find.text('Web link'));
      await tester.pump();
      final field = find.widgetWithText(
        CupertinoTextField,
        'https://example.com/lecture-notes',
      );
      await tester.enterText(field, 'https://example.com/mitosis');
      await tester.pump();
      await tester.tap(find.text('Read page'));
      await tester.pumpAndSettle();
      expect(find.textContaining('read from example.com'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(CupertinoTextField, 'https://example.com/mitosis'),
        'https://example.com/other',
      );
      await tester.pump();
      expect(find.textContaining('read from example.com'), findsNothing);
      expect(find.text('Read page'), findsOneWidget);
    });
  });

  group('MaterialIngestor', () {
    MaterialIngestor ingestor([http.Client Function()? client]) =>
        MaterialIngestor(QuizServices(httpClient: client));

    test('titles come from file names and from the first heading', () {
      expect(
        MaterialIngestor.titleFromFileName('Organic_Chem  ch3.final.pdf'),
        'Organic Chem ch3.final',
      );
      expect(MaterialIngestor.titleFromFileName('.pdf'), 'Untitled material');
      expect(
        MaterialIngestor.titleFromText('# Wave optics\n\nLight bends.'),
        'Wave optics',
      );
      expect(
        MaterialIngestor.titleFromText(
          'Light bends when it enters glass at an angle. More follows here.',
        ),
        'Light bends when it enters glass at an angle',
      );
      expect(MaterialIngestor.titleFromText('   '), 'Untitled notes');
    });

    test('only http(s) addresses with a real host are accepted', () {
      expect(MaterialIngestor.parseWebAddress('https://a.org/x'), isNotNull);
      expect(MaterialIngestor.parseWebAddress('ftp://a.org/x'), isNull);
      expect(MaterialIngestor.parseWebAddress('https://localhost'), isNull);
      expect(MaterialIngestor.parseWebAddress('not a url'), isNull);
    });

    test('html is reduced to its readable text', () {
      final r = HtmlText.parse(
        '<title> A &amp; B </title><body><script>x()</script>'
        '<p>One&nbsp;two &#8212; three &#x41;.</p><footer>skip me</footer>',
      );
      expect(r.title, 'A & B');
      expect(r.text, contains('One two — three A.'));
      expect(r.text, isNot(contains('x()')));
      expect(r.text, isNot(contains('skip me')));
    });

    test('links to files, errors and empty pages are explained', () async {
      Future<Object?> run(http.Response r) async {
        try {
          await ingestor(() => MockClient((_) async => r)).fromUrl('https://a.org/x');
        } on MaterialException catch (e) {
          return e.message;
        }
        return null;
      }

      expect(
        await run(http.Response('%PDF', 200, headers: {'content-type': 'application/pdf'})),
        contains('points to a file'),
      );
      expect(await run(http.Response('', 403)), contains('did not allow'));
      expect(await run(http.Response('', 500)), contains('(500)'));
      expect(
        await run(http.Response('<html><body>hi</body></html>', 200, headers: {'content-type': 'text/html'})),
        contains('No readable text'),
      );
    });

    test('an unreachable host is reported without a stack trace', () async {
      final r = ingestor(() => MockClient((_) async => throw http.ClientException('down')));
      await expectLater(
        r.fromUrl('https://a.org/x'),
        throwsA(isA<MaterialException>()),
      );
    });

    test('storage keeps at most the first 12,000 characters', () {
      expect(MaterialIngestor.forStorage('short'), 'short');
      expect(MaterialIngestor.forStorage('x' * 20000), hasLength(12000));
    });
  });

  group('Subjects, duplicates, content', () {
    test('subject guess needs a clear winner', () {
      expect(StudyAi.guessSubjectScored(_bio), 'Biology');
      expect(
        StudyAi.guessSubjectScored('Organic chemistry: reactions of acids and bases'),
        'Chemistry',
      );
      expect(
        StudyAi.guessSubjectScored('Integration by parts and derivative rules'),
        'Mathematics',
      );
      expect(StudyAi.guessSubjectScored('Shopping list for the weekend'), isNull);
      expect(StudyAi.guessSubjectScored(''), isNull);
    });

    test('duplicates match by title or by identical text', () {
      final s = AppState(seed: false);
      final d = s.addDoc(
        title: 'Cell Biology',
        subject: 'Biology',
        pages: 1,
        kind: DocKind.note,
        content: 'Mitochondria make energy. ' * 6,
      );
      expect(s.findDuplicateDoc(title: '  cell   biology '), d);
      expect(
        s.findDuplicateDoc(
          title: 'Other',
          content: 'Mitochondria make energy. ' * 6,
        ),
        d,
      );
      expect(s.findDuplicateDoc(title: 'Other', content: 'tiny'), isNull);
    });

    test('library room follows the plan and shrinks as items are added', () {
      final s = AppState(
        seed: false,
        subscription: SubscriptionController.preview(PlanId.free),
      );
      expect(s.libraryRoom, 10);
      s.addDoc(title: 'A doc', subject: 'Physics', pages: 1, kind: DocKind.note);
      expect(s.libraryRoom, 9);
    });

    test('the extracted text survives the server round trip', () {
      final d = LibraryDoc(
        id: 'd1',
        title: 'T',
        subject: 'S',
        pages: 2,
        kind: DocKind.pdf,
        addedAt: DateTime.utc(2027),
        content: _bio,
      );
      final back = docFromApi({'id': 'd1', ...docToApi(d)});
      expect(back.content, _bio);
      expect(docFromApi({'id': 'x', 'title': 'old'}).content, '');
    });

    test('chat answers from the passage that matches, with its page', () {
      final doc = LibraryDoc(
        id: 'd1',
        title: 'Cell notes',
        subject: 'Biology',
        pages: 4,
        kind: DocKind.pdf,
        addedAt: DateTime.utc(2027),
        content:
            'Intro to the course and grading policy for this term. '
            'The nucleus stores the genetic material of the cell. '
            'Ribosomes assemble proteins from amino acids in the cytoplasm. '
            'The final exam covers every chapter discussed in lectures.',
      );
      final reply = StudyAi.reply(
        question: 'What do ribosomes do?',
        doc: doc,
      );
      expect(reply.source, AnswerSource.notes);
      expect(reply.text, contains('Ribosomes assemble proteins'));
      expect(reply.text, isNot(contains('grading policy')));
      expect(reply.citations.single, matches(RegExp(r'^Cell notes · p\. [1-4]$')));

      final cards = StudyAi.flashcardsForDoc(
        LibraryDoc(
          id: doc.id,
          title: doc.title,
          subject: doc.subject,
          pages: doc.pages,
          kind: doc.kind,
          addedAt: doc.addedAt,
          topics: const ['Ribosomes'],
          content: doc.content,
        ),
      );
      expect(cards.first.back, contains('Ribosomes assemble proteins'));
    });
  });
}
