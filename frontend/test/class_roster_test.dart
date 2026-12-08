import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/services/classroom/class_roster.dart';
import 'package:studybuddy/models/models.dart';

const _qs = [
  ExamQuestion(
    id: 'q1',
    topic: 'Waves',
    text: 'A',
    options: ['a', 'b'],
    correct: 0,
  ),
  ExamQuestion(
    id: 'q2',
    topic: 'Waves',
    text: 'B',
    options: ['a', 'b'],
    correct: 1,
  ),
  ExamQuestion(
    id: 'q3',
    topic: 'Waves',
    text: 'C',
    options: ['a', 'b'],
    correct: 0,
  ),
  ExamQuestion(
    id: 'q4',
    topic: 'Waves',
    text: 'D',
    options: ['a', 'b'],
    correct: 1,
  ),
];

Exam _exam(String id, String classId, List<Submission> subs, {int day = 1}) =>
    Exam(
      id: id,
      title: 'Exam $id',
      classId: classId,
      subject: 'Physics',
      questions: _qs,
      status: ExamStatus.grading,
      submissions: subs,
      createdAt: DateTime(2026, 11, day),
    );

void main() {
  const room = ClassRoom(
    id: 'c1',
    name: 'Physics',
    subject: 'Physics',
    section: 'A',
    room: '',
    schedule: '',
    students: [
      // The stored grade is ignored: marks come from papers.
      ClassStudent(id: 's1', name: 'Omar Haddad', average: 97),
      // Same person as the joined member.
      ClassStudent(id: 's2', name: 'ada  LOVELACE'),
    ],
  );
  final ada = ClassMember(
    id: 'u-ada',
    name: 'Ada Lovelace',
    email: 'ada@school.edu',
    joinedAt: DateTime(2026, 11, 2),
  );

  test('nothing graded: everyone is listed without marks', () {
    final r = ClassRoster.build(room, const []);
    expect(r.map((e) => e.name), ['Omar Haddad', 'ada  LOVELACE']);
    expect(r.every((e) => e.average == null && !e.graded), isTrue);
    expect(ClassRoster.paperAverage(const []), isNull);
  });

  test('joined members merge with roster names and papers match', () {
    final exams = [
      // Scanned paper, matched by name: 3 of 4.
      _exam('e1', 'c1', const [
        Submission(
          id: 'p1',
          studentName: 'Omar  haddad',
          answers: [0, 1, 0, 0],
        ),
      ]),
      // Sat in the app, matched by account id even under another name: 2 of 4.
      _exam('e2', 'c1', [
        Submission(
          id: 'p2',
          studentName: 'A. Lovelace',
          answers: const [0, 1, 1, 0],
          online: true,
          studentId: 'u-ada',
          submittedAt: DateTime(2026, 11, 20),
        ),
      ], day: 3),
      // Another class's exam never counts here.
      _exam('e3', 'c2', const [
        Submission(id: 'p3', studentName: 'Omar Haddad', answers: [1, 0, 1, 0]),
      ]),
      // A paper from someone not in the class is not added to the roster.
      _exam('e4', 'c1', const [
        Submission(id: 'p4', studentName: 'Visitor', answers: [0, 1, 0, 1]),
      ]),
    ];
    final r = ClassRoster.build(room, exams, members: [ada]);

    expect(r.map((e) => e.name), ['Ada Lovelace', 'Omar Haddad']);
    final a = r.first;
    expect(a.member, same(ada));
    expect(a.average, 50);
    expect(a.results.single.online, isTrue);
    expect(a.results.single.date, DateTime(2026, 11, 20));

    final o = r.last;
    expect(o.member, isNull);
    expect(o.average, 75);
    expect(o.results.single.exam.id, 'e1');

    // (75 + 50 + 100) / 3 across the class's papers.
    expect(ClassRoster.paperAverage(exams, classId: 'c1'), 75);
  });

  test('a genuine 0% is a mark, not "not graded"', () {
    final r = ClassRoster.build(room, [
      _exam('e1', 'c1', const [
        Submission(id: 'p1', studentName: 'Omar Haddad', answers: [1, 0, 1, 0]),
      ]),
    ]);
    expect(r.first.graded, isTrue);
    expect(r.first.average, 0);
  });
}
