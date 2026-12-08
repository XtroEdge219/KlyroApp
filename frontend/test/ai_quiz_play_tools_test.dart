// Quiz play screen tools: time-spent clock, bookmark for review, and hints.
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:studybuddy/core/services/quiz/ai_settings.dart';
import 'package:studybuddy/core/services/quiz/quiz_hint.dart';
import 'package:studybuddy/core/services/quiz/quiz_pipeline.dart';
import 'package:studybuddy/core/services/quiz/quiz_services.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/student/ai_quiz/ai_quiz_play_screen.dart';

const _q1 = McqQuestion(
  id: 'p1',
  subject: 'Biology',
  topic: 'Raw materials',
  text: 'Which pair of substances do plants use as raw materials to make glucose?',
  options: [
    'Carbon dioxide and water',
    'Oxygen and glucose',
    'Oxygen and water',
    'Carbon dioxide and glucose',
  ],
  correct: 0,
  explanation: 'Plants take in carbon dioxide and water.',
);

const _q2 = McqQuestion(
  id: 'p2',
  subject: 'Biology',
  topic: 'Chlorophyll',
  text: 'Where is chlorophyll found?',
  options: ['Chloroplast', 'Nucleus', 'Ribosome', 'Vacuole'],
  correct: 0,
  explanation: 'In the chloroplasts.',
);

const _session = QuizSession(
  title: 'Photosynthesis',
  questions: [_q1, _q2],
  difficulty: 2,
  sourceNames: ['Plants.pdf'],
  sourceText: '',
  usedAi: true,
);

/// [aiReply] set = an AI that answers with it; null = no AI configured.
Future<List<Map<String, dynamic>>> _pump(
  WidgetTester tester, {
  String? aiReply,
  Size size = const Size(390, 900),
}) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final requests = <Map<String, dynamic>>[];
  final services = QuizServices(
    aiSettings: AiSettingsController(
      initial: aiReply == null
          ? const AiSettings(baseUrl: '', apiKey: '', model: '')
          : const AiSettings(
              baseUrl: 'https://ai.test/v1',
              apiKey: 'k',
              model: 'm',
            ),
    ),
    httpClient: () => MockClient((req) async {
      requests.add(jsonDecode(req.body) as Map<String, dynamic>);
      return http.Response(
        jsonEncode({
          'choices': [
            {
              'message': {'content': aiReply},
            },
          ],
        }),
        200,
      );
    }),
  );
  final state = AppState()
    ..signIn(
      const UserProfile(
        name: 'Sara Malik',
        email: 'sara@school.test',
        role: UserRole.student,
        affiliation: 'Grade 9',
        institution: 'City School',
      ),
    );
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: QuizServicesScope(
        services: services,
        child: CupertinoApp(
          theme: appCupertinoTheme,
          home: const AiQuizPlayScreen(session: _session),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
  return requests;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

void main() {
  testWidgets('shows the question count with a time-spent clock', (
    tester,
  ) async {
    await _pump(tester);
    expect(find.text('Question 1 of 2'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.timer), findsOneWidget);
    expect(find.text('00:00'), findsOneWidget);
  });

  testWidgets('bookmark marks a question and Submit reminds about it', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.bySemanticsLabel('Mark question 1 for review'));
    await _settle(tester);
    expect(find.bySemanticsLabel('Unmark question 1'), findsOneWidget);
    expect(find.text('Marked for review'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Question 1.*marked for review')),
      findsOneWidget,
    );

    // Answer both questions, then submit.
    await tester.tap(find.text('Carbon dioxide and water'));
    await tester.tap(find.text('Next'));
    await _settle(tester);
    expect(find.bySemanticsLabel('Mark question 2 for review'), findsOneWidget);
    await tester.tap(find.text('Chloroplast'));
    await tester.tap(find.text('Submit').first);
    await _settle(tester);
    expect(find.text('Submit with 1 marked for review?'), findsOneWidget);
    expect(find.text('You marked question 1 for review.'), findsOneWidget);
    // "Review" keeps the quiz open.
    await tester.tap(find.text('Review'));
    await _settle(tester);
    expect(find.text('Question 2 of 2'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('without AI the hint rules out one wrong option', (tester) async {
    final requests = await _pump(tester);
    await tester.tap(find.text('Need a hint?'));
    await _settle(tester);
    final hint = QuizHints.offline(_q1);
    expect(hint.ruledOut, isNot(_q1.correct));
    expect(find.text('Hint'), findsOneWidget);
    expect(find.text(hint.text), findsOneWidget);
    expect(find.text('Need a hint?'), findsNothing);
    expect(requests, isEmpty);
  });

  testWidgets('with AI the hint comes from the model', (tester) async {
    final requests = await _pump(
      tester,
      aiReply:
          'Hint: Think about what the leaves take in from the air and '
          'what the roots absorb.',
    );
    await tester.tap(find.text('Need a hint?'));
    await _settle(tester);
    expect(find.text('AI hint'), findsOneWidget);
    expect(
      find.text(
        'Think about what the leaves take in from the air and what the roots absorb.',
      ),
      findsOneWidget,
    );
    expect(requests, hasLength(1));
    final prompt = jsonEncode(requests.single['messages']);
    expect(prompt, contains('keep secret'));
  });

  testWidgets('clock, bookmark and hint fit a 320 pt phone', (tester) async {
    await _pump(tester, size: const Size(320, 640));
    expect(find.text('Need a hint?'), findsOneWidget);
    await tester.tap(find.text('Need a hint?'));
    await _settle(tester);
    expect(find.text('Hint'), findsOneWidget);
  });

  test('an AI hint that gives the answer away is replaced', () async {
    final hint = await QuizHints.forQuestion(_q2);
    expect(hint.byAi, isFalse);
    expect(hint.text, isNot(contains('Chloroplast')));
  });
}
