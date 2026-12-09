import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:studybuddy/core/services/quiz/ai_client.dart';
import 'package:studybuddy/core/services/quiz/ai_settings.dart';
import 'package:studybuddy/core/services/quiz/quiz_services.dart';
import 'package:studybuddy/core/services/study_ai.dart';
import 'package:studybuddy/core/services/study_chat_ai.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/student/student_home_and_chat.dart';

const _settings = AiSettings(
  baseUrl: 'https://ai.test/v1',
  apiKey: 'k',
  model: 'm',
);

final _doc = LibraryDoc(
  id: 'n1',
  title: 'Cell notes',
  subject: 'Biology',
  pages: 4,
  kind: DocKind.note,
  addedAt: DateTime(2026, 1, 1),
  topics: const ['Mitochondria'],
  content:
      'Mitochondria are the organelles that release usable energy from food. '
      'They produce ATP through cellular respiration inside the cell.\n\n'
      'The nucleus stores the genetic material of the cell as DNA.',
);

/// An AI endpoint that records every request body and answers with [reply].
class _FakeAi {
  final List<Map<String, dynamic>> requests = [];
  String reply;
  int status;
  _FakeAi(this.reply, {this.status = 200});

  AiClient client() => AiClient(
    settings: _settings,
    client: MockClient((req) async {
      requests.add(jsonDecode(req.body) as Map<String, dynamic>);
      if (status != 200) {
        return http.Response(
          jsonEncode({
            'error': {'message': 'nope'},
          }),
          status,
        );
      }
      return http.Response(
        jsonEncode({
          'choices': [
            {
              'message': {'content': reply},
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    }),
  );

  String get system =>
      (requests.last['messages'] as List).first['content'] as String;
  List get messages => requests.last['messages'] as List;
}

ChatMessage _m(bool user, String text) => ChatMessage(
  id: text,
  fromUser: user,
  text: text,
  time: DateTime(2026, 1, 1),
);

void main() {
  group('StudyChatAi', () {
    test('without AI it answers offline', () async {
      final r = await const StudyChatAi(null).answer(
        question: 'What do mitochondria do?',
        history: const [],
        doc: _doc,
        allDocs: [_doc],
      );
      expect(r.usedAi, isFalse);
      expect(r.error, isNull);
      expect(r.reply.source, AnswerSource.notes);
    });

    test('sends the matching passage and cites it', () async {
      final ai = _FakeAi('Mitochondria make ATP.');
      final r = await StudyChatAi(ai.client()).answer(
        question: 'What do mitochondria do?',
        history: [_m(true, 'What do mitochondria do?')],
        doc: _doc,
        allDocs: [_doc],
      );
      expect(r.usedAi, isTrue);
      expect(r.reply.text, 'Mitochondria make ATP.');
      expect(r.reply.source, AnswerSource.notes);
      expect(r.reply.citations.single, startsWith('Cell notes · p.'));
      expect(ai.system, contains('release usable energy from food'));
      expect(ai.system, contains('ONLY from these excerpts'));
      // The question is sent once, as the last user turn.
      expect(ai.messages.last['content'], 'What do mitochondria do?');
      expect(
        ai.messages.where((m) => m['content'] == 'What do mitochondria do?'),
        hasLength(1),
      );
    });

    test(
      'keeps the request small: recent turns, clipped, capped answer',
      () async {
        final ai = _FakeAi('Short answer.');
        final long = 'Long earlier answer. ' * 200;
        await StudyChatAi(ai.client()).general(
          question: 'And why?',
          history: [
            for (var i = 0; i < 10; i++) ...[
              _m(true, 'Question $i'),
              _m(false, i == 9 ? long : 'Answer $i'),
            ],
          ],
        );
        final turns = ai.messages.skip(1).toList(); // after the system prompt
        expect(turns, hasLength(7), reason: '6 recent turns + the question');
        expect(turns.first['content'], 'Question 7');
        final clipped = turns[turns.length - 2]['content'] as String;
        expect(clipped.length, lessThanOrEqualTo(801));
        expect(clipped, endsWith('…'));
        expect(ai.requests.last['max_tokens'], AiBudget.chat);
        expect(ai.system, contains('under 150 words'));
      },
    );

    test('grounded + NOT_IN_NOTES becomes a "not found" reply', () async {
      final ai = _FakeAi('NOT_IN_NOTES');
      final r = await StudyChatAi(ai.client()).answer(
        question: 'Who won the 1966 world cup?',
        history: const [],
        doc: _doc,
        groundedOnly: true,
      );
      expect(r.reply.source, AnswerSource.notFound);
      expect(r.reply.citations, isEmpty);
    });

    test('grounded answers off lets the model use general knowledge', () async {
      final ai = _FakeAi('Not in your notes, but generally: England won.');
      final r = await StudyChatAi(ai.client()).answer(
        question: 'Who won the 1966 world cup?',
        history: const [],
        doc: _doc,
        groundedOnly: false,
      );
      expect(r.reply.source, AnswerSource.general);
      expect(ai.system, isNot(contains('ONLY from these excerpts')));
    });

    test('a strict chat with no matching text never calls the model for facts '
        'it cannot ground', () async {
      final ai = _FakeAi('NOT_IN_NOTES');
      await StudyChatAi(ai.client()).answer(
        question: 'Explain quantum tunnelling',
        history: const [],
        doc: LibraryDoc(
          id: 'e',
          title: 'Empty',
          subject: 'Physics',
          pages: 1,
          kind: DocKind.note,
          addedAt: DateTime(2026),
        ),
      );
      expect(ai.system, contains('NOT_IN_NOTES'));
      expect(ai.system, contains('no matching text'));
    });

    test('greetings are handled offline without spending a request', () async {
      final ai = _FakeAi('should not be used');
      final r = await StudyChatAi(ai.client())
          .answer(question: 'hi', history: const [], doc: _doc);
      expect(ai.requests, isEmpty);
      expect(r.usedAi, isFalse);
    });

    test('history is trimmed and starts with a user turn', () async {
      final ai = _FakeAi('ok');
      final history = [
        _m(false, 'old assistant line'),
        for (var i = 0; i < 12; i++) _m(i.isEven, 'turn $i'),
      ];
      await StudyChatAi(ai.client()).answer(
        question: 'turn 11',
        history: history,
        doc: _doc,
        groundedOnly: false,
      );
      // system + at most 8 history turns + question
      expect(ai.messages.length, lessThanOrEqualTo(10));
      expect(ai.messages[1]['role'], 'user');
    });

    test('a failing model falls back offline and reports why', () async {
      final ai = _FakeAi('', status: 500);
      final r = await StudyChatAi(ai.client()).answer(
        question: 'What do mitochondria do?',
        history: const [],
        doc: _doc,
        allDocs: [_doc],
      );
      expect(r.usedAi, isFalse);
      expect(r.error, isNotNull);
      expect(r.reply.source, AnswerSource.notes);
    });

    test('follow-ups rewrite the previous answer', () async {
      final ai = _FakeAi('Think of them as tiny power plants.');
      final r = await StudyChatAi(ai.client()).followUp(
        question: 'What do mitochondria do?',
        lastAnswer: 'They produce ATP.',
        simple: true,
        carry: const StudyAiReply('x', source: AnswerSource.notes),
      );
      expect(r.reply.text, 'Think of them as tiny power plants.');
      expect(r.reply.source, AnswerSource.notes);
      expect(
        (ai.messages.last['content'] as String),
        contains('They produce ATP.'),
      );
    });
  });

  testWidgets('chat screen answers with the real model and labels it', (
    tester,
  ) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final ai = _FakeAi('Mitochondria release energy as ATP.');
    final services = QuizServices(
      aiSettings: AiSettingsController(initial: _settings),
      httpClient: () => MockClient((req) async {
        ai.requests.add(jsonDecode(req.body) as Map<String, dynamic>);
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'content': ai.reply},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    final state = AppState()
      ..signIn(
        const UserProfile(
          name: 'Jane Doe',
          email: 'jane@oxford.edu',
          role: UserRole.student,
          affiliation: 'Year 2',
          institution: 'Oxford',
        ),
      );
    final doc = state.docs.first;
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: QuizServicesScope(
          services: services,
          child: CupertinoApp(
            theme: appCupertinoTheme,
            home: AiStudyChatScreen(docId: doc.id),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    await tester.enterText(
      find.byType(CupertinoTextField),
      'Explain superposition',
    );
    await tester.pump();
    await tester.tap(find.byIcon(CupertinoIcons.arrow_up));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.bySemanticsLabel('StudyBuddy AI is typing'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pumpAndSettle();

    expect(ai.requests, hasLength(1));
    expect(find.text('Mitochondria release energy as ATP.'), findsOneWidget);
    expect(find.text('StudyBuddy AI'), findsWidgets);
    expect(state.chatFor(doc.id).last.fromUser, isFalse);
  });
}
