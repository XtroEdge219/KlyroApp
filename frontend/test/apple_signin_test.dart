import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:studybuddy/core/services/api/api_client.dart';
import 'package:studybuddy/core/services/api/auth_backend.dart';
import 'package:studybuddy/core/services/auth/apple_auth.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/auth/auth_screens.dart';
import 'package:studybuddy/screens/onboarding/onboarding_screens.dart';

class _FakeApple implements AppleAuth {
  _FakeApple({this.available = true, this.credential});
  final bool available;
  AppleCredential? credential; // null = the user cancels the sheet
  Object? failWith;
  int asked = 0;

  @override
  Future<bool> isAvailable() async => available;
  @override
  Future<AppleCredential?> authenticate() async {
    asked++;
    if (failWith != null) throw failWith!;
    return credential;
  }
}

const _credential = AppleCredential('apple-token', 'raw-nonce', name: 'Nadia Khan');

/// Fake /api/auth/apple. [needsRole] answers 409 `role_required` until a role arrives.
class _Server {
  _Server({this.needsRole = false});
  final bool needsRole;
  final bodies = <Map<String, Object?>>[];
  String role = 'student';

  Future<http.Response> handle(http.Request r) async {
    http.Response json(Object b, [int c = 200]) => http.Response(
      jsonEncode(b),
      c,
      headers: {'content-type': 'application/json'},
    );
    switch (r.url.path) {
      case '/api/auth/apple':
        final b = (jsonDecode(r.body) as Map).cast<String, Object?>();
        bodies.add(b);
        role = (b['role'] as String?) ?? role;
        if (needsRole && b['role'] == null) {
          return json({
            'error': {
              'code': 'role_required',
              'message': 'No StudyBuddy account uses this Apple ID yet.',
            },
            'email': 'nadia@privaterelay.appleid.com',
            'name': 'Nadia Khan',
          }, 409);
        }
        return json({
          'user': {
            'id': 'u1',
            'name': 'Nadia Khan',
            'email': 'nadia@privaterelay.appleid.com',
            'role': role,
            'hasPassword': false,
            'appleLinked': true,
          },
          'accessToken': 'a',
          'refreshToken': 'r',
        });
      case '/api/bootstrap':
        return json({
          'user': {
            'id': 'u1',
            'name': 'Nadia Khan',
            'email': 'nadia@privaterelay.appleid.com',
            'role': role,
            'hasPassword': false,
          },
        });
    }
    return json({
      'error': {'code': 'not_found', 'message': 'nope'},
    }, 404);
  }
}

Future<AppState> _pump(
  WidgetTester tester,
  _Server server,
  Widget Function(OnboardingData) build,
) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  tester.view.physicalSize = const Size(390, 844) * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final api = ApiClient(
    baseUrl: 'http://t',
    client: MockClient(server.handle),
    tokenStore: MemoryTokenStore(),
  );
  final state = AppState(seed: false, api: api, auth: RemoteAuthBackend(api));
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: CupertinoApp(
        debugShowCheckedModeBanner: false,
        theme: appCupertinoTheme,
        home: build(OnboardingData()),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
  return state;
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 600));
}

void main() {
  late AppleAuth original;
  setUp(() => original = AppleAuth.instance);
  tearDown(() => AppleAuth.instance = original);

  testWidgets('sign in with Apple: token and nonce go to the server', (
    tester,
  ) async {
    final apple = AppleAuth.instance = _FakeApple(credential: _credential);
    final server = _Server();
    final state = await _pump(tester, server, (d) => SignInScreen(data: d));

    await tester.tap(find.byKey(const ValueKey('Sign in with Apple')));
    await _settle(tester);

    expect(apple.asked, 1);
    expect(server.bodies, [
      {
        'identityToken': 'apple-token',
        'nonce': 'raw-nonce',
        'name': 'Nadia Khan',
      },
    ]);
    expect(state.signedIn, isTrue);
    expect(state.user!.email, 'nadia@privaterelay.appleid.com');
  });

  testWidgets('a new Apple ID asks for a role, then creates the account', (
    tester,
  ) async {
    AppleAuth.instance = _FakeApple(credential: _credential);
    final server = _Server(needsRole: true);
    final state = await _pump(tester, server, (d) => SignInScreen(data: d));

    await tester.tap(find.byKey(const ValueKey('Sign in with Apple')));
    await _settle(tester);

    expect(find.text('Create your StudyBuddy account'), findsOneWidget);
    expect(state.signedIn, isFalse);

    await tester.tap(find.text('I’m a teacher'));
    await _settle(tester);

    expect(server.bodies.length, 2);
    expect(server.bodies.last['role'], 'teacher');
    expect(state.signedIn, isTrue);
    expect(state.user!.role, UserRole.teacher);
  });

  testWidgets('cancelling the Apple sheet does nothing', (tester) async {
    final apple = AppleAuth.instance = _FakeApple();
    final server = _Server();
    final state = await _pump(tester, server, (d) => SignInScreen(data: d));

    await tester.tap(find.byKey(const ValueKey('Sign in with Apple')));
    await _settle(tester);

    expect(apple.asked, 1);
    expect(server.bodies, isEmpty);
    expect(state.signedIn, isFalse);
    expect(find.byType(CupertinoAlertDialog), findsNothing);
  });

  testWidgets('an Apple failure is explained, not swallowed', (tester) async {
    AppleAuth.instance = _FakeApple()
      ..failWith = const AppleAuthException('Apple couldn’t sign you in.');
    final server = _Server();
    final state = await _pump(tester, server, (d) => SignInScreen(data: d));

    await tester.tap(find.byKey(const ValueKey('Sign in with Apple')));
    await _settle(tester);

    expect(find.text('Couldn’t sign in with Apple'), findsOneWidget);
    expect(find.text('Apple couldn’t sign you in.'), findsOneWidget);
    expect(state.signedIn, isFalse);
  });

  testWidgets('where Apple sign-in does not exist the user is told so', (
    tester,
  ) async {
    final apple = AppleAuth.instance = _FakeApple(available: false);
    final server = _Server();
    await _pump(tester, server, (d) => SignInScreen(data: d));

    await tester.tap(find.byKey(const ValueKey('Sign in with Apple')));
    await _settle(tester);

    expect(find.text('Sign in with Apple isn’t available here'), findsOneWidget);
    expect(apple.asked, 0);
    expect(server.bodies, isEmpty);
  });
}
