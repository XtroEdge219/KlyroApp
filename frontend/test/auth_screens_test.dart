import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:studybuddy/core/services/api/api_client.dart';
import 'package:studybuddy/core/services/api/auth_backend.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/core/widgets/common_widgets.dart';
import 'package:studybuddy/screens/auth/auth_screens.dart';
import 'package:studybuddy/screens/onboarding/onboarding_screens.dart';

Future<AppState> pumpAuth(
  WidgetTester tester,
  Widget Function(OnboardingData data) build, {
  Size size = const Size(390, 844),
  OnboardingData? data,
}) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final state = AppState();
  final d = data ?? OnboardingData();
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: CupertinoApp(
        debugShowCheckedModeBanner: false,
        theme: appCupertinoTheme,
        home: build(d),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
  return state;
}

Future<void> settle(WidgetTester tester, [int ms = 1000]) async {
  await tester.pump(Duration(milliseconds: ms));
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 600));
}

void main() {
  for (final size in const [Size(390, 844), Size(320, 568)]) {
    final w = size.width.toInt();

    testWidgets('sign in renders without overflow at $w', (tester) async {
      await pumpAuth(tester, (d) => SignInScreen(data: d), size: size);
      expect(find.text('Welcome back'), findsOneWidget);
      expect(find.text('Forgot password?'), findsOneWidget);
      expect(find.byKey(const ValueKey('Sign in with Apple')), findsOneWidget);
      expect(find.byKey(const ValueKey('Sign in with Google')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('sign up renders without overflow at $w', (tester) async {
      await pumpAuth(tester, (d) => SignUpScreen(data: d), size: size);
      expect(find.text('Create your account'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('verify, forgot and reset render at $w', (tester) async {
      for (final build in <Widget Function(OnboardingData)>[
        (d) => ForgotPasswordScreen(data: d),
        (d) => VerifyCodeScreen(
          data: d..email = 'jane.doe@school.edu',
          purpose: VerifyPurpose.signUp,
        ),
        (d) => ResetPasswordScreen(data: d),
        (d) => AuthSuccessScreen(
          title: 'Password updated',
          message: 'Done.',
          buttonLabel: 'Back to sign in',
          onContinue: (_) {},
        ),
      ]) {
        await pumpAuth(tester, build, size: size);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 31));
      }
    });
  }

  testWidgets('sign in validates, then signs in with valid credentials', (
    tester,
  ) async {
    final state = await pumpAuth(tester, (d) => SignInScreen(data: d));
    await tester.tap(find.text('Sign in'));
    await tester.pump();
    expect(find.text('Enter your email address'), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);
    expect(state.signedIn, isFalse);

    await tester.enterText(find.byType(EditableText).at(0), 'not-an-email');
    await tester.pump();
    expect(find.text('That email address doesn’t look right'), findsOneWidget);

    await tester.enterText(find.byType(EditableText).at(0), 'jane.doe@x.edu');
    await tester.enterText(find.byType(EditableText).at(1), 'hunter22');
    await tester.pump();
    await tester.tap(find.text('Sign in'));
    await tester.pump(const Duration(milliseconds: 800));
    expect(state.signedIn, isTrue);
    expect(state.profile.email, 'jane.doe@x.edu');
  });

  testWidgets('sign up validates fields, terms and password match', (
    tester,
  ) async {
    await pumpAuth(tester, (d) => SignUpScreen(data: d));
    await tester.ensureVisible(find.text('Create account'));
    await tester.tap(find.text('Create account'));
    await tester.pump();
    expect(find.text('Enter your name'), findsOneWidget);
    expect(find.text('Use at least 8 characters'), findsOneWidget);
    expect(find.text('Accept the terms to continue'), findsOneWidget);

    await tester.enterText(find.byType(EditableText).at(0), 'Jane Doe');
    await tester.enterText(find.byType(EditableText).at(1), 'jane@x.edu');
    await tester.enterText(find.byType(EditableText).at(2), 'Abcdef12!x');
    await tester.enterText(find.byType(EditableText).at(3), 'different');
    await tester.pump();
    expect(find.text('Strong'), findsOneWidget);
    expect(find.text('Passwords don’t match'), findsOneWidget);
  });

  testWidgets('sign up flows into verification, then signs in with the trial offer queued', (
    tester,
  ) async {
    final state = await pumpAuth(tester, (d) => SignUpScreen(data: d));
    await tester.enterText(find.byType(EditableText).at(0), 'Jane Doe');
    await tester.enterText(find.byType(EditableText).at(1), 'jane@x.edu');
    await tester.enterText(find.byType(EditableText).at(2), 'Abcdef12!x');
    await tester.enterText(find.byType(EditableText).at(3), 'Abcdef12!x');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('terms-checkbox')));
    await tester.tap(find.byKey(const ValueKey('terms-checkbox')));
    await tester.pump();
    await tester.ensureVisible(find.text('Create account'));
    await tester.tap(find.text('Create account'));
    await settle(tester);
    expect(find.text('Check your email'), findsOneWidget);
    expect(find.textContaining('j•••@x.edu'), findsOneWidget);

    // Incomplete code is rejected.
    await tester.enterText(find.byType(EditableText), '123');
    await tester.pump();
    await tester.tap(find.text('Verify email'));
    await tester.pump();
    expect(find.text('Enter all 6 digits'), findsOneWidget);

    expect(state.signedIn, isFalse);
    await tester.enterText(find.byType(EditableText), '123456');
    await settle(tester);
    // Onboarding answers were collected before the account, so this finishes it.
    expect(state.signedIn, isTrue);
    expect(state.trialOfferPending, isTrue);
    expect(state.profile.name, 'Jane Doe');
    expect(state.profile.subjects, ['Physics', 'Mathematics']);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('server account: entering the emailed code signs them in', (
    tester,
  ) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final calls = <String>[];
    Map<String, Object?>? patched;
    final user = {
      'id': 'u1',
      'name': 'Amir',
      'email': 'amir@x.edu',
      'role': 'student',
    };
    Map<String, Object?> body(http.Request r) =>
        r.body.isEmpty ? {} : (jsonDecode(r.body) as Map).cast();
    final client = MockClient((r) async {
      calls.add('${r.method} ${r.url.path}');
      http.Response json(Object b, [int c = 200]) => http.Response(
        jsonEncode(b),
        c,
        headers: {'content-type': 'application/json'},
      );
      switch (r.url.path) {
        case '/api/auth/register':
          return json({'email': 'amir@x.edu', 'devCode': '095525'}, 201);
        case '/api/auth/verify-email':
          return body(r)['code'] == '095525'
              ? json({
                  'user': user,
                  'accessToken': 'a',
                  'refreshToken': 'r',
                })
              : json({
                  'error': {
                    'code': 'invalid_code',
                    'message': 'That code is incorrect or has expired.',
                  },
                }, 400);
        case '/api/me':
          patched = body(r);
          return json({'user': user});
        case '/api/bootstrap':
          return json({'user': user});
      }
      return json({
        'error': {'code': 'not_found', 'message': 'nope'},
      }, 404);
    });
    final api = ApiClient(
      baseUrl: 'http://t',
      client: client,
      tokenStore: MemoryTokenStore(),
    );
    final state = AppState(seed: false, api: api, auth: RemoteAuthBackend(api));
    final data = OnboardingData()
      ..name = 'Amir'
      ..email = 'amir@x.edu';
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: CupertinoApp(
          debugShowCheckedModeBanner: false,
          theme: appCupertinoTheme,
          home: VerifyCodeScreen(
            data: data,
            purpose: VerifyPurpose.signUp,
            devCode: '095525',
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    // A wrong code is refused and nobody is signed in.
    await tester.enterText(find.byType(EditableText), '111111');
    await settle(tester);
    expect(find.text('That code is incorrect or has expired.'), findsOneWidget);
    expect(state.signedIn, isFalse);

    // The right one signs in right away; the onboarding answers collected
    // before the account existed are saved on it.
    await tester.enterText(find.byType(EditableText), '095525');
    await settle(tester);
    expect(state.signedIn, isTrue);
    expect(state.user!.email, 'amir@x.edu');
    expect(find.text('Your studies'), findsNothing);
    expect(patched?['affiliation'], 'Undergraduate');
    expect(patched?['subjects'], ['Physics', 'Mathematics']);
    expect(calls, contains('GET /api/bootstrap'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('verify code counts down and offers resend', (tester) async {
    await pumpAuth(
      tester,
      (d) => VerifyCodeScreen(
        data: d..email = 'jane@x.edu',
        purpose: VerifyPurpose.resetPassword,
      ),
    );
    expect(find.text('Resend code in 0:30'), findsOneWidget);
    await tester.pump(const Duration(seconds: 31));
    expect(find.text('Resend code'), findsOneWidget);
    await tester.tap(find.text('Resend code'));
    await tester.pump();
    expect(find.text('Resend code in 0:30'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('forgot password → code → new password → success → sign in', (
    tester,
  ) async {
    await pumpAuth(tester, (d) => SignInScreen(data: d));
    await tester.ensureVisible(find.text('Forgot password?'));
    await tester.tap(find.text('Forgot password?'));
    await settle(tester, 400);
    expect(find.text('Send reset code'), findsOneWidget);

    await tester.tap(find.text('Send reset code'));
    await tester.pump();
    expect(find.text('Enter your email address'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), 'jane@x.edu');
    await tester.tap(find.text('Send reset code'));
    await settle(tester);
    expect(find.text('Check your email'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), '654321');
    await settle(tester);
    expect(find.text('Set a new password'), findsOneWidget);

    await tester.tap(find.text('Update password'));
    await tester.pump();
    expect(find.text('Use at least 8 characters'), findsOneWidget);

    await tester.enterText(find.byType(EditableText).at(0), 'Newpass123!');
    await tester.enterText(find.byType(EditableText).at(1), 'Newpass123!');
    await tester.pump();
    await tester.tap(find.text('Update password'));
    await settle(tester);
    expect(find.text('Password updated'), findsOneWidget);

    await tester.tap(find.text('Back to sign in'));
    await settle(tester);
    expect(find.text('Welcome back'), findsOneWidget);
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('splash shows only the logo and name, then hands over', (
    tester,
  ) async {
    var done = 0;
    await pumpAuth(tester, (_) => SplashScreen(onDone: (_) => done++));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('StudyBuddy'), findsOneWidget);
    expect(find.byType(AppLogoWidget), findsOneWidget);
    expect(find.byType(CupertinoActivityIndicator), findsNothing);
    expect(find.textContaining('Study smarter'), findsNothing);
    expect(done, 0);
    await tester.pump(const Duration(seconds: 3));
    expect(done, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(done, 1);
  });

  testWidgets('first screen is the splash, then the welcome page opens', (
    tester,
  ) async {
    await pumpAuth(tester, (_) => const OnboardingFlow());
    expect(find.byType(AppLogoWidget), findsOneWidget);
    expect(find.text('Get started'), findsNothing);
    // Even if the first frames are slow, the splash stays up for its full time.
    await tester.pump(const Duration(milliseconds: 1000));
    expect(find.text('Get started'), findsNothing);
    await tester.pump(const Duration(milliseconds: 3800));
    expect(find.text('Get started'), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Get started'), findsOneWidget);
  });

  testWidgets('onboarding deep links open the auth pages', (tester) async {
    for (final entry in const {
      'auth': 'Welcome back',
      'signup': 'Create your account',
      'forgot': 'Forgot password?',
      'verify': 'Check your email',
    }.entries) {
      await pumpAuth(tester, (_) => OnboardingFlow(initialStep: entry.key));
      expect(find.text(entry.value), findsOneWidget, reason: entry.key);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 31));
    }
  });
}
