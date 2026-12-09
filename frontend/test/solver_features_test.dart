import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:studybuddy/core/navigation/tab_nav.dart';
import 'package:studybuddy/core/services/library/scan_camera.dart';
import 'package:studybuddy/core/services/math_solver.dart';
import 'package:studybuddy/core/services/quiz/ai_settings.dart';
import 'package:studybuddy/core/services/quiz/quiz_services.dart';
import 'package:studybuddy/core/services/quiz/quiz_source_file.dart';
import 'package:studybuddy/core/services/solver/ai_solver.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/student/student_solver_and_mcqs.dart';

const _configured = AiSettings(
  baseUrl: 'https://ai.test/v1',
  apiKey: 'key',
  model: 'test-model',
);
const _unconfigured = AiSettings(baseUrl: '', apiKey: '', model: '');

const _solutionJson = '''
{"title":"Work and rate","topic":"Arithmetic",
 "steps":[{"explanation":"Find the speed.","expression":"60 ÷ 1.5 = 40"},
          {"explanation":"Multiply by the time.","expression":"40 × 2 = 80"}],
 "answer":"80 km"}''';

/// A chat-completions reply carrying [content].
http.Response _chat(String content) => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {'content': content},
      },
    ],
  }),
  200,
  headers: {'content-type': 'application/json'},
);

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

Uint8List _png() => Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  ...List.filled(64, 0),
]);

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

/// Camera and photo library: hands out [_photo] until [shots] runs out.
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

class _Rig {
  final _Picker picker;
  final _Camera camera;
  final List<Map<String, Object?>> requests = [];
  _Rig(this.picker, this.camera);
}

Future<_Rig> _pump(
  WidgetTester tester,
  Widget home, {
  AiSettings ai = _configured,
  List<PickedQuizFile> files = const [],
  int shots = 0,
  String Function(Map<String, Object?> body)? reply,
}) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  tester.view.physicalSize = const Size(390, 1400) * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  final rig = _Rig(_Picker(files), _Camera(shots));
  final services = QuizServices(
    aiSettings: AiSettingsController(initial: ai),
    picker: rig.picker,
    camera: rig.camera,
    httpClient: () => MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, Object?>;
      rig.requests.add(body);
      return _chat(reply?.call(body) ?? _solutionJson);
    }),
  );
  final state = AppState();
  state.signIn(
    const UserProfile(
      name: 'Jane Doe',
      email: 'jane@oxford.edu',
      role: UserRole.student,
      affiliation: 'Undergraduate',
      institution: 'Oxford',
    ),
  );
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: QuizServicesScope(
        services: services,
        child: CupertinoApp(
          debugShowCheckedModeBanner: false,
          theme: appCupertinoTheme,
          home: home,
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
  return rig;
}

String _problemText(WidgetTester tester) => tester
    .widget<CupertinoTextField>(find.byType(CupertinoTextField))
    .controller!
    .text;

/// Lets the toast timer fire so nothing is left pending.
Future<void> _drain(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 3));

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MathSolver.recentProblems.clear();
  });

  group('Keypad', () {
    Future<void> mode(WidgetTester tester, String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    testWidgets('types at the cursor, moves it and deletes', (tester) async {
      await _pump(tester, const SolveProblemInputScreen());
      await _openPad(tester);
      await tester.enterText(find.byType(CupertinoTextField), '2x6');
      await tester.pump();
      // Cursor after "2x".
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '2x6',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      await tester.pump();

      await tester.tap(_sem('squared'));
      await tester.pump();
      expect(_problemText(tester), '2x²6');

      await tester.tap(_sem('plus'));
      await tester.pump();
      expect(_problemText(tester), '2x²+6');

      await tester.tap(_sem('Move cursor right'));
      await tester.pump();
      await tester.tap(_sem('Delete'));
      await tester.pump();
      expect(_problemText(tester), '2x²+');

      await tester.tap(_sem('Move cursor left'));
      await tester.tap(_sem('Move cursor left'));
      await tester.pump();
      await tester.tap(_sem('times'));
      await tester.pump();
      expect(_problemText(tester), '2x×²+');

      await tester.tap(_sem('Clear all'));
      await tester.pump();
      expect(_problemText(tester), isEmpty);
    });

    testWidgets('function keys leave the cursor inside the brackets', (
      tester,
    ) async {
      await _pump(tester, const SolveProblemInputScreen());
      await _openPad(tester);
      await mode(tester, 'f(x)');
      await tester.tap(_sem('sine'));
      await tester.pump();
      await mode(tester, '123');
      await tester.tap(_sem('3'));
      await tester.tap(_sem('0'));
      await tester.pump();
      await mode(tester, 'f(x)');
      await tester.tap(_sem('degrees'));
      await tester.pump();
      await tester.tap(_sem('Move cursor right'));
      await tester.pump();
      await mode(tester, '123');
      await tester.tap(_sem('plus'));
      await tester.pump();
      await mode(tester, 'f(x)');
      await tester.tap(_sem('log base 10'));
      await tester.pump();
      await mode(tester, '123');
      await tester.tap(_sem('1'));
      await tester.tap(_sem('0'));
      await tester.tap(_sem('0'));
      await tester.pump();
      expect(_problemText(tester), 'sin(30°)+log(100)');

      // The built-in solver works it out, no AI needed.
      final r = MathSolver.solve(_problemText(tester));
      expect(r.solved, isTrue);
      expect(r.values.single, closeTo(2.5, 1e-9));
    });

    testWidgets('calculus and algebra keys type words the solver reads', (
      tester,
    ) async {
      await _pump(tester, const SolveProblemInputScreen());
      await _openPad(tester);
      await mode(tester, 'Calc');
      await tester.tap(_sem('derivative'));
      await tester.pump();
      await mode(tester, 'abc');
      await tester.tap(_sem('x'));
      await tester.pump();
      await mode(tester, '123');
      await tester.tap(_sem('to the power'));
      await tester.tap(_sem('3'));
      await tester.pump();
      expect(_problemText(tester), 'derivative of x^3');
      expect(MathSolver.solve(_problemText(tester)).solved, isTrue);

      await tester.tap(_sem('Clear all'));
      await mode(tester, 'Calc');
      await tester.tap(_sem('definite integral'));
      await tester.pump();
      expect(_problemText(tester), 'integral of  from  to ');
      final cursor = tester
          .widget<CupertinoTextField>(find.byType(CupertinoTextField))
          .controller!
          .selection;
      expect(cursor.baseOffset, 'integral of '.length);

      // A word key after text gets its own space.
      await tester.tap(_sem('Clear all'));
      await mode(tester, 'abc');
      await tester.tap(_sem('x'));
      await mode(tester, 'Calc');
      await tester.tap(_sem('factor'));
      await tester.pump();
      expect(_problemText(tester), 'x Factor ');
      expect(MathSolver.solve('integral of 3x² from 0 to 2').solved, isTrue);
    });

    testWidgets('the calculator slides up in a sheet and Done closes it', (
      tester,
    ) async {
      await _pump(tester, const SolveProblemInputScreen());
      // Closed at first: no keys on the page.
      expect(_sem('Delete'), findsNothing);

      await tester.tap(_sem('Open calculator'));
      await tester.pumpAndSettle();
      // A titled sheet with Done, like the profile photo sheet; Done is the
      // only way out, so the keypad has no close key of its own.
      expect(find.text('Calculator'), findsWidgets);
      expect(find.text('Done'), findsOneWidget);
      expect(_sem('Delete'), findsOneWidget);
      expect(_sem('Close calculator'), findsNothing);

      // The sheet shows the problem as it is typed.
      expect(_sem('Problem is empty'), findsOneWidget);
      await tester.tap(_sem('7'));
      await tester.tap(_sem('plus'));
      await tester.tap(_sem('2'));
      await tester.pump();
      expect(_sem('Problem: 7+2'), findsOneWidget);

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(_sem('Delete'), findsNothing);
      // What was typed is in the field, ready to solve.
      expect(_problemText(tester), '7+2');
      expect(tester.takeException(), isNull);
    });

    testWidgets('every key set fits a 320 × 568 pt phone', (tester) async {
      await _pump(tester, const SolveProblemInputScreen());
      tester.view.physicalSize = const Size(320, 568) * 3;
      await tester.pump();
      await _openPad(tester);
      for (final m in ['123', 'f(x)', 'Calc', 'abc']) {
        await mode(tester, m);
        expect(tester.takeException(), isNull, reason: m);
      }
    });

    testWidgets('keys append when the field was never focused', (tester) async {
      await _pump(tester, const SolveProblemInputScreen());
      await _openPad(tester);
      await tester.tap(_sem('x'));
      await tester.pump();
      await tester.tap(_sem('squared'));
      await tester.pump();
      expect(_problemText(tester), 'x²');
      // The built-in solver understands what the keypad types.
      expect(MathSolver.solve('x² − 4 = 0').solved, isTrue);
    });

    testWidgets('screen readers can press keys and close the calculator', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, const SolveProblemInputScreen());
      await _openPad(tester);
      void press(String label) =>
          tester.semantics.tap(find.semantics.byLabel(label));
      press('7');
      await tester.pump();
      press('plus');
      await tester.pump();
      expect(_problemText(tester), '7+');
      press('Done');
      await tester.pumpAndSettle();
      expect(_sem('Delete'), findsNothing);
      handle.dispose();
    });
  });

  group('Paste and layout', () {
    String? clipboard;
    setUp(() {
      clipboard = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.getData') {
              return clipboard == null ? null : {'text': clipboard};
            }
            return null;
          });
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    testWidgets('pastes the clipboard, then offers Clear', (tester) async {
      await _pump(tester, const SolveProblemInputScreen());
      expect(find.text('Paste'), findsOneWidget);
      expect(_sem('Clear problem'), findsNothing);

      clipboard = '  x² − 5x + 6 = 0 \n';
      await tester.tap(_sem('Paste problem from clipboard'));
      await tester.pumpAndSettle();
      expect(_problemText(tester), 'x² − 5x + 6 = 0');
      expect(find.text('Paste'), findsNothing);

      await tester.tap(_sem('Clear problem'));
      await tester.pump();
      expect(_problemText(tester), isEmpty);
      expect(find.text('Paste'), findsOneWidget);
    });

    testWidgets('says so when the clipboard is empty', (tester) async {
      await _pump(tester, const SolveProblemInputScreen());
      await tester.tap(_sem('Paste problem from clipboard'));
      await tester.pumpAndSettle();
      expect(
        find.text('Nothing to paste. Copy a problem first.'),
        findsOneWidget,
      );
      expect(_problemText(tester), isEmpty);
      await _drain(tester);
    });

    testWidgets('Back returns to Home inside the tab shell only', (
      tester,
    ) async {
      final went = <int>[];
      await _pump(
        tester,
        TabNav(
          currentIndex: 2,
          goTo: went.add,
          child: const SolveProblemInputScreen(),
        ),
      );
      await tester.tap(_sem('Back'));
      await tester.pump();
      expect(went, [0]);
    });

    testWidgets('has no Back button outside a tab shell', (tester) async {
      await _pump(tester, const SolveProblemInputScreen());
      expect(_sem('Back'), findsNothing);
    });

    testWidgets('shows the empty history card and fits 320pt', (tester) async {
      await _pump(tester, const SolveProblemInputScreen());
      tester.view.physicalSize = const Size(320, 568) * 3;
      await tester.pump();
      expect(find.text('Scan photo'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('No solved problems yet'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('No solved problems yet'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Scan a photo', () {
    testWidgets('reads the problem into the field', (tester) async {
      final rig = await _pump(
        tester,
        const SolveProblemInputScreen(),
        files: [PickedQuizFile.memory('hw.png', _png())],
        reply: (_) => '3x + 1 = 10',
      );
      await _scanVia(tester, 'Choose file');
      expect(_problemText(tester), '3x + 1 = 10');
      expect(rig.requests, hasLength(1));
      final content =
          ((rig.requests.single['messages']! as List).single as Map)['content']
              as List;
      expect(content.map((p) => (p as Map)['type']), contains('image_url'));
      expect(
        find.text('Problem read. Check it, then tap Solve.'),
        findsOneWidget,
      );
      await _drain(tester);
    });

    testWidgets('takes a photo, crops it and reads the problem', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        const SolveProblemInputScreen(),
        shots: 1,
        reply: (_) => '2x = 8',
      );
      await _scanVia(tester, 'Take photo');
      expect(rig.camera.opened, 1);
      expect(find.text('Your problem'), findsOneWidget);
      await tester.tap(find.text('Read problem'));
      await tester.pumpAndSettle();

      expect(_problemText(tester), '2x = 8');
      final content =
          ((rig.requests.single['messages']! as List).single as Map)['content']
              as List;
      final image = content.firstWhere(
        (p) => (p as Map)['type'] == 'image_url',
      );
      final url = ((image as Map)['image_url'] as Map)['url'] as String;
      expect(url, startsWith('data:image/jpeg;base64,'));
      expect(rig.picker.opened, 0);
      await _drain(tester);
    });

    testWidgets('cancelling the camera changes nothing', (tester) async {
      final rig = await _pump(tester, const SolveProblemInputScreen());
      await _scanVia(tester, 'Choose from photos');
      expect(rig.camera.opened, 1);
      expect(find.text('Read problem'), findsNothing);
      expect(rig.requests, isEmpty);
      expect(_problemText(tester), isEmpty);
    });

    testWidgets('explains AI is unavailable instead of opening the picker', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        const SolveProblemInputScreen(),
        ai: _unconfigured,
        files: [PickedQuizFile.memory('hw.png', _png())],
      );
      await tester.tap(_sem('Scan a problem from a photo'));
      await tester.pumpAndSettle();
      expect(find.text('AI isn’t available'), findsOneWidget);
      expect(find.text('AI settings'), findsNothing);
      expect(rig.picker.opened, 0);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(_problemText(tester), isEmpty);
    });

    testWidgets('refuses a PDF and says so', (tester) async {
      final rig = await _pump(
        tester,
        const SolveProblemInputScreen(),
        files: [PickedQuizFile.memory('hw.pdf', _pdf())],
      );
      await _scanVia(tester, 'Choose file');
      expect(find.textContaining('not a PDF'), findsOneWidget);
      expect(rig.requests, isEmpty);
      await _drain(tester);
    });

    testWidgets('a photo with no problem leaves the field alone', (
      tester,
    ) async {
      await _pump(
        tester,
        const SolveProblemInputScreen(),
        files: [PickedQuizFile.memory('blank.png', _png())],
        reply: (_) => 'NO_TEXT',
      );
      await _scanVia(tester, 'Choose file');
      expect(find.textContaining('No problem could be read'), findsOneWidget);
      expect(_problemText(tester), isEmpty);
      await _drain(tester);
    });

    testWidgets('a wrapped "no text" answer is still treated as nothing', (
      tester,
    ) async {
      await _pump(
        tester,
        const SolveProblemInputScreen(),
        files: [PickedQuizFile.memory('blank.png', _png())],
        reply: (_) => '```\nNO_TEXT.\n```',
      );
      await _scanVia(tester, 'Choose file');
      expect(find.textContaining('No problem could be read'), findsOneWidget);
      expect(_problemText(tester), isEmpty);
      await _drain(tester);
    });

    testWidgets('reads any subject and drops code fences', (tester) async {
      final rig = await _pump(
        tester,
        const SolveProblemInputScreen(),
        files: [PickedQuizFile.memory('bio.png', _png())],
        reply: (_) => '```text\nName the organelle that makes ATP.\n```',
      );
      await _scanVia(tester, 'Choose file');
      expect(_problemText(tester), 'Name the organelle that makes ATP.');
      // The prompt must not limit the photo to maths or science, or the model
      // answers NO_TEXT for theory questions and photos of screens.
      final content =
          ((rig.requests.single['messages']! as List).single as Map)['content']
              as List;
      final prompt =
          (content.firstWhere((p) => (p as Map)['type'] == 'text')
                  as Map)['text']
              as String;
      expect(prompt, contains('any subject'));
      expect(prompt, contains('no readable text at all'));
      await _drain(tester);
    });
  });

  group('Solve with AI', () {
    const wordProblem = 'A train goes 60 km in 1.5 hours. How far in 2 hours?';

    testWidgets('a problem the solver does not know goes to the AI by itself', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        const ProblemSolutionScreen(problem: wordProblem),
      );
      // No button to press: it is already working.
      expect(find.text('Solving with AI…'), findsOneWidget);
      expect(find.text('Solve with AI'), findsNothing);
      await tester.pumpAndSettle();

      expect(rig.requests, hasLength(1));
      expect(find.text('Work and rate'), findsOneWidget);
      expect(find.textContaining('Solved by AI'), findsOneWidget);
      expect(find.text('Check my answer'), findsNothing);
      expect(find.text('Practice similar'), findsNothing);
      expect(find.text('80 km'), findsOneWidget);
      expect(find.text('Make flashcard'), findsOneWidget);
      expect(find.text('Solve with AI'), findsNothing);
    });

    testWidgets('without AI the same spot explains why, with no setup', (
      tester,
    ) async {
      await _pump(
        tester,
        const ProblemSolutionScreen(problem: wordProblem),
        ai: _unconfigured,
      );
      expect(find.text('Solve with AI'), findsNothing);
      expect(find.text('Set up AI'), findsNothing);
      expect(
        find.textContaining('Sign in to a StudyBuddy account'),
        findsOneWidget,
      );
    });

    testWidgets('a failed request shows why and can be retried', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        const ProblemSolutionScreen(problem: wordProblem),
        reply: (_) => 'sorry, I cannot help',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('could not be understood'), findsOneWidget);
      expect(find.text('Try again with AI'), findsOneWidget);
      expect(rig.requests, hasLength(1));

      await tester.tap(find.text('Try again with AI'));
      await tester.pumpAndSettle();
      expect(rig.requests, hasLength(2));
    });

    testWidgets('an undefined answer is explained without asking the AI', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        const ProblemSolutionScreen(problem: 'tan(90)'),
      );
      await tester.pumpAndSettle();
      expect(rig.requests, isEmpty);
      expect(find.textContaining('undefined'), findsWidgets);
      expect(find.text('Solve with AI'), findsOneWidget);
    });

    testWidgets('a scientific calculation is solved on the device', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        const ProblemSolutionScreen(problem: 'sin(30°) + log(100)'),
      );
      await tester.pumpAndSettle();
      expect(rig.requests, isEmpty);
      expect(find.text('Scientific calculation'), findsOneWidget);
      expect(find.text('Built-in solver'), findsOneWidget);
    });

    test('parse accepts fences and prose, and refuses an empty answer', () {
      final r = AiSolver.parse('p', '```json\n$_solutionJson\n```');
      expect(r.byAi, isTrue);
      expect(r.solved, isTrue);
      expect(r.answer, '80 km');
      expect(r.steps, hasLength(2));
      expect(r.plainText, contains('Solved by AI'));
      expect(
        AiSolver.parse('p', 'Here you go: $_solutionJson').title,
        'Work and rate',
      );

      expect(
        () => AiSolver.parse('p', '{"steps":[],"answer":"1"}'),
        throwsA(isA<SolverException>()),
      );
      expect(
        () => AiSolver.parse('p', '{"error":"Which triangle?"}'),
        throwsA(
          isA<SolverException>().having(
            (e) => e.message,
            'message',
            'Which triangle?',
          ),
        ),
      );
      expect(
        () => AiSolver.parse('p', 'nonsense'),
        throwsA(isA<SolverException>()),
      );
    });

    test('a long list of steps is capped', () {
      final steps = [
        for (var i = 0; i < 30; i++)
          {'explanation': 's$i', 'expression': 'e$i'},
      ];
      final r = AiSolver.parse(
        'p',
        jsonEncode({'answer': '1', 'steps': steps}),
      );
      expect(r.steps, hasLength(AiSolver.maxSteps));
    });
  });

  group('One step at a time', () {
    testWidgets('hides later steps and the answer until asked', (tester) async {
      await _pump(tester, const ProblemSolutionScreen(problem: '2x + 6 = 14'));
      final total = MathSolver.solve('2x + 6 = 14').steps.length;
      expect(find.text('ANSWER'), findsOneWidget);

      await tester.tap(find.text('One at a time'));
      await tester.pump();
      expect(find.text('ANSWER'), findsNothing);
      expect(find.text('Check my answer'), findsNothing);
      expect(find.text('Show next step (1 of $total shown)'), findsOneWidget);

      for (var shown = 1; shown < total; shown++) {
        await tester.tap(find.textContaining('Show next step'));
        await tester.pump();
      }
      expect(find.text('Show answer'), findsOneWidget);
      expect(find.text('ANSWER'), findsNothing);

      await tester.tap(find.text('Show answer'));
      await tester.pump();
      expect(find.text('ANSWER'), findsOneWidget);
      expect(find.text('Check my answer'), findsOneWidget);

      // Back to everything at once.
      await tester.tap(find.text('All steps'));
      await tester.pump();
      expect(find.text('ANSWER'), findsOneWidget);
    });
  });

  group('Small screens', () {
    testWidgets('input, step-by-step and AI offer fit 320pt', (tester) async {
      MathSolver.remember('2x + 6 = 14');
      await _pump(tester, const SolveProblemInputScreen());
      tester.view.physicalSize = const Size(320, 640) * 3;
      await tester.pump();
      expect(tester.takeException(), isNull);

      await _pump(tester, const ProblemSolutionScreen(problem: '2x + 6 = 14'));
      tester.view.physicalSize = const Size(320, 640) * 3;
      await tester.tap(find.text('One at a time'));
      await tester.pump();
      expect(tester.takeException(), isNull);

      await _pump(
        tester,
        const ProblemSolutionScreen(
          problem: 'A very long word problem that the built-in solver does not know about, asked on a small phone',
        ),
      );
      tester.view.physicalSize = const Size(320, 640) * 3;
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('History', () {
    test('is saved on the device and restored', () async {
      MathSolver.remember('2x + 6 = 14');
      MathSolver.remember('x² − 5x + 6 = 0');
      await Future<void>.delayed(Duration.zero);

      MathSolver.recentProblems.clear();
      await MathSolver.loadHistory();
      expect(MathSolver.recentProblems, ['x² − 5x + 6 = 0', '2x + 6 = 14']);

      // Something solved before the load finishes stays on top, no repeats.
      MathSolver.recentProblems
        ..clear()
        ..add('Derivative of x³');
      await MathSolver.loadHistory();
      expect(MathSolver.recentProblems.first, 'Derivative of x³');
      expect(MathSolver.recentProblems, hasLength(3));
    });

    test('keeps the newest ${MathSolver.historyLimit} and can forget', () {
      for (var i = 0; i < 30; i++) {
        MathSolver.remember('$i + 1');
      }
      expect(MathSolver.recentProblems, hasLength(MathSolver.historyLimit));
      expect(MathSolver.recentProblems.first, '29 + 1');
      MathSolver.forget('29 + 1');
      expect(MathSolver.recentProblems.first, '28 + 1');
    });

    testWidgets('Clear asks first, then empties the list for good', (
      tester,
    ) async {
      MathSolver.remember('2x + 6 = 14');
      await _pump(tester, const SolveProblemInputScreen());
      expect(find.widgetWithText(AppRow, '2x + 6 = 14'), findsOneWidget);
      expect(find.text('Algebra'), findsWidgets); // topic under the row

      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(find.text('Clear recent problems?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(MathSolver.recentProblems, isNotEmpty);

      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear').last);
      await tester.pumpAndSettle();
      expect(MathSolver.recentProblems, isEmpty);
      expect(find.widgetWithText(AppRow, '2x + 6 = 14'), findsNothing);
      expect(
        find.text(
          'Problems you solve will show up here so you can reopen them.',
        ),
        findsOneWidget,
      );
    });
  });
}

/// The widget carrying a semantics label (semantics are off in tests).
Finder _sem(String label) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.label == label,
);

/// Opens "Scan photo" and picks [option] from its sheet.
Future<void> _scanVia(WidgetTester tester, String option) async {
  await tester.tap(_sem('Scan a problem from a photo'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(option));
  await tester.pumpAndSettle();
}

/// Opens the Solver's calculator keypad (it starts closed).
Future<void> _openPad(WidgetTester tester) async {
  await tester.tap(_sem('Open calculator'));
  await tester.pumpAndSettle();
}
