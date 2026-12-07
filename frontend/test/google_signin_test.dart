import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:studybuddy/core/services/api/api_client.dart';
import 'package:studybuddy/core/services/api/auth_backend.dart';
import 'package:studybuddy/core/services/auth/google_auth.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/auth/auth_screens.dart';
import 'package:studybuddy/screens/onboarding/onboarding_screens.dart';

class _FakeGoogle implements GoogleAuth {
  _FakeGoogle({this.configured = true, this.token = 'google-token'});
  final bool configured;
  String? token; // null = the user cancels the chooser
  Object? failWith;
  int asked = 0;

  @override
  bool get isConfigured => configured;
  @override
  bool get usesRenderedButton => false;
  @override
  Stream<String> get idTokens => const Stream.empty();
  @override
  Future<void> prepare() async {}
  @override
  Future<String?> authenticate() async {
    asked++;
    if (failWith != null) throw failWith!;
    return token;
  }
}

/// Fake server for /api/auth/google. [needsRole] makes a first call without a
/// role answer 409 `role_required`, like a brand-new Google address.
class _Server {
  _Server({this.needsRole = false});
  final bool needsRole;
  final bool hasPassword = false;
  final bodies = <Map<String, Object?>>[];
  String role = 'student';

  Future<http.Response> handle(http.Request r) async {
    http.Response json(Object b, [int c = 200]) => http.Response(
      jsonEncode(b),
      c,
      headers: {'content-type': 'application/json'},
    );
    switch (r.url.path) {
      case '/api/auth/google':
        final b = (jsonDecode(r.body) as Map).cast<String, Object?>();
        bodies.add(b);
        role = (b['role'] as String?) ?? role;
        if (needsRole && b['role'] == null) {
          return json({
            'error': {
              'code': 'role_required',
              'message': 'No StudyBuddy account uses this Google address yet.',
            },
            'email': 'new.person@gmail.com',
            'name': 'New Person',
          }, 409);
        }
        return json({
          'user': {
            'id': 'u1',
            'name': 'New Person',
            'email': 'new.person@gmail.com',
            'role': role,
            'hasPassword': hasPassword,
            'googleLinked': true,
          },
          'accessToken': 'a',
          'refreshToken': 'r',
        });
      case '/api/bootstrap':
        return json({
          'user': {
            'id': 'u1',
            'name': 'New Person',
            'email': 'new.person@gmail.com',
            'role': role,
            'hasPassword': hasPassword,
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
  Widget Function(OnboardingData) build, {
  OnboardingData? data,
}) async {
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
        home: build(data ?? OnboardingData()),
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
  late GoogleAuth original;
  setUp(() => original = GoogleAuth.instance);
  tearDown(() => GoogleAuth.instance = original);

  testWidgets('sign in with Google: token goes to the server and signs in', (
    tester,
  ) async {
    final google = GoogleAuth.instance = _FakeGoogle();
    final server = _Server();
    final state = await _pump(tester, server, (d) => SignInScreen(data: d));

    await tester.tap(find.byKey(const ValueKey('Sign in with Google')));
    await _settle(tester);

    expect(google.asked, 1);
    expect(server.bodies, [
      {'idToken': 'google-token'},
    ]);
    expect(state.signedIn, isTrue);
    expect(state.user!.email, 'new.person@gmail.com');
    expect(state.user!.hasPassword, isFalse);
  });

  testWidgets('a new Google address asks for a role, then creates the account', (
    tester,
  ) async {
    GoogleAuth.instance = _FakeGoogle();
    final server = _Server(needsRole: true);
    final state = await _pump(tester, server, (d) => SignInScreen(data: d));

    await tester.tap(find.byKey(const ValueKey('Sign in with Google')));
    await _settle(tester);

    expect(find.text('Create your StudyBuddy account'), findsOneWidget);
    expect(find.textContaining('new.person@gmail.com'), findsOneWidget);
    expect(state.signedIn, isFalse);

    await tester.tap(find.text('I’m a teacher'));
    await _settle(tester);

    expect(server.bodies.length, 2);
    expect(server.bodies.last['role'], 'teacher');
    expect(state.signedIn, isTrue);
    expect(state.user!.role, UserRole.teacher);
  });

  testWidgets('dismissing the role sheet creates nothing', (tester) async {
    GoogleAuth.instance = _FakeGoogle();
    final server = _Server(needsRole: true);
    final state = await _pump(tester, server, (d) => SignInScreen(data: d));

    await tester.tap(find.byKey(const ValueKey('Sign in with Google')));
    await _settle(tester);
    await tester.tap(find.text('Cancel'));
    await _settle(tester);

    expect(server.bodies.length, 1);
    expect(state.signedIn, isFalse);
  });

  testWidgets('sign up sends the role already chosen on the previous step', (
    tester,
  ) async {
    GoogleAuth.instance = _FakeGoogle();
    final server = _Server(needsRole: true);
    final data = OnboardingData()..role = UserRole.teacher;
    final state = await _pump(
      tester,
      server,
      (d) => SignUpScreen(data: d),
      data: data,
    );

    await tester.ensureVisible(find.byKey(const ValueKey('Sign up with Google')));
    await tester.tap(find.byKey(const ValueKey('Sign up with Google')));
    await _settle(tester);

    expect(server.bodies.single['role'], 'teacher');
    expect(find.text('Create your StudyBuddy account'), findsNothing);
    expect(state.signedIn, isTrue);
  });

  testWidgets('cancelling the Google chooser does nothing', (tester) async {
    final google = GoogleAuth.instance = _FakeGoogle(token: null);
    final server = _Server();
    final state = await _pump(tester, server, (d) => SignInScreen(data: d));

    await tester.tap(find.byKey(const ValueKey('Sign in with Google')));
    await _settle(tester);

    expect(google.asked, 1);
    expect(server.bodies, isEmpty);
    expect(state.signedIn, isFalse);
    expect(find.byType(CupertinoAlertDialog), findsNothing);
    // Button is usable again.
    await tester.tap(find.byKey(const ValueKey('Sign in with Google')));
    await _settle(tester);
    expect(google.asked, 2);
  });

  testWidgets('a Google failure is explained, not swallowed', (tester) async {
    final google = _FakeGoogle()
      ..failWith = const GoogleAuthException('Couldn’t reach Google.');
    GoogleAuth.instance = google;
    final server = _Server();
    final state = await _pump(tester, server, (d) => SignInScreen(data: d));

    await tester.tap(find.byKey(const ValueKey('Sign in with Google')));
    await _settle(tester);

    expect(find.text('Couldn’t sign in with Google'), findsOneWidget);
    expect(find.text('Couldn’t reach Google.'), findsOneWidget);
    expect(state.signedIn, isFalse);
  });

  testWidgets('a build without client ids says Google is unavailable', (
    tester,
  ) async {
    final google = GoogleAuth.instance = _FakeGoogle(configured: false);
    final server = _Server();
    await _pump(tester, server, (d) => SignInScreen(data: d));

    await tester.tap(find.byKey(const ValueKey('Sign in with Google')));
    await _settle(tester);

    expect(find.text('Google sign-in isn’t available yet'), findsOneWidget);
    expect(google.asked, 0);
    expect(server.bodies, isEmpty);
  });

  testWidgets('server rejecting the token shows its message', (tester) async {
    GoogleAuth.instance = _FakeGoogle();
    final api = ApiClient(
      baseUrl: 'http://t',
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'error': {
              'code': 'google_invalid_token',
              'message': 'Google sign-in failed. Try again.',
            },
          }),
          401,
          headers: {'content-type': 'application/json'},
        ),
      ),
      tokenStore: MemoryTokenStore(),
    );
    GoogleFonts.config.allowRuntimeFetching = false;
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final state = AppState(seed: false, api: api, auth: RemoteAuthBackend(api));
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: CupertinoApp(
          theme: appCupertinoTheme,
          home: SignInScreen(data: OnboardingData()),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.byKey(const ValueKey('Sign in with Google')));
    await _settle(tester);

    expect(find.text('Google sign-in failed. Try again.'), findsOneWidget);
    expect(state.signedIn, isFalse);
  });

  testWidgets('offline demo still simulates Google sign-in', (tester) async {
    final google = GoogleAuth.instance = _FakeGoogle();
    GoogleFonts.config.allowRuntimeFetching = false;
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final state = AppState();
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: CupertinoApp(
          theme: appCupertinoTheme,
          home: SignInScreen(data: OnboardingData()),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.byKey(const ValueKey('Sign in with Google')));
    await _settle(tester);

    expect(find.text('Demo sign-in'), findsOneWidget);
    expect(google.asked, 0);
  });
}
