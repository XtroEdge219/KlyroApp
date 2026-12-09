import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:studybuddy/core/services/api/api_client.dart';
import 'package:studybuddy/core/services/error_reporter.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/widgets/app_loader.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/shared/feedback_screen.dart';
import 'package:studybuddy/screens/student/student_tests_and_profile.dart';
import 'package:studybuddy/screens/teacher/teacher_home_and_classes.dart';

import 'test_helpers.dart';

// "Send feedback": the Profile / Settings row and the feedback screen.

const _rateLimited = "You've sent a lot of feedback today. Try again tomorrow.";
const _tooShort = 'Message must be between 5 and 2000 characters.';

class _Server {
  _Server({this.feedbackStatus = 201, this.feedbackBody, this.delay});
  final int feedbackStatus;
  final Object? feedbackBody;
  final Duration? delay;
  final feedbackPosts = <Map<String, Object?>>[];

  Future<http.Response> handle(http.Request r) async {
    http.Response reply(int status, Object body) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
    if (r.method == 'POST' && r.url.path == '/api/feedback') {
      feedbackPosts.add((jsonDecode(r.body) as Map).cast<String, Object?>());
      if (delay != null) await Future<void>.delayed(delay!);
      return reply(feedbackStatus, feedbackBody ?? {'id': 'f1', 'ok': true});
    }
    return reply(404, {
      'error': {'code': 'not_found', 'message': 'Not found.'},
    });
  }
}

Future<AppState> _remote(UserRole role, _Server server) async {
  final api = ApiClient(
    baseUrl: 'http://test',
    client: MockClient(server.handle),
    tokenStore: MemoryTokenStore(),
  );
  await api.setSession('access', 'refresh');
  final state = AppState(seed: false, api: api);
  state.signIn(
    UserProfile(name: 'Ada Lovelace', email: 'ada@school.edu', role: role),
  );
  for (var i = 0; i < 100; i++) {
    await Future<void>.value();
  }
  return state;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

/// Lets the toast's 2.2 s timer fire so no timer is left pending.
Future<void> _drainToast(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 3));

AppButton _sendButton(WidgetTester tester) =>
    tester.widget<AppButton>(find.byType(AppButton));

Future<void> _openFeedback(
  WidgetTester tester,
  _Server server, {
  Size size = const Size(390, 844),
}) async {
  final state = await _remote(UserRole.student, server);
  await pumpApp(tester, const FeedbackScreen(), state: state, size: size);
}

void main() {
  group('Send feedback row', () {
    testWidgets('student Profile shows it for a server account', (
      tester,
    ) async {
      final state = await _remote(UserRole.student, _Server());
      await pumpApp(
        tester,
        const ProfileAndSettingsScreen(),
        state: state,
        size: const Size(390, 2400),
      );
      expect(find.text('HELP'), findsOneWidget);
      expect(find.text('Send feedback'), findsOneWidget);
      expect(find.byIcon(CupertinoIcons.chat_bubble_text), findsOneWidget);
    });

    testWidgets('teacher settings shows it for a server account', (
      tester,
    ) async {
      final state = await _remote(UserRole.teacher, _Server());
      await pumpApp(
        tester,
        const TeacherProfileScreen(),
        role: UserRole.teacher,
        state: state,
        size: const Size(390, 2400),
      );
      expect(find.text('Send feedback'), findsOneWidget);
      expect(find.byIcon(CupertinoIcons.chat_bubble_text), findsOneWidget);
    });

    testWidgets('the offline demo hides it (it needs a server account)', (
      tester,
    ) async {
      await pumpApp(
        tester,
        const ProfileAndSettingsScreen(),
        size: const Size(390, 2400),
      );
      expect(find.text('Send feedback'), findsNothing);
      expect(find.text('HELP'), findsNothing);
    });

    testWidgets('tapping the row opens the feedback screen', (tester) async {
      final state = await _remote(UserRole.student, _Server());
      await pumpApp(
        tester,
        const ProfileAndSettingsScreen(),
        state: state,
        size: const Size(390, 2400),
      );
      await tester.tap(find.text('Send feedback'));
      await _settle(tester);
      expect(find.text('WHAT IS IT ABOUT?'), findsOneWidget);
      expect(find.text('Bug'), findsOneWidget);
      expect(find.text('Idea'), findsOneWidget);
      expect(find.text('Question'), findsOneWidget);
      expect(find.text('Other'), findsOneWidget);
      expect(find.text(FeedbackCopy.helper), findsOneWidget);
      expect(find.text('0 / 2000'), findsOneWidget);
    });
  });

  group('Feedback screen', () {
    testWidgets('Send stays disabled below 5 characters', (tester) async {
      await _openFeedback(tester, _Server());
      expect(_sendButton(tester).onPressed, isNull);

      await tester.enterText(find.byType(EditableText), 'abcd');
      await tester.pump();
      expect(find.text('4 / 2000'), findsOneWidget);
      expect(_sendButton(tester).onPressed, isNull);

      // Surrounding spaces do not count.
      await tester.enterText(find.byType(EditableText), '  ab  ');
      await tester.pump();
      expect(_sendButton(tester).onPressed, isNull);

      await tester.enterText(find.byType(EditableText), 'abcde');
      await tester.pump();
      expect(_sendButton(tester).onPressed, isNotNull);
    });

    testWidgets('the field stops at 2000 characters', (tester) async {
      await _openFeedback(tester, _Server(), size: const Size(390, 1400));
      await tester.enterText(find.byType(EditableText), 'x' * 2500);
      await tester.pump();
      expect(find.text('2000 / 2000'), findsOneWidget);
    });

    testWidgets('posts the right JSON, thanks the user and goes back', (
      tester,
    ) async {
      final server = _Server();
      final state = await _remote(UserRole.student, server);
      await pumpApp(
        tester,
        const ProfileAndSettingsScreen(),
        state: state,
        size: const Size(390, 2400),
      );
      await tester.tap(find.text('Send feedback'));
      await _settle(tester);

      await tester.tap(find.text('Bug'));
      await tester.pump();
      await tester.enterText(
        find.byType(EditableText),
        '  The quiz timer freezes on the last question.  ',
      );
      await tester.pump();
      await tester.tap(find.text('Send'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await _settle(tester);

      expect(server.feedbackPosts, hasLength(1));
      final body = server.feedbackPosts.single;
      expect(body['category'], 'bug');
      expect(body['message'], 'The quiz timer freezes on the last question.');
      expect(body['appVersion'], ErrorReporter.appVersion);
      expect(body['platform'], isA<String>());
      expect(body['platform'], isNotEmpty);
      expect(body.keys.toSet(), {
        'category',
        'message',
        'appVersion',
        'platform',
      });

      expect(find.text(FeedbackCopy.thanks), findsOneWidget);
      expect(find.text('WHAT IS IT ABOUT?'), findsNothing, reason: 'popped');
      expect(find.text('Send feedback'), findsOneWidget);
      await _drainToast(tester);
    });

    testWidgets('shows a spinner while sending', (tester) async {
      final server = _Server(delay: const Duration(seconds: 1));
      await _openFeedback(tester, server);
      await tester.enterText(find.byType(EditableText), 'Love the new quiz.');
      await tester.pump();
      await tester.tap(find.text('Send'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(AppSpinner), findsOneWidget);
      expect(_sendButton(tester).loading, isTrue);
      // A second tap while sending does not post twice.
      await tester.tap(find.byType(AppButton), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 500));
      expect(server.feedbackPosts, hasLength(1));
      await _drainToast(tester);
    });

    testWidgets('a rejected message shows the server text inline', (
      tester,
    ) async {
      final server = _Server(
        feedbackStatus: 400,
        feedbackBody: {
          'error': {'code': 'invalid_field', 'message': _tooShort},
        },
      );
      await _openFeedback(tester, server);
      await tester.enterText(find.byType(EditableText), 'Something broke.');
      await tester.pump();
      await tester.tap(find.text('Send'));
      await _settle(tester);

      expect(find.text(_tooShort), findsOneWidget);
      expect(find.text(FeedbackCopy.thanks), findsNothing);
      expect(find.text('WHAT IS IT ABOUT?'), findsOneWidget, reason: 'stays');
      expect(_sendButton(tester).onPressed, isNotNull, reason: 'can edit');

      // Typing clears the error.
      await tester.enterText(find.byType(EditableText), 'Something broke!');
      await tester.pump();
      expect(find.text(_tooShort), findsNothing);
    });

    testWidgets('the daily limit shows its message', (tester) async {
      final server = _Server(
        feedbackStatus: 429,
        feedbackBody: {
          'error': {'code': 'rate_limited', 'message': _rateLimited},
        },
      );
      await _openFeedback(tester, server);
      await tester.enterText(find.byType(EditableText), 'One more thing.');
      await tester.pump();
      await tester.tap(find.text('Send'));
      await _settle(tester);
      expect(find.text(_rateLimited), findsOneWidget);
    });

    testWidgets('an offline demo account is told to sign in', (tester) async {
      await pumpApp(tester, const FeedbackScreen());
      expect(find.text(FeedbackCopy.signInNeeded), findsOneWidget);
      await tester.enterText(find.byType(EditableText), 'Hello there.');
      await tester.pump();
      expect(_sendButton(tester).onPressed, isNull);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('no overflow at 320pt wide, text x$scale', (tester) async {
        final state = await _remote(UserRole.student, _Server());
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpApp(
          tester,
          const FeedbackScreen(),
          state: state,
          size: const Size(320, 640),
        );
        await tester.enterText(
          find.byType(EditableText),
          'A long message about the app. ' * 6,
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
