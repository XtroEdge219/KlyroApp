import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:studybuddy/core/services/quiz/ai_client.dart';
import 'package:studybuddy/core/services/quiz/ai_settings.dart';
import 'package:studybuddy/core/services/quiz/mcq_generation.dart';
import 'package:studybuddy/core/services/quiz/quiz_errors.dart';
import 'package:studybuddy/core/services/quiz/quiz_pipeline.dart';
import 'package:studybuddy/core/services/quiz/quiz_source_file.dart';
import 'package:studybuddy/core/services/quiz/saved_quiz_store.dart';
import 'package:studybuddy/core/services/quiz/text_extraction.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/models/models.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

const _material =
    'Photosynthesis is the process by which green plants convert light energy '
    'into chemical energy. It takes place in the chloroplasts, which contain '
    'the pigment chlorophyll. During the light-dependent reactions water is '
    'split and oxygen is released. The Calvin cycle then uses carbon dioxide '
    'and ATP to build glucose. Plants need sunlight, water and carbon dioxide '
    'to carry out photosynthesis effectively.';

Uint8List _pdf(List<String> pages, {String? password}) {
  final doc = PdfDocument();
  if (password != null) doc.security.userPassword = password;
  for (final text in pages) {
    final page = doc.pages.add();
    page.graphics.drawString(
      text,
      PdfStandardFont(PdfFontFamily.helvetica, 12),
      bounds: const Rect.fromLTWH(20, 20, 480, 700),
    );
  }
  final bytes = Uint8List.fromList(doc.saveSync());
  doc.dispose();
  return bytes;
}

Uint8List _png() => Uint8List.fromList([
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0,
  0,
  0,
  0,
]);
Uint8List _jpg() => Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 0, 0]);
Uint8List _webp() => Uint8List.fromList([
  0x52,
  0x49,
  0x46,
  0x46,
  0,
  0,
  0,
  0,
  0x57,
  0x45,
  0x42,
  0x50,
  0,
]);

String _quizJson(int n, {String prefix = 'Q'}) => jsonEncode({
  'title': 'Photosynthesis basics',
  'subject': 'Biology',
  'questions': [
    for (var i = 0; i < n; i++)
      {
        'question':
            '$prefix$i: Which structure holds chlorophyll (variant $i)?',
        'options': ['Chloroplast$i', 'Nucleus$i', 'Ribosome$i', 'Vacuole$i'],
        'correctIndex': 0,
        'explanation': 'Chlorophyll is found in chloroplasts.',
        'topic': 'Photosynthesis',
      },
  ],
});

String _completion(String content) => jsonEncode({
  'choices': [
    {
      'finish_reason': 'stop',
      'message': {'role': 'assistant', 'content': content},
    },
  ],
});

AiClient _client(MockClientHandler handler, {AiSettings? settings}) => AiClient(
  settings:
      settings ??
      const AiSettings(
        baseUrl: 'https://ai.example.test/v1',
        apiKey: 'k',
        model: 'm',
      ),
  client: MockClient(handler),
);

QuizSourceFile _src(String name, Uint8List bytes, QuizFileKind kind) =>
    QuizSourceFile(
      name: name,
      bytes: bytes,
      kind: kind,
      mimeType: kind == QuizFileKind.pdf ? 'application/pdf' : 'image/png',
    );

void main() {
  group('QuizFileValidator', () {
    test('accepts a real PDF and the three image formats', () {
      expect(
        QuizFileValidator.validate('n.pdf', _pdf(['hello world'])).file?.kind,
        QuizFileKind.pdf,
      );
      expect(
        QuizFileValidator.validate('a.png', _png()).file?.mimeType,
        'image/png',
      );
      expect(
        QuizFileValidator.validate('a.JPG', _jpg()).file?.mimeType,
        'image/jpeg',
      );
      expect(
        QuizFileValidator.validate('a.webp', _webp()).file?.mimeType,
        'image/webp',
      );
    });

    test('rejects content that does not match its extension', () {
      final fakePdf = Uint8List.fromList(utf8.encode('just some text'));
      expect(
        QuizFileValidator.validate('notes.pdf', fakePdf).error,
        contains('valid PDF'),
      );
      expect(
        QuizFileValidator.validate('pic.png', fakePdf).error,
        contains('valid PNG'),
      );
      // A PNG renamed to .pdf must not pass either.
      expect(QuizFileValidator.validate('pic.pdf', _png()).file, isNull);
    });

    test('rejects unsupported types, HEIC and empty files', () {
      expect(QuizFileValidator.precheck('a.docx', 10), contains('Unsupported'));
      expect(QuizFileValidator.precheck('a.heic', 10), contains('HEIC'));
      expect(QuizFileValidator.precheck('a.pdf', 0), contains('empty'));
      expect(
        QuizFileValidator.validate('a.png', Uint8List(0)).error,
        contains('empty'),
      );
      expect(QuizFileValidator.validate('a.png', null).file, isNull);
    });

    test('enforces size limits before reading the file', () {
      expect(
        QuizFileValidator.precheck('big.pdf', QuizFileLimits.maxPdfBytes + 1),
        contains('limit'),
      );
      expect(
        QuizFileValidator.precheck('big.png', QuizFileLimits.maxImageBytes + 1),
        contains('limit'),
      );
      expect(QuizFileValidator.precheck('ok.pdf', 1024), isNull);
    });

    test('batch: skips oversized files without reading them', () async {
      var read = false;
      final batch = await QuizFileValidator.validateBatch([], [
        PickedQuizFile(
          name: 'huge.pdf',
          size: QuizFileLimits.maxPdfBytes + 5,
          read: () async {
            read = true;
            return Uint8List(1);
          },
        ),
      ]);
      expect(read, isFalse);
      expect(batch.accepted, isEmpty);
      expect(batch.rejected.single.name, 'huge.pdf');
    });

    test('batch: rejects duplicates and caps the file count', () async {
      final png = _png();
      final first = await QuizFileValidator.validateBatch([], [
        PickedQuizFile.memory('a.png', png),
      ]);
      expect(first.accepted, hasLength(1));
      final dup = await QuizFileValidator.validateBatch(first.accepted, [
        PickedQuizFile.memory('a.png', png),
      ]);
      expect(dup.accepted, isEmpty);
      expect(dup.rejected.single.reason, contains('already added'));

      final many = await QuizFileValidator.validateBatch([], [
        for (var i = 0; i < QuizFileLimits.maxFiles + 2; i++)
          PickedQuizFile.memory('p$i.png', Uint8List.fromList([..._png(), i])),
      ]);
      expect(many.accepted, hasLength(QuizFileLimits.maxFiles));
      expect(many.rejected, hasLength(2));
    });

    test('batch: a read failure becomes a rejection, not a crash', () async {
      final batch = await QuizFileValidator.validateBatch([], [
        PickedQuizFile(name: 'x.pdf', size: 10, read: () async => throw 'boom'),
      ]);
      expect(batch.rejected, hasLength(1));
    });
  });

  group('McqParser', () {
    int idN = 0;
    String newId() => 'id${idN++}';

    test('keeps the correct answer attached after shuffling', () {
      for (var seed = 0; seed < 30; seed++) {
        final r = McqParser.parse(
          _quizJson(1),
          difficulty: 2,
          fallbackTopic: 'T',
          newId: newId,
          random: math.Random(seed),
        );
        final q = r.questions.single;
        expect(q.options, hasLength(4));
        expect(q.options.toSet(), hasLength(4));
        expect(q.options[q.correct], 'Chloroplast0');
        expect(q.difficulty, 2);
      }
    });

    test('tolerates code fences, letter answers and option prefixes', () {
      final raw = '''```json
{"questions":[{"question":"Which gas do plants absorb?","options":["A. Oxygen","B. Carbon dioxide","C. Helium","D. Neon"],"answer":"B","explanation":"CO2 is used in the Calvin cycle."}]}
```''';
      final r = McqParser.parse(
        raw,
        difficulty: 1,
        fallbackTopic: 'Bio',
        newId: newId,
        random: math.Random(1),
      );
      final q = r.questions.single;
      expect(q.options[q.correct], 'Carbon dioxide');
      expect(q.options.any((o) => o.startsWith('B.')), isFalse);
      expect(q.topic, 'Bio');
    });

    test('drops questions without exactly four distinct options', () {
      final raw = jsonEncode({
        'questions': [
          {
            'question': 'Three options only?',
            'options': ['a', 'b', 'c'],
            'correctIndex': 0,
          },
          {
            'question': 'Duplicate options here?',
            'options': ['a', 'a', 'b', 'c'],
            'correctIndex': 0,
          },
          {
            'question': 'Index out of range?',
            'options': ['a', 'b', 'c', 'd'],
            'correctIndex': 9,
          },
          {
            'question': 'This one is fine?',
            'options': ['a', 'b', 'c', 'd'],
            'correctIndex': 2,
          },
        ],
      });
      final r = McqParser.parse(
        raw,
        difficulty: 2,
        fallbackTopic: 'T',
        newId: newId,
        random: math.Random(2),
      );
      expect(r.questions, hasLength(1));
      expect(r.questions.single.text, 'This one is fine?');
    });

    test('removes duplicate questions', () {
      final one = {
        'question': 'Same question?',
        'options': ['a', 'b', 'c', 'd'],
        'correctIndex': 1,
      };
      final r = McqParser.parse(
        jsonEncode({
          'questions': [one, one],
        }),
        difficulty: 2,
        fallbackTopic: 'T',
        newId: newId,
        random: math.Random(3),
      );
      expect(r.questions, hasLength(1));
    });

    test('garbage input yields no questions or a format error', () {
      try {
        final r = McqParser.parse(
          'I cannot help with that.',
          difficulty: 2,
          fallbackTopic: 'T',
          newId: newId,
          random: math.Random(4),
        );
        expect(r.questions, isEmpty);
      } on FormatException {
        // Also acceptable: the generator treats it as "no usable questions".
      }
    });
  });

  group('AiClient', () {
    test('XtroEdge AI goes through the Messages route', () async {
      late http.Request seen;
      final c = _client(
        (req) async {
          seen = req;
          return http.Response(
            jsonEncode({
              'content': [
                {'type': 'text', 'text': '{"ok":'},
                {'type': 'text', 'text': 'true}'},
              ],
              'stop_reason': 'end_turn',
            }),
            200,
          );
        },
        settings: const AiSettings(
          baseUrl: 'https://api-code.xtroedge.com/api/v1/',
          apiKey: 'xek_k',
          model: 'pro',
        ),
      );
      final out = await c.chat([
        const AiMessage.system('Reply in JSON.'),
        AiMessage.user(
          'Read this',
          images: [
            AiImage(Uint8List.fromList([1, 2, 3]), 'image/jpg'),
          ],
        ),
      ], json: true);
      expect(out, '{"ok":true}');
      expect(
        seen.url.toString(),
        'https://api-code.xtroedge.com/api/v1/messages',
      );
      expect(seen.headers['x-api-key'], 'xek_k');
      expect(seen.headers.containsKey('Authorization'), isFalse);
      final body = jsonDecode(seen.body) as Map;
      expect(body['model'], 'pro');
      expect(body['system'], 'Reply in JSON.');
      expect(body.containsKey('temperature'), isFalse);
      expect(body.containsKey('response_format'), isFalse);
      expect(body['messages'], [
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': 'Read this'},
            {
              'type': 'image',
              'source': {
                'type': 'base64',
                'media_type': 'image/jpeg',
                'data': 'AQID',
              },
            },
          ],
        },
      ]);
    });

    test('XtroEdge errors show the provider detail', () async {
      final c = _client(
        (req) async => http.Response('{"detail":"Not authenticated"}', 401),
        settings: const AiSettings(
          baseUrl: 'https://api-code.xtroedge.com/api/v1',
          apiKey: 'xek_bad',
          model: 'pro',
        ),
      );
      await expectLater(
        c.chat([const AiMessage.user('hi')]),
        throwsA(
          isA<AiException>()
              .having((e) => e.kind, 'kind', AiErrorKind.auth)
              .having(
                (e) => e.message,
                'message',
                contains('Not authenticated'),
              ),
        ),
      );
    });

    test('sends model, key and JSON mode; returns the message text', () async {
      late http.Request seen;
      final c = _client((req) async {
        seen = req;
        return http.Response(_completion('hello'), 200);
      });
      final out = await c.chat([const AiMessage.user('hi')], json: true);
      expect(out, 'hello');
      expect(
        seen.url.toString(),
        'https://ai.example.test/v1/chat/completions',
      );
      expect(seen.headers['Authorization'], 'Bearer k');
      final body = jsonDecode(seen.body) as Map;
      expect(body['model'], 'm');
      expect(body['response_format'], {'type': 'json_object'});
    });

    test(
      'retries without response_format when the provider rejects it',
      () async {
        var calls = 0;
        final c = _client((req) async {
          calls++;
          final body = jsonDecode(req.body) as Map;
          if (body.containsKey('response_format')) {
            return http.Response(
              jsonEncode({
                'error': {'message': 'response_format not supported'},
              }),
              400,
            );
          }
          return http.Response(_completion('{"ok":true}'), 200);
        });
        expect(
          await c.chat([const AiMessage.user('x')], json: true),
          '{"ok":true}',
        );
        expect(calls, 2);
      },
    );

    test('maps HTTP failures to friendly errors', () async {
      Future<AiException> failWith(int status) async {
        final c = _client((_) async => http.Response('{}', status));
        try {
          await c.chat([const AiMessage.user('x')]);
        } on AiException catch (e) {
          return e;
        }
        throw StateError('expected failure');
      }

      expect((await failWith(401)).kind, AiErrorKind.auth);
      expect((await failWith(429)).kind, AiErrorKind.rateLimit);
      expect((await failWith(429)).retryable, isTrue);
      expect((await failWith(500)).kind, AiErrorKind.server);
    });

    test('network failure and empty responses are reported', () async {
      final down = _client((_) async => throw http.ClientException('offline'));
      expect(
        () => down.chat([const AiMessage.user('x')]),
        throwsA(
          isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.network),
        ),
      );
      final empty = _client((_) async => http.Response(_completion('  '), 200));
      expect(
        () => empty.chat([const AiMessage.user('x')]),
        throwsA(isA<AiException>()),
      );
    });

    test('refuses to call out without configuration', () {
      final c = _client(
        (_) async => http.Response('{}', 200),
        settings: const AiSettings(
          baseUrl: 'https://x.test/v1',
          apiKey: '',
          model: 'm',
        ),
      );
      expect(
        () => c.chat([const AiMessage.user('x')]),
        throwsA(
          isA<AiException>().having(
            (e) => e.kind,
            'kind',
            AiErrorKind.notConfigured,
          ),
        ),
      );
    });

    test('a local server needs no key', () {
      const s = AiSettings(
        baseUrl: 'http://localhost:11434/v1',
        apiKey: '',
        model: 'llama',
      );
      expect(s.isConfigured, isTrue);
    });
  });

  group('AiMcqGenerator', () {
    test('returns the requested number of questions', () async {
      final gen = AiMcqGenerator(
        _client((_) async => http.Response(_completion(_quizJson(5)), 200)),
        random: math.Random(1),
      );
      final quiz = await gen.generate(
        const QuizRequest(
          text: _material,
          count: 5,
          difficulty: 3,
          sourceLabel: 'Bio',
        ),
      );
      expect(quiz.questions, hasLength(5));
      expect(quiz.usedAi, isTrue);
      expect(quiz.title, 'Photosynthesis basics');
      for (final q in quiz.questions) {
        expect(q.options, hasLength(4));
        expect(q.correct, inInclusiveRange(0, 3));
        expect(q.difficulty, 3);
      }
    });

    test('puts material, count and difficulty in the prompt', () async {
      late Map body;
      final gen = AiMcqGenerator(
        _client((req) async {
          body = jsonDecode(req.body) as Map;
          return http.Response(_completion(_quizJson(4)), 200);
        }),
      );
      await gen.generate(
        const QuizRequest(
          text: _material,
          count: 4,
          difficulty: 1,
          sourceLabel: 'Bio',
        ),
      );
      final prompt = jsonEncode(body['messages']);
      expect(prompt, contains('Calvin cycle'));
      expect(prompt, contains('4'));
      expect(prompt.toLowerCase(), contains('easy'));
    });

    test(
      'a short quiz sends less material and a matching answer cap',
      () async {
        late Map body;
        final gen = AiMcqGenerator(
          _client((req) async {
            body = jsonDecode(req.body) as Map;
            return http.Response(_completion(_quizJson(5)), 200);
          }),
        );
        await gen.generate(
          QuizRequest(
            text: List.filled(4000, 'chlorophyll absorbs light').join(' '),
            count: 5,
            difficulty: 2,
            sourceLabel: 'Bio',
          ),
        );
        final prompt = (body['messages'] as List).last['content'] as String;
        expect(TextBudget.forQuestions(5), lessThan(TextBudget.maxChars));
        expect(
          prompt.length,
          lessThan(TextBudget.forQuestions(5) + 2500),
          reason: 'material + the fixed instructions',
        );
        expect(body['max_tokens'], AiBudget.quiz(5));
      },
    );

    test('asks once more when the first answer is short', () async {
      var calls = 0;
      final gen = AiMcqGenerator(
        _client((_) async {
          calls++;
          return http.Response(
            _completion(
              calls == 1
                  ? _quizJson(2, prefix: 'A')
                  : _quizJson(3, prefix: 'B'),
            ),
            200,
          );
        }),
      );
      final quiz = await gen.generate(
        const QuizRequest(
          text: _material,
          count: 5,
          difficulty: 2,
          sourceLabel: 'Bio',
        ),
      );
      expect(calls, 2);
      expect(quiz.questions, hasLength(5));
    });

    test('surfaces provider errors as QuizException', () async {
      final gen = AiMcqGenerator(
        _client((_) async => http.Response('{}', 401)),
      );
      expect(
        () => gen.generate(
          const QuizRequest(
            text: _material,
            count: 3,
            difficulty: 2,
            sourceLabel: 'x',
          ),
        ),
        throwsA(
          isA<QuizException>().having(
            (e) => e.kind,
            'kind',
            QuizErrorKind.aiFailed,
          ),
        ),
      );
    });

    test('fails clearly when the model returns nothing usable', () async {
      final gen = AiMcqGenerator(
        _client(
          (_) async => http.Response(_completion('{"questions":[]}'), 200),
        ),
      );
      expect(
        () => gen.generate(
          const QuizRequest(
            text: _material,
            count: 3,
            difficulty: 2,
            sourceLabel: 'x',
          ),
        ),
        throwsA(isA<QuizException>()),
      );
    });
  });

  group('OfflineMcqGenerator', () {
    test('builds valid four-option questions from text', () async {
      final quiz = await OfflineMcqGenerator().generate(
        const QuizRequest(
          text: _material,
          count: 4,
          difficulty: 2,
          sourceLabel: 'Biology notes',
        ),
      );
      expect(quiz.usedAi, isFalse);
      expect(quiz.questions, isNotEmpty);
      for (final q in quiz.questions) {
        expect(q.options, hasLength(4));
        expect(q.options.toSet(), hasLength(4));
        expect(q.correct, inInclusiveRange(0, 3));
        expect(q.text, isNotEmpty);
      }
    });
  });

  group('DocumentTextExtractor', () {
    test('reads the text layer of a real PDF', () async {
      final file = _src(
        'bio.pdf',
        _pdf([_material, 'Second page about mitochondria.']),
        QuizFileKind.pdf,
      );
      final r = await DocumentTextExtractor().extract(file);
      expect(r.pages, 2);
      expect(r.text, contains('Photosynthesis'));
      expect(r.text, contains('mitochondria'));
      expect(r.usedOcr, isFalse);
    });

    test('password-protected PDF gives a specific error', () async {
      final file = _src(
        'locked.pdf',
        _pdf([_material], password: 'secret'),
        QuizFileKind.pdf,
      );
      expect(
        () => DocumentTextExtractor().extract(file),
        throwsA(
          isA<QuizException>().having(
            (e) => e.kind,
            'kind',
            QuizErrorKind.protectedPdf,
          ),
        ),
      );
    });

    test('a PDF with no text layer is reported as a scan', () async {
      final file = _src('scan.pdf', _pdf(['']), QuizFileKind.pdf);
      expect(
        () => DocumentTextExtractor().extract(file),
        throwsA(
          isA<QuizException>().having(
            (e) => e.kind,
            'kind',
            QuizErrorKind.noText,
          ),
        ),
      );
    });

    test('a damaged PDF is reported as corrupt', () async {
      final bytes = Uint8List.fromList(
        utf8.encode('%PDF-1.4\nthis is not a pdf'),
      );
      expect(
        () => DocumentTextExtractor().extract(
          _src('bad.pdf', bytes, QuizFileKind.pdf),
        ),
        throwsA(
          isA<QuizException>().having(
            (e) => e.kind,
            'kind',
            anyOf(QuizErrorKind.corruptPdf, QuizErrorKind.noText),
          ),
        ),
      );
    });

    test('images need an OCR engine', () async {
      expect(
        () => DocumentTextExtractor().extract(
          _src('a.png', _png(), QuizFileKind.image),
        ),
        throwsA(
          isA<QuizException>().having(
            (e) => e.kind,
            'kind',
            QuizErrorKind.aiNotConfigured,
          ),
        ),
      );
    });

    test('vision OCR sends the image and cleans the text', () async {
      late Map body;
      final ocr = AiVisionOcrEngine(
        _client((req) async {
          body = jsonDecode(req.body) as Map;
          return http.Response(_completion('  $_material  '), 200);
        }),
      );
      final r = await DocumentTextExtractor(ocr: ocr)
          .extract(_src('page.png', _png(), QuizFileKind.image));
      expect(r.usedOcr, isTrue);
      expect(r.text, startsWith('Photosynthesis'));
      final content =
          ((body['messages'] as List).first as Map)['content'] as List;
      final image =
          content.firstWhere((p) => (p as Map)['type'] == 'image_url') as Map;
      expect(
        (image['image_url'] as Map)['url'],
        startsWith('data:image/png;base64,'),
      );
    });

    test('OCR that finds nothing becomes a noText error', () async {
      final ocr = AiVisionOcrEngine(
        _client((_) async => http.Response(_completion('NO_TEXT'), 200)),
      );
      expect(
        () =>
            DocumentTextExtractor(ocr: ocr)
                .extract(_src('blank.png', _png(), QuizFileKind.image)),
        throwsA(
          isA<QuizException>().having(
            (e) => e.kind,
            'kind',
            QuizErrorKind.noText,
          ),
        ),
      );
    });
  });

  group('QuizPipeline (PDF + image → MCQs)', () {
    QuizPipeline pipeline(MockClientHandler handler) {
      final client = _client(handler);
      return QuizPipeline(
        extractor: DocumentTextExtractor(ocr: AiVisionOcrEngine(client)),
        generator: AiMcqGenerator(client, random: math.Random(7)),
      );
    }

    test('PDF upload produces a quiz and reports each stage', () async {
      final prompts = <String>[];
      final p = pipeline((req) async {
        prompts.add(req.body);
        return http.Response(_completion(_quizJson(6)), 200);
      });
      final stages = <QuizStage>[];
      final build = await p.run(
        [
          _src('Biology Ch3.pdf', _pdf([_material]), QuizFileKind.pdf),
        ],
        count: 6,
        difficulty: 2,
        onProgress: (s, _) {
          if (stages.isEmpty || stages.last != s) stages.add(s);
        },
      );
      expect(build.quiz.questions, hasLength(6));
      expect(build.sourceNames, ['Biology Ch3.pdf']);
      expect(build.quiz.questions.every((q) => q.options.length == 4), isTrue);
      expect(stages, [
        QuizStage.reading,
        QuizStage.extracting,
        QuizStage.generating,
        QuizStage.finalizing,
      ]);
      // The PDF's own words reached the model.
      expect(prompts.single, contains('chloroplasts'));
    });

    test('image upload goes through OCR and then generation', () async {
      var calls = 0;
      final p = pipeline((req) async {
        calls++;
        final body = jsonDecode(req.body) as Map;
        final hasImage = jsonEncode(body['messages']).contains('image_url');
        return http.Response(
          _completion(hasImage ? _material : _quizJson(3)),
          200,
        );
      });
      final build = await p.run(
        [_src('whiteboard.png', _png(), QuizFileKind.image)],
        count: 3,
        difficulty: 1,
      );
      expect(calls, 2);
      expect(build.usedOcr, isTrue);
      expect(build.quiz.questions, hasLength(3));
    });

    test('mixed PDF + image combines both sources', () async {
      final seen = <String>[];
      final p = pipeline((req) async {
        final text = jsonEncode((jsonDecode(req.body) as Map)['messages']);
        if (text.contains('image_url')) {
          return http.Response(
            _completion(
              'Cell respiration happens in the mitochondria of every cell.'
              ' ATP is produced there and used for almost every process in the body.',
            ),
            200,
          );
        }
        seen.add(text);
        return http.Response(_completion(_quizJson(4)), 200);
      });
      final build = await p.run(
        [
          _src('a.pdf', _pdf([_material]), QuizFileKind.pdf),
          _src('b.png', _png(), QuizFileKind.image),
        ],
        count: 4,
        difficulty: 2,
      );
      expect(build.sourceNames, ['a.pdf', 'b.png']);
      expect(seen.single, contains('Calvin cycle'));
      expect(seen.single, contains('mitochondria'));
    });

    test('too little text is rejected', () async {
      final p = pipeline(
        (_) async => http.Response(_completion(_quizJson(3)), 200),
      );
      expect(
        () => p.run(
          [
            _src(
              'tiny.pdf',
              _pdf(['Hello there, short note.']),
              QuizFileKind.pdf,
            ),
          ],
          count: 3,
          difficulty: 2,
        ),
        throwsA(
          isA<QuizException>().having(
            (e) => e.kind,
            'kind',
            QuizErrorKind.noText,
          ),
        ),
      );
    });

    test('cancelling stops the run', () async {
      final p = pipeline(
        (_) async => http.Response(_completion(_quizJson(3)), 200),
      );
      final token = QuizCancelToken()..cancel();
      expect(
        () => p.run(
          [
            _src('a.pdf', _pdf([_material]), QuizFileKind.pdf),
          ],
          count: 3,
          difficulty: 2,
          cancel: token,
        ),
        throwsA(
          isA<QuizException>().having(
            (e) => e.kind,
            'kind',
            QuizErrorKind.cancelled,
          ),
        ),
      );
    });

    test('regenerate reuses the stored text without touching files', () async {
      var calls = 0;
      final p = pipeline((_) async {
        calls++;
        return http.Response(_completion(_quizJson(4, prefix: 'N')), 200);
      });
      final build = await p.regenerate(
        sourceText: _material,
        sourceNames: const ['bio.pdf'],
        count: 4,
        difficulty: 3,
      );
      expect(calls, 1);
      expect(build.quiz.questions, hasLength(4));
      expect(build.sourceText, _material);
    });

    test('titles come from the file names', () {
      expect(QuizPipeline.labelFor(['Chapter 3.pdf']), 'Chapter 3');
      expect(QuizPipeline.labelFor(['a.pdf', 'b.png', 'c.png']), 'a + 2 more');
    });
  });

  group('Saved quizzes', () {
    SavedQuiz sample() => SavedQuiz(
      id: 'qz1',
      title: 'Bio',
      createdAt: DateTime(2026, 1, 2),
      difficulty: 2,
      sourceNames: const ['bio.pdf'],
      sourceText: _material,
      questions: const [
        McqQuestion(
          id: 'q1',
          subject: 'Biology',
          topic: 'Cells',
          text: 'Where is chlorophyll?',
          options: ['Chloroplast', 'Nucleus', 'Ribosome', 'Vacuole'],
          correct: 0,
          explanation: 'In chloroplasts.',
        ),
        McqQuestion(
          id: 'q2',
          subject: 'Biology',
          topic: 'Cells',
          text: 'Which gas is released?',
          options: ['Oxygen', 'Helium', 'Neon', 'Argon'],
          correct: 0,
          explanation: 'Oxygen is released.',
        ),
      ],
    );

    test('JSON round trip keeps questions, answers and scores', () {
      final attempted = sample().withAttempt([0, 2]);
      final back = SavedQuiz.fromJson(
        (jsonDecode(jsonEncode(attempted.toJson())) as Map)
            .cast<String, Object?>(),
      );
      expect(back.title, 'Bio');
      expect(back.questions, hasLength(2));
      expect(back.questions.first.options, [
        'Chloroplast',
        'Nucleus',
        'Ribosome',
        'Vacuole',
      ]);
      expect(back.lastAnswers, [0, 2]);
      expect(back.attempts, 1);
      expect(back.lastPercent, 50);
      expect(back.bestPercent, 50);
    });

    test('best score only goes up', () {
      final a = sample().withAttempt([0, 0]).withAttempt([1, 1]);
      expect(a.attempts, 2);
      expect(a.lastPercent, 0);
      expect(a.bestPercent, 100);
    });

    test('AppState saves, replaces, persists and deletes', () async {
      final store = MemorySavedQuizStore();
      final state = AppState(seed: false);
      await state.attachQuizStore(store);
      state.saveQuiz(sample());
      expect(state.savedQuizzes, hasLength(1));
      state.saveQuiz(sample());
      expect(state.savedQuizzes, hasLength(1), reason: 'same id replaces');

      state.recordSavedQuizAttempt('qz1', [0, 0]);
      expect(state.savedQuizById('qz1')!.bestPercent, 100);
      expect(store.stored.single.attempts, 1, reason: 'persisted');

      final reopened = AppState(seed: false);
      await reopened.attachQuizStore(store);
      expect(reopened.savedQuizzes.single.id, 'qz1');

      state.deleteSavedQuiz('qz1');
      expect(state.savedQuizzes, isEmpty);
      expect(store.stored, isEmpty);
    });
  });
}
