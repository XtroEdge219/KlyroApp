import '../../../models/models.dart';
import 'mcq_generation.dart';
import 'quiz_errors.dart';
import 'quiz_source_file.dart';
import 'text_extraction.dart';

enum QuizStage { reading, extracting, generating, finalizing }

typedef QuizProgress = void Function(QuizStage stage, String detail);

/// Result of a full run: the quiz plus the text it came from, kept so the
/// quiz can be regenerated without uploading the files again.
class QuizBuild {
  final GeneratedQuiz quiz;
  final String sourceText;
  final List<String> sourceNames;

  /// Pages read from PDFs plus the number of images.
  final int pagesRead;
  final bool usedOcr;

  const QuizBuild({
    required this.quiz,
    required this.sourceText,
    required this.sourceNames,
    required this.pagesRead,
    required this.usedOcr,
  });
}

/// Upload → text (PDF parsing / OCR) → AI questions.
class QuizPipeline {
  final DocumentTextExtractor extractor;
  final McqGenerator generator;

  /// Below this the material is too thin to build a quiz from.
  static const int minChars = 120;

  /// How much source text is kept for regenerating and saving.
  static const int storedTextChars = 60000;

  QuizPipeline({required this.extractor, required this.generator});

  static String labelFor(List<String> names) {
    if (names.isEmpty) return 'Quiz';
    final base = names.first
        .replaceAll(RegExp(r'\.[A-Za-z0-9]{2,5}$'), '')
        .trim();
    final label = base.isEmpty ? 'Quiz' : base;
    return names.length == 1 ? label : '$label + ${names.length - 1} more';
  }

  Future<QuizBuild> run(
    List<QuizSourceFile> files, {
    required int count,
    required int difficulty,
    int maxContextChars = TextBudget.maxChars,
    bool parallelExtraction = false,
    QuizProgress? onProgress,
    QuizCancelToken? cancel,
  }) async {
    if (files.isEmpty) {
      throw const QuizException(
        QuizErrorKind.invalidFile,
        'Choose at least one PDF or image first.',
      );
    }
    void report(QuizStage s, String d) => onProgress?.call(s, d);

    report(
      QuizStage.reading,
      'Checking ${files.length == 1 ? files.first.name : '${files.length} files'}',
    );
    cancel?.throwIfCancelled();

    String describe(QuizSourceFile f) => f.kind == QuizFileKind.pdf
        ? 'Reading text from ${f.name}'
        : 'Running OCR on ${f.name}';

    final sources = <ExtractedSource>[];
    if (parallelExtraction && files.length > 1) {
      // Priority processing: every file is read at the same time.
      report(QuizStage.extracting, 'Reading ${files.length} files at once');
      sources.addAll(await Future.wait(files.map(extractor.extract)));
      cancel?.throwIfCancelled();
    } else {
      for (final f in files) {
        report(QuizStage.extracting, describe(f));
        sources.add(await extractor.extract(f));
        cancel?.throwIfCancelled();
      }
    }

    final text = sources.map((s) => s.text).join('\n\n');
    if (text.trim().length < minChars) {
      throw const QuizException(
        QuizErrorKind.noText,
        'There is not enough text in the upload to build a quiz. Add more pages or a clearer file.',
      );
    }
    final names = [for (final f in files) f.name];
    final label = labelFor(names);

    report(
      QuizStage.generating,
      'Writing $count ${difficultyLabel(difficulty).toLowerCase()} questions',
    );
    final quiz = await generator.generate(
      QuizRequest(
        text: text,
        count: count,
        difficulty: difficulty,
        sourceLabel: label,
        maxChars: maxContextChars,
      ),
    );
    cancel?.throwIfCancelled();

    report(QuizStage.finalizing, 'Checking answers');
    return QuizBuild(
      quiz: quiz,
      sourceText: TextBudget.fit(text, maxChars: QuizPipeline.storedTextChars),
      sourceNames: names,
      pagesRead: sources.fold(0, (n, s) => n + s.pages),
      usedOcr: sources.any((s) => s.usedOcr),
    );
  }

  /// New questions from text that was already extracted.
  Future<QuizBuild> regenerate({
    required String sourceText,
    required List<String> sourceNames,
    required int count,
    required int difficulty,
    int maxContextChars = TextBudget.maxChars,
    QuizProgress? onProgress,
    QuizCancelToken? cancel,
  }) async {
    onProgress?.call(
      QuizStage.generating,
      'Writing $count new ${difficultyLabel(difficulty).toLowerCase()} questions',
    );
    cancel?.throwIfCancelled();
    final quiz = await generator.generate(
      QuizRequest(
        text: sourceText,
        count: count,
        difficulty: difficulty,
        sourceLabel: labelFor(sourceNames),
        maxChars: maxContextChars,
      ),
    );
    cancel?.throwIfCancelled();
    onProgress?.call(QuizStage.finalizing, 'Checking answers');
    return QuizBuild(
      quiz: quiz,
      sourceText: sourceText,
      sourceNames: sourceNames,
      pagesRead: 0,
      usedOcr: false,
    );
  }
}

/// What the quiz screens pass around once questions exist.
class QuizSession {
  final String title;
  final List<McqQuestion> questions;
  final int difficulty;
  final List<String> sourceNames;
  final String sourceText;
  final bool usedAi;
  final String? notice;

  /// Set when this session was opened from (or has been saved as) a saved quiz.
  final String? savedId;

  const QuizSession({
    required this.title,
    required this.questions,
    required this.difficulty,
    required this.sourceNames,
    required this.sourceText,
    required this.usedAi,
    this.notice,
    this.savedId,
  });

  factory QuizSession.fromBuild(QuizBuild b, int difficulty) => QuizSession(
    title: b.quiz.title,
    questions: b.quiz.questions,
    difficulty: difficulty,
    sourceNames: b.sourceNames,
    sourceText: b.sourceText,
    usedAi: b.quiz.usedAi,
    notice: b.quiz.notice,
  );

  factory QuizSession.fromSaved(SavedQuiz q) => QuizSession(
    title: q.title,
    questions: q.questions,
    difficulty: q.difficulty,
    sourceNames: q.sourceNames,
    sourceText: q.sourceText,
    usedAi: true,
    savedId: q.id,
  );

  QuizSession withSavedId(String id) => QuizSession(
    title: title,
    questions: questions,
    difficulty: difficulty,
    sourceNames: sourceNames,
    sourceText: sourceText,
    usedAi: usedAi,
    notice: notice,
    savedId: id,
  );
}
