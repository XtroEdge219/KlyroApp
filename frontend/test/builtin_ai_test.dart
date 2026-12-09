import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:studybuddy/core/services/api/api_client.dart';
import 'package:studybuddy/core/services/quiz/ai_client.dart';
import 'package:studybuddy/core/services/quiz/ai_settings.dart';
import 'package:studybuddy/core/services/quiz/quiz_services.dart';

const _none = AiSettings(baseUrl: '', apiKey: '', model: '');
const _own = AiSettings(baseUrl: 'https://ai.test/v1', apiKey: 'k', model: 'm');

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

http.Response _json(int status, Object body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

Object _completion(String text) => {
  'choices': [
    {
      'message': {'content': text},
    },
  ],
};

Object _error(String code, String message) => {
  'error': {'code': code, 'message': message},
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('AiClient.builtIn', () {
    test('posts to the app server and returns the reply text', () async {
      late http.Request seen;
      final api = await _api((req) async {
        seen = req;
        return _json(200, _completion('hello'));
      });
      final text = await AiClient.builtIn(api).chat(
        const [AiMessage.user('hi')],
        json: true,
        temperature: 0.2,
        maxTokens: AiBudget.solve,
      );
      expect(text, 'hello');
      expect(seen.url.path, '/api/ai/chat');
      expect(seen.headers['authorization'], 'Bearer access');
      final body = jsonDecode(seen.body) as Map<String, Object?>;
      expect(body['json'], true);
      expect(body['temperature'], 0.2);
      expect(
        body['maxTokens'],
        AiBudget.solve,
        reason: 'answer length per task',
      );
      expect(body.containsKey('model'), isFalse, reason: 'server picks it');
      expect((body['messages'] as List).single, {
        'role': 'user',
        'content': 'hi',
      });
    });

    Future<AiException> failWith(int status, Object body) async {
      final api = await _api((_) async => _json(status, body));
      try {
        await AiClient.builtIn(api).chat(const [AiMessage.user('hi')]);
      } on AiException catch (e) {
        return e;
      }
      fail('expected an AiException');
    }

    test('maps server errors to AI error kinds', () async {
      final busy = await failWith(429, _error('rate_limited', 'Slow down.'));
      expect(busy.kind, AiErrorKind.rateLimit);
      expect(busy.message, 'Slow down.');

      final off = await failWith(503, _error('ai_unavailable', 'Not now.'));
      expect(off.kind, AiErrorKind.notConfigured);

      final slow = await failWith(504, _error('ai_timeout', 'Too slow.'));
      expect(slow.kind, AiErrorKind.timeout);

      final broken = await failWith(502, _error('ai_failed', 'Oops.'));
      expect(broken.kind, AiErrorKind.server);

      final refused = await failWith(400, _error('invalid_messages', 'No.'));
      expect(refused.kind, AiErrorKind.rejected);
    });

    test('a reply without text is a bad response', () async {
      final api = await _api((_) async => _json(200, {'choices': []}));
      expect(
        () => AiClient.builtIn(api).chat(const [AiMessage.user('hi')]),
        throwsA(
          isA<AiException>().having(
            (e) => e.kind,
            'kind',
            AiErrorKind.badResponse,
          ),
        ),
      );
    });
  });

  group('QuizServices readiness', () {
    test(
      'a signed-in account uses the built-in AI with nothing set up',
      () async {
        final api = await _api((_) async => _json(200, {}));
        final s = QuizServices(
          api: api,
          aiSettings: AiSettingsController(initial: _none),
        );
        expect(s.hasAccount, isTrue);
        expect(s.usesBuiltIn, isTrue);
        expect(s.aiReady, isTrue);
        expect(s.buildAiClient(), isNotNull);
      },
    );

    test('choosing a custom model overrides the built-in AI', () async {
      final api = await _api((_) async => _json(200, {}));
      final settings = AiSettingsController(initial: _none);
      final s = QuizServices(api: api, aiSettings: settings);
      await settings.update(_own, useCustom: true);
      expect(s.usesBuiltIn, isFalse);
      expect(s.aiReady, isTrue);

      await settings.update(_none, useCustom: true);
      expect(s.aiReady, isFalse, reason: 'custom but incomplete');
      expect(s.buildAiClient(), isNull);
    });

    test('without an account only the user\'s own model counts', () async {
      final api = await _api((_) async => _json(200, {}), signedIn: false);
      final none = QuizServices(
        api: api,
        aiSettings: AiSettingsController(initial: _none),
      );
      expect(none.usesBuiltIn, isFalse);
      expect(none.aiReady, isFalse);

      final own = QuizServices(
        api: api,
        aiSettings: AiSettingsController(initial: _own),
      );
      expect(own.aiReady, isTrue);
      expect(
        QuizServices(aiSettings: AiSettingsController(initial: _none)).aiReady,
        isFalse,
      );
    });
  });

  group('AiSettingsController.useCustom', () {
    test('is off by default and persists once chosen', () async {
      final a = AiSettingsController(initial: _none);
      await a.load();
      expect(a.useCustom, isFalse);

      await a.update(_own, useCustom: true);
      final b = AiSettingsController(initial: _none);
      await b.load();
      expect(b.useCustom, isTrue);
      expect(b.value.apiKey, 'k');

      await b.update(_own, useCustom: false);
      final c = AiSettingsController(initial: _none);
      await c.load();
      expect(c.useCustom, isFalse);
    });

    test('a key saved before the switch existed keeps being used', () async {
      SharedPreferences.setMockInitialValues({
        'ai_base_url': 'https://old.test/v1',
        'ai_api_key': 'old-key',
        'ai_model': 'old',
      });
      final c = AiSettingsController(initial: _none);
      await c.load();
      expect(c.useCustom, isTrue);
    });
  });
}
