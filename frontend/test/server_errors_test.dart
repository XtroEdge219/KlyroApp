import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:studybuddy/core/services/api/api_client.dart';
import 'package:studybuddy/core/services/api/auth_backend.dart';
import 'package:studybuddy/core/services/api/error_copy.dart';
import 'package:studybuddy/core/services/quiz/ai_client.dart';
import 'package:studybuddy/core/services/quiz/mcq_generation.dart';
import 'package:studybuddy/core/services/quiz/quiz_errors.dart';
import 'package:studybuddy/core/services/quiz/quiz_source_file.dart';
import 'package:studybuddy/core/services/quiz/text_extraction.dart';
import 'package:studybuddy/core/services/solver/ai_solver.dart';
import 'package:studybuddy/core/services/study_chat_ai.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/auth/auth_screens.dart';
import 'package:studybuddy/screens/onboarding/onboarding_screens.dart';

// Friendly copy for `403 account_suspended` and `403 ai_blocked`.

http.Response _json(int status, Object body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

http.Response _suspended() => _json(403, {
  'error': {
    'code': 'account_suspended',
    'message': 'Account suspended by an administrator (raw server text).',
  },
});

http.Response _aiBlocked() => _json(403, {
  'error': {
    'code': 'ai_blocked',
    'message': 'AI disabled for this user (raw server text).',
  },
});

const _user = {
  'id': 'u1',
  'name': 'Amir',
  'email': 'amir@x.edu',
  'role': 'student',
};

Future<ApiClient> _api(
  Future<http.Response> Function(http.Request) handle, {
  bool signedIn = true,
}) async {
  final api = ApiClient(
    baseUrl: 'http://test',
    client: MockClient(handle),
    tokenStore: MemoryTokenStore(),
  );
  if (signedIn) await api.setSession('access', 'refresh');
  return api;
}

QuizSourceFile _photo() => QuizSourceFile(
  name: 'page.png',
  bytes: Uint8List.fromList(List.filled(32, 7)),
  kind: QuizFileKind.image,
  mimeType: 'image/png',
);

void main() {
  test('the copy is the agreed wording', () {
    expect(ErrorCopy.accountSuspendedTitle, 'Account suspended');
    expect(
      ErrorCopy.accountSuspendedMessage,
      "Your StudyBuddy account has been suspended, so you can't sign in right "
      'now. If you think this is a mistake, contact support at '
      'support@studybuddy.app.',
    );
    expect(
      ErrorCopy.aiBlockedMessage,
      'AI features are turned off for your account. Contact support at '
      'support@studybuddy.app if you need them back.',
    );
    expect(ErrorCopy.forCode('email_taken'), isNull);
  });

  group('ApiClient', () {
    test(
      'sign-in with a suspended account gets the friendly message',
      () async {
        final api = await _api((_) async => _suspended(), signedIn: false);
        await expectLater(
          RemoteAuthBackend(api).signIn('amir@x.edu', 'secret-pass'),
          throwsA(
            isA<ApiException>()
                .having((e) => e.isAccountSuspended, 'isAccountSuspended', true)
                .having((e) => e.code, 'code', 'account_suspended')
                .having(
                  (e) => e.message,
                  'message',
                  ErrorCopy.accountSuspendedMessage,
                ),
          ),
        );
      },
    );

    test('other 403s keep the server message', () async {
      final api = await _api(
        (_) async => _json(403, {
          'error': {'code': 'forbidden', 'message': 'Not yours.'},
        }),
      );
      await expectLater(
        api.get('/api/anything'),
        throwsA(
          isA<ApiException>().having((e) => e.message, 'message', 'Not yours.'),
        ),
      );
    });

    test('a session that gets account_suspended is ended once', () async {
      var calls = 0;
      final api = await _api((_) async {
        calls++;
        return _suspended();
      });
      var ended = 0;
      var suspended = 0;
      api.onSessionExpired = () => ended++;
      api.onAccountSuspended = () => suspended++;
      await expectLater(
        api.get('/api/bootstrap'),
        throwsA(isA<ApiException>()),
      );
      expect(api.hasSession, isFalse);
      expect((suspended, ended), (1, 0));
      expect(calls, 1, reason: 'no refresh attempt, no retry');
    });

    test('token refresh answered with account_suspended signs out', () async {
      final api = await _api((r) async {
        if (r.url.path == '/api/auth/refresh') return _suspended();
        return _json(401, {
          'error': {'code': 'unauthorized', 'message': 'Expired.'},
        });
      });
      var suspended = 0;
      api.onAccountSuspended = () => suspended++;
      await expectLater(
        api.get('/api/me/sessions'),
        throwsA(isA<ApiException>()),
      );
      expect(api.hasSession, isFalse);
      expect(suspended, 1);
    });
  });

  group('AppState', () {
    test('a suspension mid-use signs out and leaves the message', () async {
      var suspendNow = false;
      final api = await _api((r) async {
        if (suspendNow) return _suspended();
        if (r.url.path == '/api/bootstrap') return _json(200, {'user': _user});
        return _json(200, <String, Object?>{});
      });
      final state = AppState(seed: false, api: api);
      state.signIn(
        const UserProfile(
          name: 'Amir',
          email: 'amir@x.edu',
          role: UserRole.student,
        ),
      );
      for (var i = 0; i < 100; i++) {
        await Future<void>.value();
      }
      expect(state.signedIn, isTrue);

      suspendNow = true;
      await expectLater(
        state.joinClass('K7M2QX9P'),
        throwsA(isA<ApiException>()),
      );
      expect(state.signedIn, isFalse);
      expect(state.isRemote, isFalse);
      expect(state.accountNotice, ErrorCopy.accountSuspendedMessage);
      state.clearAccountNotice();
      expect(state.accountNotice, isNull);
    });

    test(
      'a saved session of a suspended account is dropped at launch',
      () async {
        final api = await _api((_) async => _suspended());
        final state = AppState(seed: false, api: api);
        await state.restoreSession();
        expect(state.signedIn, isFalse);
        expect(api.hasSession, isFalse);
        expect(state.accountNotice, ErrorCopy.accountSuspendedMessage);
      },
    );
  });

  group('AI blocked', () {
    test('AiClient.builtIn maps it to a non-retryable blocked error', () async {
      var calls = 0;
      final api = await _api((_) async {
        calls++;
        return _aiBlocked();
      });
      try {
        await AiClient.builtIn(api).chat(const [AiMessage.user('hi')]);
        fail('expected an AiException');
      } on AiException catch (e) {
        expect(e.kind, AiErrorKind.blocked);
        expect(e.isBlocked, isTrue);
        expect(e.retryable, isFalse);
        expect(e.message, ErrorCopy.aiBlockedMessage);
      }
      expect(calls, 1);
      expect(api.hasSession, isTrue, reason: 'AI off is not a sign-out');
    });

    test('quiz generation fails with aiBlocked and no retry', () async {
      final api = await _api((_) async => _aiBlocked());
      final gen = AiMcqGenerator(AiClient.builtIn(api));
      await expectLater(
        gen.generate(
          QuizRequest(
            text: 'Photosynthesis converts light into chemical energy. ' * 12,
            count: 5,
            difficulty: 2,
            sourceLabel: 'Biology',
          ),
        ),
        throwsA(
          isA<QuizException>()
              .having((e) => e.kind, 'kind', QuizErrorKind.aiBlocked)
              .having((e) => e.retryable, 'retryable', false)
              .having((e) => e.message, 'message', ErrorCopy.aiBlockedMessage),
        ),
      );
    });

    test(
      'scan OCR fails with the plain message, not "Could not read"',
      () async {
        final api = await _api((_) async => _aiBlocked());
        await expectLater(
          AiVisionOcrEngine(AiClient.builtIn(api)).recognize(_photo()),
          throwsA(
            isA<QuizException>()
                .having((e) => e.kind, 'kind', QuizErrorKind.aiBlocked)
                .having((e) => e.retryable, 'retryable', false)
                .having(
                  (e) => e.message,
                  'message',
                  ErrorCopy.aiBlockedMessage,
                ),
          ),
        );
      },
    );

    test('the solver surfaces the same message', () async {
      final api = await _api((_) async => _aiBlocked());
      await expectLater(
        AiSolver(AiClient.builtIn(api)).solve('A train leaves at noon'),
        throwsA(
          isA<SolverException>().having(
            (e) => e.message,
            'message',
            ErrorCopy.aiBlockedMessage,
          ),
        ),
      );
    });

    test('study chat answers offline and reports the blocked error', () async {
      final api = await _api((_) async => _aiBlocked());
      final result = await StudyChatAi(AiClient.builtIn(api))
          .general(question: 'What is photosynthesis?', history: const []);
      expect(result.usedAi, isFalse);
      expect(result.error?.kind, AiErrorKind.blocked);
      expect(result.error?.message, ErrorCopy.aiBlockedMessage);
    });
  });

  group('sign-in screen', () {
    Future<AppState> pumpSignIn(WidgetTester tester) async {
      GoogleFonts.config.allowRuntimeFetching = false;
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final api = await _api((r) async {
        if (r.url.path == '/api/auth/login') return _suspended();
        return _json(404, {
          'error': {'code': 'not_found', 'message': 'nope'},
        });
      }, signedIn: false);
      final state = AppState(
        seed: false,
        api: api,
        auth: RemoteAuthBackend(api),
      );
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: CupertinoApp(
            debugShowCheckedModeBanner: false,
            theme: appCupertinoTheme,
            home: SignInScreen(data: OnboardingData()),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      return state;
    }

    testWidgets(
      'a suspended account sees "Account suspended" and the support copy',
      (tester) async {
        final state = await pumpSignIn(tester);
        await tester.enterText(find.byType(EditableText).at(0), 'amir@x.edu');
        await tester.enterText(find.byType(EditableText).at(1), 'secret-pass');
        await tester.tap(find.text('Sign in').last);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 600));

        expect(find.text('Account suspended'), findsOneWidget);
        expect(find.text(ErrorCopy.accountSuspendedMessage), findsOneWidget);
        expect(find.textContaining('raw server text'), findsNothing);
        expect(find.text('Couldn’t sign in'), findsNothing);
        expect(state.signedIn, isFalse);
      },
    );
  });
}
