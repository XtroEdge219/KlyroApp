import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/main.dart';
import 'package:studybuddy/screens/shared/subscription_screens.dart';

/// Onboarding → sign up → free-trial page → home, in the offline demo app.

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

Future<void> _tap(WidgetTester tester, String text) async {
  final f = find.text(text);
  expect(f, findsWidgets, reason: 'looking for "$text"');
  await tester.ensureVisible(f.first);
  await tester.pump(const Duration(milliseconds: 50));
  await tester.tap(f.first, warnIfMissed: false);
  await _settle(tester);
}

AppState _state(WidgetTester tester) =>
    AppScope.read(tester.element(find.byType(CupertinoApp)));

/// Walks the real app up to (and through) account creation.
Future<AppState> _signUp(WidgetTester tester) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  tester.view.physicalSize = const Size(390, 844) * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(const StudyBuddyApp());
  await tester.pump(const Duration(seconds: 5));
  await tester.pump(const Duration(seconds: 1));
  final state = _state(tester);

  await _tap(tester, 'Get started');
  expect(find.text('Your role'), findsWidgets);
  await _tap(tester, 'Continue');
  // The questions come first: nothing has been created yet.
  expect(find.text('Your studies'), findsWidgets);
  expect(state.signedIn, isFalse);
  await _tap(tester, 'Continue');
  expect(find.text('Permissions'), findsWidgets);
  await _tap(tester, 'Allow & Continue');
  expect(find.text('Create your account'), findsWidgets);

  await tester.enterText(find.byType(EditableText).at(0), 'Jane Doe');
  await tester.enterText(find.byType(EditableText).at(1), 'jane@x.edu');
  await tester.enterText(find.byType(EditableText).at(2), 'Abcdef12!x');
  await tester.enterText(find.byType(EditableText).at(3), 'Abcdef12!x');
  await tester.pump();
  await tester.ensureVisible(find.byKey(const ValueKey('terms-checkbox')));
  await tester.tap(find.byKey(const ValueKey('terms-checkbox')));
  await tester.pump();
  await _tap(tester, 'Create account');
  await tester.enterText(find.byType(EditableText), '123456');
  await _settle(tester);
  return state;
}

void main() {
  testWidgets('new account sees the trial page before home, and can start it', (
    tester,
  ) async {
    final state = await _signUp(tester);

    expect(state.signedIn, isTrue);
    expect(find.byType(TrialOfferScreen), findsOneWidget);
    expect(find.textContaining('FREE', findRichText: true), findsWidgets);
    expect(find.text('No payment due now'), findsOneWidget);
    expect(find.text('Quick actions'), findsNothing);
    expect(state.subscription.info.onTrial, isFalse);

    await _tap(tester, 'Start my 7-day free trial');
    expect(find.byType(TrialOfferScreen), findsNothing);
    expect(state.trialOfferPending, isFalse);
    expect(state.subscription.info.onTrial, isTrue);
    expect(find.text('Quick actions'), findsWidgets);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('skipping the trial page lands on home with the Free plan', (
    tester,
  ) async {
    final state = await _signUp(tester);
    expect(find.byType(TrialOfferScreen), findsOneWidget);

    await _tap(tester, 'Continue with the Free plan');
    expect(find.byType(TrialOfferScreen), findsNothing);
    expect(state.subscription.info.onTrial, isFalse);
    expect(find.text('Quick actions'), findsWidgets);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('trial page fits small and large phones without overflow', (
    tester,
  ) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    addTearDown(tester.view.reset);
    for (final size in const [Size(320, 568), Size(390, 844)]) {
      tester.view.physicalSize = size * 3;
      tester.view.devicePixelRatio = 3;
      final state = AppState()
        ..signIn(
          const UserProfile(
            name: 'Jane',
            email: 'j@x.y',
            role: UserRole.student,
          ),
          newAccount: true,
        );
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: CupertinoApp(
            debugShowCheckedModeBanner: false,
            theme: appCupertinoTheme,
            home: const TrialOfferScreen(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Start my 7-day free trial'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '$size');
    }
  });

  testWidgets('signing in to an existing account skips the trial page', (
    tester,
  ) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const StudyBuddyApp());
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    final state = _state(tester);

    await _tap(tester, 'I already have an account');
    await tester.enterText(find.byType(EditableText).at(0), 'jane@x.edu');
    await tester.enterText(find.byType(EditableText).at(1), 'hunter22');
    await tester.pump();
    await tester.tap(find.text('Sign in').last);
    await tester.pump(const Duration(milliseconds: 800));
    await _settle(tester);

    expect(state.signedIn, isTrue);
    expect(state.trialOfferPending, isFalse);
    expect(find.byType(TrialOfferScreen), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  });
}
