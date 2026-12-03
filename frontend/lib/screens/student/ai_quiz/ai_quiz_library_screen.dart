import 'package:flutter/cupertino.dart';

import '../../../core/services/quiz/quiz_pipeline.dart';
import '../../../core/state/app_state.dart';
import '../../../core/widgets/ios_widgets.dart';
import '../../../models/models.dart';
import 'ai_quiz_play_screen.dart';
import 'ai_quiz_results_screen.dart';
import 'ai_quiz_widgets.dart';

/// Quizzes the user saved: take them again, review the last attempt, delete.
class AiQuizLibraryScreen extends StatelessWidget {
  const AiQuizLibraryScreen({super.key});

  Future<void> _open(BuildContext context, SavedQuiz quiz) async {
    final hasAttempt = quiz.lastAnswers != null;
    final actions = [
      'Take quiz',
      if (hasAttempt) 'Review last attempt',
      'Delete',
    ];
    final pick = await showAppActionSheet(
      context,
      title: quiz.title,
      actions: actions,
      destructive: {actions.length - 1},
    );
    if (pick == null || !context.mounted) return;
    final session = QuizSession.fromSaved(quiz);
    switch (actions[pick]) {
      case 'Take quiz':
        pushFullScreen(context, AiQuizPlayScreen(session: session));
      case 'Review last attempt':
        pushFullScreen(
          context,
          AiQuizResultsScreen(session: session, answers: quiz.lastAnswers!),
        );
      case 'Delete':
        final ok = await showAppConfirm(
          context,
          title: 'Delete this quiz?',
          message: '"${quiz.title}" will be removed from your library.',
          confirmLabel: 'Delete',
          destructive: true,
        );
        if (ok && context.mounted) {
          AppScope.read(context).deleteSavedQuiz(quiz.id);
          AppToast.show(context, 'Quiz deleted');
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final quizzes = AppScope.of(context).savedQuizzes;
    return AppPage(
      title: 'Saved quizzes',
      children: [
        if (quizzes.isEmpty)
          AppEmptyState(
            icon: CupertinoIcons.bookmark,
            title: 'No saved quizzes yet',
            message: 'Generate a quiz from a PDF or image, then tap Save quiz on the results screen.',
            actionLabel: 'Create a quiz',
            onAction: () => Navigator.of(context).pop(),
          )
        else
          AppSection(
            children: [
              for (final q in quizzes)
                AppRow(
                  leading: const AppIconBadge(icon: CupertinoIcons.sparkles),
                  title: q.title,
                  subtitle: [
                    '${q.questions.length} questions',
                    difficultyName(q.difficulty),
                    q.lastPercent == null
                        ? 'Not taken yet'
                        : 'Last ${q.lastPercent}% · Best ${q.bestPercent}%',
                  ].join(' · '),
                  subtitleLines: 2,
                  chevron: true,
                  onTap: () => _open(context, q),
                ),
            ],
          ),
      ],
    );
  }
}
