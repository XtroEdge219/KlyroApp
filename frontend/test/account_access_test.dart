import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:studybuddy/core/services/api/api_client.dart';
import 'package:studybuddy/core/services/api/codec.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/shared/account_access_screens.dart';
import 'package:studybuddy/screens/teacher/teacher_home_and_classes.dart';

import 'test_helpers.dart';

const _enrollment = {
  'code': 'K7M2QX9P',
  'name': 'Physics 101',
  'subject': 'Physics',
  'section': 'A',
  'room': 'R12',
  'schedule': 'Mon 9:00',
  'teacherName': 'Prof. Vance',
  'joinedAt': '2026-01-05T09:00:00.000Z',
};

/// Fake server: records calls, answers the enrolment / session endpoints.
class _Server {
  _Server(this.role, {this.hasPassword = true});
  final UserRole role;
  final bool hasPassword;
  Map<String, Object?>? deleteBody;
  final calls = <String>[];
  var members = <Map<String, Object?>>[
    {
      'id': '11111111-1111-1111-1111-111111111111',
      'name': 'Ada Lovelace',
      'email': 'ada@school.edu',
      'joinedAt': '2026-01-06T10:00:00.000Z',
    },
  ];
  var devices = <Map<String, Object?>>[
    {
      'id': 'a' * 8 + '-0000-0000-0000-000000000001',
      'device': 'StudyBuddy app on Android',
      'createdAt': '2026-01-01T00:00:00.000Z',
      'lastUsedAt': '2026-01-02T00:00:00.000Z',
      'current': true,
    },
    {
      'id': 'b' * 8 + '-0000-0000-0000-000000000002',
      'device': 'Chrome on Windows',
      'createdAt': '2026-01-01T00:00:00.000Z',
      'lastUsedAt': '2026-01-02T00:00:00.000Z',
      'current': false,
    },
  ];

  Future<http.Response> handle(http.Request r) async {
    calls.add('${r.method} ${r.url.path}');
    http.Response ok(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
    http.Response fail(int status, String code, String message) => ok({
      'error': {'code': code, 'message': message},
    }, status);

    final path = r.url.path;
    if (path == '/api/bootstrap') {
      return ok({
        'user': {
          'name': 'Ada',
          'email': 'ada@school.edu',
          'role': role.name,
          'hasPassword': hasPassword,
        },
      });
    }
    if (r.method == 'POST' && path == '/api/enrollments') {
      final code = (jsonDecode(r.body) as Map)['code'];
      return code == 'K7M2QX9P'
          ? ok(_enrollment, 201)
          : fail(404, 'class_not_found', 'No class matches that code.');
    }
    if (r.method == 'DELETE' && path.startsWith('/api/enrollments/')) {
      return ok({'ok': true});
    }
    if (path.endsWith('/members')) return ok({'items': members});
    if (r.method == 'DELETE' && path.contains('/members/')) {
      members = [];
      return ok({'ok': true});
    }
    if (path.endsWith('/regenerate-code')) return ok({'joinCode': 'NEWC2345'});
    if (r.method == 'GET' && path == '/api/me/sessions') {
      return ok({'items': devices});
    }
    if (r.method == 'POST' && path == '/api/me/sessions/revoke-others') {
      devices = [devices.first];
      return ok({'ok': true});
    }
    if (r.method == 'DELETE' && path == '/api/me') {
      deleteBody = (jsonDecode(r.body) as Map).cast();
      return ok({'ok': true});
    }
    if (r.method == 'POST' && path == '/api/me/password') {
      final body = jsonDecode(r.body) as Map;
      return body['currentPassword'] == 'old-password'
          ? ok({'ok': true})
          : fail(401, 'invalid_credentials', 'Your current password is incorrect.');
    }
    if (r.method == 'PUT' && path.startsWith('/api/classes/')) {
      return ok({'id': path.split('/').last, 'joinCode': 'ABCD2345'});
    }
    return fail(404, 'not_found', 'Not found.');
  }
}

Future<(AppState, _Server)> _remoteState(
  UserRole role, {
  bool hasPassword = true,
}) async {
  final server = _Server(role, hasPassword: hasPassword);
  final api = ApiClient(
    baseUrl: 'http://test',
    client: MockClient(server.handle),
    tokenStore: MemoryTokenStore(),
  );
  await api.setSession('access', 'refresh');
  final state = AppState(seed: false, api: api);
  state.signIn(
    UserProfile(name: 'Ada', email: 'ada@school.edu', role: role),
  );
  // Let the sign-in bootstrap finish before the test starts.
  for (var i = 0; i < 100; i++) {
    await Future<void>.value();
  }
  return (state, server);
}

void main() {
  group('codec', () {
    test('enrollments, members and devices decode', () {
      final e = enrollmentFromApi(_enrollment);
      expect(e.code, 'K7M2QX9P');
      expect(e.teacherName, 'Prof. Vance');
      expect(e.joinedAt.year, 2026);

      final m = memberFromApi({'id': 'x', 'name': 'Ada', 'email': 'a@b.c'});
      expect(m.name, 'Ada');

      final d = sessionFromApi({'id': 's', 'device': 'Chrome', 'current': true});
      expect(d.current, isTrue);
    });

    test('a class carries the join code the server issued', () {
      final c = classFromApi({'id': 'c1', 'name': 'Physics', 'joinCode': 'ABCD2345'});
      expect(c.joinCode, 'ABCD2345');
      expect(c.copyWith(joinCode: 'ZZZZ2222').joinCode, 'ZZZZ2222');
      expect(c.copyWith().joinCode, 'ABCD2345');
    });

    test('join codes are shown in two groups', () {
      expect(formatJoinCode('K7M2QX9P'), 'K7M2-QX9P');
      expect(formatJoinCode(''), '');
    });
  });

  group('AppState with a server account', () {
    test('without a session the enrolment calls explain what is needed', () async {
      final s = AppState(seed: false);
      await expectLater(
        s.joinClass('K7M2QX9P'),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'no_session')),
      );
    });

    test('joinClass / leaveClass keep the local list in step', () async {
      final (s, server) = await _remoteState(UserRole.student);
      await s.joinClass('K7M2QX9P');
      await s.joinClass('K7M2QX9P'); // joining twice does not duplicate
      expect(s.enrollments.map((e) => e.name), ['Physics 101']);

      await s.leaveClass('K7M2QX9P');
      expect(s.enrollments, isEmpty);
      expect(server.calls, contains('DELETE /api/enrollments/K7M2QX9P'));
    });

    test('a wrong code surfaces the server message', () async {
      final (s, _) = await _remoteState(UserRole.student);
      await expectLater(
        s.joinClass('ZZZZZZZZ'),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'class_not_found')),
      );
      expect(s.enrollments, isEmpty);
    });

    test('regenerating a code updates the class', () async {
      final (s, _) = await _remoteState(UserRole.teacher);
      final c = s.addClass(
        name: 'Physics',
        subject: 'Physics',
        section: 'A',
        room: 'R1',
        schedule: 'Mon',
      );
      final code = await s.regenerateClassCode(c.id);
      expect(s.classById(c.id)!.joinCode, code);
    });

    test('the class code issued on first save is adopted', () async {
      final (s, _) = await _remoteState(UserRole.teacher);
      final c = s.addClass(
        name: 'Physics',
        subject: 'Physics',
        section: 'A',
        room: 'R1',
        schedule: 'Mon',
      );
      await s.classMembers(c.id); // waits for the sync queue
      expect(s.classById(c.id)!.joinCode, 'ABCD2345');
    });

    test('a real account cannot switch role', () async {
      final (s, _) = await _remoteState(UserRole.student);
      s.switchRole(UserRole.teacher);
      expect(s.role, UserRole.student);
    });

    test('offline demo accounts still can', () {
      final s = AppState();
      s.signIn(const UserProfile(name: 'Jane', email: 'j@x.y', role: UserRole.student));
      s.switchRole(UserRole.teacher);
      expect(s.role, UserRole.teacher);
    });
  });

  group('screens', () {
    testWidgets('joining a class: bad code shows the reason, good code lists it', (tester) async {
      final (s, _) = await _remoteState(UserRole.student);
      await pumpApp(tester, const MyClassesScreen(), state: s);
      expect(find.text('No classes yet'), findsOneWidget);

      await tester.enterText(find.byType(EditableText).first, 'ZZZZ-ZZZZ');
      await tester.tap(find.text('Join class'));
      await tester.pumpAndSettle();
      expect(find.text('No class matches that code.'), findsOneWidget);

      await tester.enterText(find.byType(EditableText).first, 'k7m2-qx9p');
      await tester.tap(find.text('Join class'));
      await tester.pumpAndSettle();
      expect(find.text('Physics 101'), findsOneWidget);
      expect(find.text('No classes yet'), findsNothing);
      await tester.pump(const Duration(seconds: 5)); // toast timers
    });

    testWidgets('a too-short code is rejected before calling the server', (tester) async {
      final (s, server) = await _remoteState(UserRole.student);
      await pumpApp(tester, const MyClassesScreen(), state: s);
      await tester.enterText(find.byType(EditableText).first, 'ABC');
      await tester.tap(find.text('Join class'));
      await tester.pumpAndSettle();
      expect(find.text('Enter the 8-character code from your teacher.'), findsOneWidget);
      expect(server.calls.where((c) => c.contains('enrollments')), isEmpty);
    });

    testWidgets('teacher sees the code and can remove a student', (tester) async {
      final (s, server) = await _remoteState(UserRole.teacher);
      final c = s.addClass(
        name: 'Physics',
        subject: 'Physics',
        section: 'A',
        room: 'R1',
        schedule: 'Mon',
      );
      await s.classMembers(c.id);
      await pumpApp(tester, ClassAccessScreen(classId: c.id), state: s);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('join-code')), findsOneWidget);
      expect(find.text('ABCD-2345'), findsOneWidget);
      expect(find.text('Ada Lovelace'), findsOneWidget);

      await tester.tap(find.byIcon(CupertinoIcons.person_badge_minus));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();
      expect(find.text('Ada Lovelace'), findsNothing);
      expect(find.text('Nobody has joined yet'), findsOneWidget);
      expect(server.calls.any((x) => x.startsWith('DELETE') && x.contains('/members/')), isTrue);
    });

    testWidgets('class page lists the students who joined, without fake marks', (tester) async {
      final (s, server) = await _remoteState(UserRole.teacher);
      final c = s.addClass(
        name: 'Physics',
        subject: 'Physics',
        section: 'A',
        room: 'R1',
        schedule: 'Mon',
      );
      s.addStudentToClass(c.id, 'Grace Hopper'); // paper-only name
      await pumpApp(tester, ClassDetailScreen(classId: c.id), state: s, size: const Size(390, 1500));
      await tester.pumpAndSettle();

      expect(server.calls, contains('GET /api/classes/${c.id}/members'));
      expect(find.text('Students (2)'), findsOneWidget);
      expect(find.text('Ada Lovelace'), findsOneWidget);
      expect(find.textContaining('No marks yet · joined 6 Jan'), findsOneWidget);
      expect(find.text('Grace Hopper'), findsOneWidget);
      expect(find.text('No marks yet · paper only'), findsOneWidget);
      expect(find.text('No marks'), findsNWidgets(2));
      expect(find.textContaining('Attendance'), findsNothing);

      await tester.tap(find.text('Ada Lovelace'));
      await tester.pumpAndSettle();
      expect(find.text('ada@school.edu'), findsOneWidget);
      expect(find.text('Joined with code'), findsOneWidget);
    });

    testWidgets('security lists devices and signs the others out', (tester) async {
      final (s, server) = await _remoteState(UserRole.student);
      await pumpApp(tester, const SecurityScreen(), state: s);
      await tester.pumpAndSettle();

      expect(find.text('StudyBuddy app on Android'), findsOneWidget);
      expect(find.text('Chrome on Windows'), findsOneWidget);
      expect(find.text('This device'), findsOneWidget);

      await tester.tap(find.text('Sign out all other devices'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out').last);
      await tester.pumpAndSettle();

      expect(server.calls, contains('POST /api/me/sessions/revoke-others'));
      expect(find.text('Chrome on Windows'), findsNothing);
      await tester.pump(const Duration(seconds: 5)); // toast timers
    });

    testWidgets('changing the password checks input and reports a wrong current password', (tester) async {
      final (s, _) = await _remoteState(UserRole.student);
      await pumpApp(tester, const SecurityScreen(), state: s);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Change password').first);
      await tester.pumpAndSettle();

      final fields = find.byType(EditableText);
      await tester.enterText(fields.at(0), 'wrong-password');
      await tester.enterText(fields.at(1), 'short');
      await tester.enterText(fields.at(2), 'short');
      await tester.tap(find.text('Change password').last);
      await tester.pumpAndSettle();
      expect(find.text('Use at least 8 characters.'), findsOneWidget);

      await tester.enterText(fields.at(1), 'brand-new-pass');
      await tester.enterText(fields.at(2), 'brand-new-pass');
      await tester.tap(find.text('Change password').last);
      await tester.pumpAndSettle();
      expect(find.text('Your current password is incorrect.'), findsOneWidget);

      await tester.enterText(fields.at(0), 'old-password');
      await tester.tap(find.text('Change password').last);
      await tester.pumpAndSettle();
      expect(find.text('Password changed'), findsOneWidget);
      // Let the toast's timers finish.
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('each change-password field has its own show/hide eye', (tester) async {
      final (s, _) = await _remoteState(UserRole.student);
      await pumpApp(tester, const SecurityScreen(), state: s);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change password').first);
      await tester.pumpAndSettle();

      bool hidden(int i) =>
          tester.widget<EditableText>(find.byType(EditableText).at(i)).obscureText;
      expect(find.bySemanticsLabel('Show password'), findsNWidgets(3));
      expect([hidden(0), hidden(1), hidden(2)], [true, true, true]);

      await tester.tap(find.bySemanticsLabel('Show password').at(1));
      await tester.pumpAndSettle();
      expect([hidden(0), hidden(1), hidden(2)], [true, false, true]);
      expect(find.bySemanticsLabel('Hide password'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Hide password'));
      await tester.pumpAndSettle();
      expect(hidden(1), isTrue);
    });

    testWidgets('a Google-only account has no password to change and deletes by email', (tester) async {
      final (s, server) = await _remoteState(UserRole.student, hasPassword: false);
      expect(s.user!.hasPassword, isFalse);
      await pumpApp(tester, const SecurityScreen(), state: s);
      await tester.pumpAndSettle();

      expect(find.text('Change password'), findsNothing);
      expect(find.text('Signed in with Google'), findsOneWidget);

      await tester.tap(find.text('Delete account').first);
      await tester.pumpAndSettle();
      expect(find.text('Account email'), findsOneWidget);

      // An empty field is refused before anything is sent.
      await tester.tap(find.text('Delete account').last);
      await tester.pumpAndSettle();
      expect(find.text('Type your account email to confirm.'), findsOneWidget);

      await tester.enterText(find.byType(EditableText).last, 'ada@school.edu');
      await tester.tap(find.text('Delete account').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();

      expect(server.deleteBody, {'confirmEmail': 'ada@school.edu'});
      expect(s.signedIn, isFalse);
      await tester.pump(const Duration(seconds: 5));
    });
  });
}
