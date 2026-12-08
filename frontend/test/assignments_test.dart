import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:studybuddy/core/services/api/api_client.dart';
import 'package:studybuddy/core/services/classroom/assignments.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/student/assigned_tests_screens.dart';
import 'package:studybuddy/screens/student/student_home_and_chat.dart';
import 'package:studybuddy/screens/student/student_tests_and_profile.dart';
import 'package:studybuddy/screens/teacher/teacher_lesson_and_assessment.dart';

import 'test_helpers.dart';

const _ref = '11111111-1111-1111-1111-111111111111:e1';

Map<String, Object?> _summary({Map<String, Object?>? submission}) => {
  'ref': _ref,
  'examId': 'e1',
  'title': 'Waves quiz',
  'subject': 'Physics',
  'className': 'Physics 11A',
  'classCode': 'K7M2QX9P',
  'teacherName': 'Prof. Vance',
  'durationMinutes': 20,
  'dueAt': DateTime.now().add(const Duration(days: 2)).toUtc().toIso8601String(),
  'questionCount': 2,
  'totalMarks': 3,
  'closed': false,
  'submission': submission,
};

const _paperQuestions = [
  {
    'id': 'q1',
    'topic': 'Waves',
    'text': 'Unit of frequency?',
    'options': ['Hz', 'W', 'Pa'],
    'marks': 1,
  },
  {
    'id': 'q2',
    'topic': 'Waves',
    'text': 'Speed of light?',
    'options': ['3e8', '3e6', '3e4'],
    'marks': 2,
  },
];

class _Server {
  _Server(this.role);
  final UserRole role;
  final calls = <String>[];
  Map<String, Object?>? submitted;
  Map<String, Object?>? examPut;
  int failSubmits = 0;
  Map<String, Object?>? mySubmission;

  Future<http.Response> handle(http.Request r) async {
    calls.add('${r.method} ${r.url.path}');
    http.Response ok(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
    final path = r.url.path;
    if (path == '/api/bootstrap') {
      return ok({
        'user': {'name': 'Ada', 'email': 'ada@school.edu', 'role': role.name},
        if (role == UserRole.student)
          'assignments': [_summary(submission: mySubmission)],
      });
    }
    if (r.method == 'GET' && path == '/api/assignments') {
      return ok({
        'items': [_summary(submission: mySubmission)],
      });
    }
    if (r.method == 'GET' && path == '/api/assignments/$_ref') {
      return ok({
        ..._summary(submission: mySubmission),
        'questions': [
          for (var i = 0; i < _paperQuestions.length; i++)
            {..._paperQuestions[i], if (mySubmission != null) 'correct': 0},
        ],
        if (mySubmission != null) 'answers': [0, 1],
      });
    }
    if (r.method == 'POST' && path == '/api/assignments/$_ref/submit') {
      if (failSubmits > 0) {
        failSubmits--;
        return ok({
          'error': {'code': 'server_error', 'message': 'Server is busy.'},
        }, 503);
      }
      submitted = (jsonDecode(r.body) as Map).cast();
      mySubmission = {
        'score': 1,
        'total': 3,
        'durationSeconds': 60,
        'submittedAt': DateTime.now().toUtc().toIso8601String(),
        'revealed': false,
      };
      return ok({...mySubmission!, 'answers': submitted!['answers']}, 201);
    }
    if (r.method == 'GET' && path == '/api/submissions') {
      return ok({'items': []});
    }
    if (r.method == 'PUT' && path.startsWith('/api/exams/')) {
      examPut = (jsonDecode(r.body) as Map).cast();
      return ok({'id': path.split('/').last});
    }
    if (r.method == 'PUT' && path.startsWith('/api/classes/')) {
      return ok({'id': path.split('/').last, 'joinCode': 'ABCD2345'});
    }
    return ok({
      'error': {'code': 'not_found', 'message': 'Not found.'},
    }, 404);
  }
}

Future<(AppState, _Server)> _remote(UserRole role) async {
  final server = _Server(role);
  final api = ApiClient(
    baseUrl: 'http://test',
    client: MockClient(server.handle),
    tokenStore: MemoryTokenStore(),
  );
  await api.setSession('access', 'refresh');
  final state = AppState(seed: false, api: api);
  state.signIn(UserProfile(name: 'Ada', email: 'ada@school.edu', role: role));
  for (var i = 0; i < 100; i++) {
    await Future<void>.value();
  }
  return (state, server);
}

Assignment _assignment({
  DateTime? due,
  bool closed = false,
  AssignmentResult? result,
}) => Assignment(
  ref: _ref,
  title: 'Waves quiz',
  subject: 'Physics',
  className: 'Physics 11A',
  teacherName: 'Prof. Vance',
  durationMinutes: 20,
  questionCount: 2,
  totalMarks: 3,
  dueAt: due,
  closed: closed,
  result: result,
);

/// Pumps frames for [d]; `pumpAndSettle` cannot be used while a spinner runs.
Future<void> _pumpFor(WidgetTester tester, Duration d) async {
  for (var t = Duration.zero; t < d; t += const Duration(milliseconds: 100)) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  group('parsing', () {
    test('an assignment summary and its result', () {
      final a = assignmentFromApi(
        _summary(
          submission: {
            'score': 2,
            'total': 3,
            'durationSeconds': 90,
            'submittedAt': '2026-01-05T09:00:00.000Z',
            'revealed': true,
          },
        ),
      );
      expect(a.title, 'Waves quiz');
      expect(a.className, 'Physics 11A');
      expect(a.submitted, isTrue);
      expect(a.pending, isFalse);
      expect(a.result!.percent, 67);
      expect(a.result!.revealed, isTrue);
    });

    test('a paper without a key has no answer key', () {
      final p = assignmentPaperFromApi({
        ..._summary(),
        'questions': _paperQuestions,
      });
      expect(p.questions, hasLength(2));
      expect(p.hasKey, isFalse);
      expect(p.questions.first.options, ['Hz', 'W', 'Pa']);
      expect(p.answers, isNull);
    });

    test('online results group by exam and are marked online', () {
      final m = onlineSubmissionsFromApi([
        {
          'examId': 'e1',
          'studentId': 's1',
          'studentName': 'Bob',
          'answers': [0, null],
          'submittedAt': '2026-01-05T09:00:00.000Z',
        },
        {'examId': 5},
      ]);
      expect(m.keys, ['e1']);
      final s = m['e1']!.single;
      expect(s.online, isTrue);
      expect(s.studentName, 'Bob');
      expect(s.answers, [0, null]);
    });

    test('urgency: open before handed in, soonest deadline first', () {
      final soon = _assignment(due: DateTime.now().add(const Duration(hours: 3)));
      expect(soon.dueSoon(DateTime.now()), isTrue);
      expect(
        _assignment(due: DateTime.now().add(const Duration(days: 3))).dueSoon(DateTime.now()),
        isFalse,
      );
      // A fixed clock: on Windows two DateTime.now() calls can be equal.
      expect(
        dueLabel(soon, soon.dueAt!.subtract(const Duration(hours: 2, minutes: 59))),
        'Due in 2 h',
      );
      expect(dueLabel(_assignment(), DateTime.now()), 'No deadline');
    });
  });

  group('student', () {
    testWidgets('Home lists open tests and hides the block when there are none', (
      tester,
    ) async {
      final state = await pumpApp(tester, const StudentHomeScreen());
      expect(find.text('Assigned to you'), findsNothing);

      state.setAssignments([
        _assignment(due: DateTime.now().add(const Duration(days: 2))),
      ]);
      await tester.pump();
      expect(find.text('Assigned to you'), findsOneWidget);
      expect(find.text('Waves quiz'), findsOneWidget);
      expect(find.textContaining('Physics 11A'), findsOneWidget);

      // A handed-in test is not "to do".
      state.setAssignments([
        _assignment(
          result: AssignmentResult(
            score: 2,
            total: 3,
            durationSeconds: 60,
            submittedAt: DateTime.now(),
            revealed: false,
          ),
        ),
      ]);
      await tester.pump();
      expect(find.text('Assigned to you'), findsNothing);
    });

    testWidgets('the list loads from the server and groups open tests', (tester) async {
      final (state, _) = await _remote(UserRole.student);
      state.setAssignments(const []);
      await pumpApp(tester, const AssignedTestsScreen(), state: state);
      await tester.pumpAndSettle();
      expect(find.text('Nothing assigned'), findsNothing); // server has one
      expect(find.text('Waves quiz'), findsOneWidget);
      expect(find.text('TO DO'), findsOneWidget);
    });

    testWidgets('take a test, survive a failed upload, see the server result', (
      tester,
    ) async {
      final (state, server) = await _remote(UserRole.student);
      server.failSubmits = 1;
      await pumpApp(tester, const AssignedTestsScreen(), state: state);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Waves quiz'));
      await tester.pumpAndSettle();
      expect(find.text('Instructions'), findsWidgets);
      expect(find.text('2 Qs • 20m'), findsOneWidget);

      await tester.tap(find.text('I read and understand the test rules'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Start test'));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.byType(TestTakingScreen), findsOneWidget);
      expect(find.text('Unit of frequency?'), findsOneWidget);

      await tester.tap(find.text('Hz'));
      await tester.pump();
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.text('Speed of light?'), findsOneWidget);
      await tester.tap(find.text('3e6'));
      await tester.pump();
      await tester.tap(find.text('Submit'));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      await tester.tap(find.text('Submit').last); // confirm dialog
      await _pumpFor(tester, const Duration(seconds: 3)); // spinner never settles

      // First upload fails: the answers are kept and offered again.
      expect(find.text('Could not submit'), findsOneWidget);
      expect(server.submitted, isNull);
      await tester.tap(find.text('Try again'));
      await _pumpFor(tester, const Duration(seconds: 3));

      expect(server.submitted!['answers'], [0, 1]);
      expect(find.byType(AssignedResultScreen), findsOneWidget);
      expect(find.text('33%'), findsOneWidget);
      expect(find.text('1 of 3 marks'), findsOneWidget);
      // Not past the deadline yet: no answer key.
      expect(find.text('Review answers'), findsNothing);
      expect(find.textContaining('answer key opens after the deadline'), findsOneWidget);
      expect(state.assignments.single.submitted, isTrue);
    });
  });

  group('teacher', () {
    testWidgets('assigning sends the exam with a class and a deadline', (
      tester,
    ) async {
      final (state, server) = await _remote(UserRole.teacher);
      final cls = state.addClass(
        name: 'Physics 11A',
        subject: 'Physics',
        section: 'A',
        room: 'R1',
        schedule: 'Mon',
      );
      state.addExam(
        Exam(
          id: 'e1',
          title: 'Waves quiz',
          classId: cls.id,
          subject: 'Physics',
          questions: const [
            ExamQuestion(
              id: 'q1',
              topic: 'Waves',
              text: 'Unit of frequency?',
              options: ['Hz', 'W', 'Pa', 'N'],
              correct: 0,
            ),
          ],
          status: ExamStatus.draft,
          createdAt: DateTime(2026, 1, 1),
        ),
      );
      await pumpApp(
        tester,
        const ExamsListScreen(),
        role: UserRole.teacher,
        state: state,
      );

      await tester.longPress(find.text('Waves quiz'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Assign to class'));
      await tester.pumpAndSettle();
      expect(find.text('Deadline'), findsOneWidget);
      await tester.tap(find.text('In 3 days'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));

      final exam = state.examById('e1')!;
      expect(exam.assigned, isTrue);
      expect(exam.status, ExamStatus.ready);
      expect(exam.dueAt!.isAfter(DateTime.now().add(const Duration(days: 2))), isTrue);
      expect(find.textContaining('Assigned · due'), findsOneWidget);

      for (var i = 0; i < 50; i++) {
        await Future<void>.value();
      }
      expect(server.examPut!['assigned'], isTrue);
      expect(server.examPut!['dueAt'], isNotNull);
    });

    testWidgets('offline accounts are told assigning needs sign-in', (
      tester,
    ) async {
      final state = AppState();
      state.signIn(
        const UserProfile(
          name: 'Prof. Vance',
          email: 'v@school.edu',
          role: UserRole.teacher,
        ),
      );
      state.addExam(
        Exam(
          id: 'e9',
          title: 'Heat test',
          classId: 'x',
          subject: 'Physics',
          questions: const [],
          status: ExamStatus.draft,
          createdAt: DateTime(2026, 1, 1),
        ),
      );
      await pumpApp(
        tester,
        const ExamsListScreen(),
        role: UserRole.teacher,
        state: state,
      );
      await tester.longPress(find.text('Heat test'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Assign to class'));
      await tester.pumpAndSettle();
      expect(find.text('Sign in to assign tests'), findsOneWidget);
    });
  });
}
