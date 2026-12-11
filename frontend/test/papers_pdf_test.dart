import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/services/papers/paper_pdf.dart';
import 'package:studybuddy/core/services/papers/question_models.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

String _textOf(List<int> bytes) {
  final doc = PdfDocument(inputBytes: bytes);
  try {
    return PdfTextExtractor(doc).extractText();
  } finally {
    doc.dispose();
  }
}

int _pages(List<int> bytes) {
  final doc = PdfDocument(inputBytes: bytes);
  try {
    return doc.pages.count;
  } finally {
    doc.dispose();
  }
}

/// `PDF_OUT=<dir>` keeps the files for a look.
void _keep(String name, List<int> bytes) {
  final dir = Platform.environment['PDF_OUT'];
  if (dir != null) File('$dir/$name.pdf').writeAsBytesSync(bytes);
}

QuestionItem _mcq(int i) => QuestionItem(
  id: 'm$i',
  type: QuestionType.mcq,
  text: 'Which gas do plants absorb in photosynthesis? (variant $i)',
  options: const ['Oxygen', 'Carbon dioxide', 'Nitrogen', 'Helium'],
  correct: 1,
  explanation: 'Plants take in CO₂ and release O₂.',
  marks: 1,
);

QuestionItem _short(int i) => QuestionItem(
  id: 's$i',
  type: QuestionType.short,
  text: 'Define osmosis in one sentence. ($i)',
  answer: 'Osmosis is the movement of water across a semi-permeable membrane.',
  marks: 2,
);

QuestionItem _long(int i) => QuestionItem(
  id: 'l$i',
  type: QuestionType.long,
  text: 'Explain how the rate of photosynthesis depends on light, CO₂ and temperature. ($i)',
  answer: List.filled(30, 'Light intensity raises the rate until another factor limits it.').join(' '),
  explanation: '1 mark per factor, 2 for the limiting-factor idea.',
  marks: 5,
);

void main() {
  setUpAll(() {
    // The real fonts from assets/fonts (the test bundle serves them).
    PaperPdf.fonts = () async => PdfFontData(
      File('assets/fonts/DejaVuSans.ttf').readAsBytesSync(),
      File('assets/fonts/DejaVuSans-Bold.ttf').readAsBytesSync(),
    );
  });

  final paper = QuestionPaper(
    id: 'p1',
    title: 'Biology Mid-term',
    subject: 'Biology',
    grade: 'Grade 9',
    chapter: 'Photosynthesis',
    schoolName: 'Riverside High School',
    durationMinutes: 90,
    instructions: QuestionPaper.defaultInstructions,
    items: [
      for (var i = 0; i < 30; i++) _mcq(i),
      for (var i = 0; i < 12; i++) _short(i),
      for (var i = 0; i < 6; i++) _long(i),
    ],
    createdAt: DateTime(2026, 12, 11),
  );

  test('question paper: header, sections, marks, no answers', () async {
    final bytes = await PaperPdf.questionPaper(paper);
    _keep('paper', bytes);
    final text = _textOf(bytes);
    expect(text, contains('Biology Mid-term'));
    expect(text, contains('RIVERSIDE HIGH SCHOOL'));
    expect(text, contains('Total marks: ${30 + 24 + 30}'));
    expect(text, contains('1 hour 30 minutes'));
    expect(text, contains('Section A'));
    expect(text, contains('Section C'));
    expect(text, contains('30 × 1 = 30 marks'));
    expect(text, contains('Carbon dioxide'));
    expect(text, contains('Name:'));
    expect(text, isNot(contains('semi-permeable')));
    expect(text, contains('Page 1 of'));
    expect(_pages(bytes), greaterThan(2));
  });

  test('answer key: answers and marking notes, a separate file', () async {
    final bytes = await PaperPdf.answerKey(paper);
    _keep('key', bytes);
    final text = _textOf(bytes);
    expect(text, contains('ANSWER KEY'));
    expect(text, contains('Quick key'));
    expect(text, contains('semi-permeable'));
    expect(text, contains('Marking: 1 mark per factor'));
    expect(text, isNot(contains('Name:')));
  });

  test('student report shows both answers and the score', () async {
    final set = QuestionSet(
      id: 's1',
      title: 'Plants chapter',
      items: [_mcq(0), _mcq(1), _short(0)],
      mode: SolveMode.manual,
      studentAnswers: const {
        'm0': StudentAnswer(choice: 1),
        'm1': StudentAnswer(choice: 0),
        's0': StudentAnswer(text: 'Water moves through a membrane.'),
      },
      evaluation: const {
        's0': AnswerMark(marks: 1.5, max: 2, feedback: 'Mention semi-permeable.'),
      },
      submittedAt: DateTime(2026, 12, 11),
      createdAt: DateTime(2026, 12, 11),
    );
    final bytes = await PaperPdf.report(set);
    _keep('report', bytes);
    final text = _textOf(bytes);
    expect(text, contains('2.5 / 4'));
    expect(text, contains('MCQs: 1 of 2 correct'));
    expect(text, contains('Your answer'));
    expect(text, contains('Water moves through a membrane.'));
    expect(text, contains('AI answer'));
    expect(text, contains('Mention semi-permeable.'));
  });

  test('file names drop characters files cannot hold', () {
    expect(PaperPdf.fileName('Unit 3: Forces / Motion', 'Answer key'),
        'Unit 3 Forces Motion - Answer key.pdf');
    expect(PaperPdf.fileName('  '), 'Questions.pdf');
  });
}
