import '../../../models/models.dart';
import '../../data/subject_catalog.dart';
import '../api/api_client.dart';
import '../quiz/quiz_errors.dart';
import '../quiz/quiz_pipeline.dart';
import '../quiz/quiz_services.dart';
import '../study_ai.dart';
import '../subscription/subscription_backend.dart';
import '../subscription/subscription_controller.dart';

/// The practice quiz made right after material is added ("Auto generate ›
/// Practice Quiz"). [session] is set when the questions were written from the
/// material itself (AI or the offline generator); bank questions have none.
class AutoPracticeQuiz {
  final List<McqQuestion> questions;
  final QuizSession? session;
  final bool usedAi;

  /// Something worth telling the student (AI unavailable, plan limit…).
  final String? notice;

  const AutoPracticeQuiz({
    required this.questions,
    this.session,
    this.usedAi = false,
    this.notice,
  });

  /// Questions per auto quiz (capped by the plan).
  static const questionCount = 5;
  static const difficulty = 2;

  /// Builds a quiz for [doc]: AI from its text when available, else the
  /// offline generator, else the subject's question bank. Throws
  /// [AutoPracticeQuizException] when nothing could be made.
  static Future<AutoPracticeQuiz> build({
    required LibraryDoc doc,
    required QuizServices services,
    required SubscriptionController subscription,
    int? scanBytes,
  }) async {
    final text = doc.content.trim();
    final count = questionCount.clamp(1, subscription.limits.maxQuestionsPerQuiz);
    String? notice;
    // AI is switched off for the account: asking again can never help.
    var aiBlocked = false;

    Future<QuizBuild> run({required bool offline}) => services
        .buildPipeline(offline: offline)
        .regenerate(
          sourceText: text,
          sourceNames: [doc.title],
          count: count,
          difficulty: difficulty,
          maxContextChars: subscription.limits.maxContextChars,
        );

    if (text.length >= QuizPipeline.minChars) {
      if (services.aiReady) {
        GenerationTicket? ticket;
        try {
          // Counts against the plan like any other AI quiz.
          ticket = await subscription.reserveGeneration(
            questionCount: count,
            difficulty: difficulty,
            files: [
              UploadSpec(isPdf: doc.kind == DocKind.pdf, bytes: scanBytes ?? 0),
            ],
          );
          final build = await run(offline: false);
          if (build.quiz.questions.isNotEmpty) {
            return AutoPracticeQuiz(
              questions: build.quiz.questions,
              session: QuizSession.fromBuild(build, difficulty),
              usedAi: build.quiz.usedAi,
              notice: build.quiz.notice,
            );
          }
          notice = 'The AI found no questions in this material.';
        } on PlanLimitException catch (e) {
          notice = e.message;
        } on ApiException catch (e) {
          notice = e.network
              ? 'Couldn’t reach StudyBuddy for AI questions.'
              : e.message;
        } on QuizException catch (e) {
          notice = e.message;
          aiBlocked = e.kind == QuizErrorKind.aiBlocked;
        } catch (_) {
          notice = 'AI questions could not be written right now.';
        }
        // A generation that produced nothing does not count.
        final t = ticket;
        if (t != null) {
          try {
            await subscription.releaseGeneration(t);
          } catch (_) {}
        }
      }
      try {
        final build = await run(offline: true);
        if (build.quiz.questions.isNotEmpty) {
          return AutoPracticeQuiz(
            questions: build.quiz.questions,
            session: QuizSession.fromBuild(build, difficulty),
            notice: notice == null
                ? null
                : '$notice These questions were made offline from your text.',
          );
        }
      } on QuizException catch (e) {
        notice ??= e.message;
      } catch (_) {}
    }

    if (SubjectCatalog.hasBank(doc.subject)) {
      final bank = StudyAi.questionsFor(
        subject: doc.subject,
        topics: doc.topics,
        count: count,
      );
      if (bank.isNotEmpty) {
        return AutoPracticeQuiz(
          questions: bank,
          notice: notice == null
              ? null
              : '$notice These are ${doc.subject} questions from the question bank.',
        );
      }
    }

    throw AutoPracticeQuizException(
      text.length < QuizPipeline.minChars
          ? 'There isn’t enough text in this material to write questions '
                'from. Add notes with a few full sentences and try again.'
          : (notice ?? 'Questions could not be written from this material.'),
      retryable: text.length >= QuizPipeline.minChars && !aiBlocked,
    );
  }
}

class AutoPracticeQuizException implements Exception {
  final String message;

  /// Trying again may help (network, AI hiccup); false for too little text.
  final bool retryable;
  const AutoPracticeQuizException(this.message, {this.retryable = true});

  @override
  String toString() => message;
}
