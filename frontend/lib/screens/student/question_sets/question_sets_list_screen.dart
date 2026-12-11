import 'package:flutter/cupertino.dart';

import '../../../core/services/papers/question_models.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ios_widgets.dart';
import '../ai_quiz/ai_quiz_widgets.dart' show formatQuizDate;
import 'question_set_screen.dart';

/// Every saved question set, newest first.
class QuestionSetsListScreen extends StatelessWidget {
  const QuestionSetsListScreen({super.key});

  static String _status(QuestionSet s) {
    if (s.submitted) {
      final pct = s.totalMarks == 0
          ? 0
          : (s.scoredMarks / s.totalMarks * 100).round();
      return 'Submitted · $pct%';
    }
    if (s.mode == SolveMode.manual && s.answeredCount > 0) {
      return 'In progress · ${s.answeredCount} of ${s.items.length}';
    }
    if (s.mode == SolveMode.ai) return 'Solved by AI';
    return 'Not started';
  }

  Future<void> _menu(BuildContext context, QuestionSet s) async {
    final pick = await showAppActionSheet(
      context,
      title: s.title,
      actions: const ['Open', 'Delete set'],
      destructive: const {1},
    );
    if (pick == null || !context.mounted) return;
    if (pick == 0) {
      pushPage(context, QuestionSetScreen(setId: s.id));
      return;
    }
    final ok = await showAppConfirm(
      context,
      title: 'Delete this set?',
      message: '${s.items.length} questions and any answers will be removed.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (ok && context.mounted) AppScope.read(context).deleteQuestionSet(s.id);
  }

  @override
  Widget build(BuildContext context) {
    final sets = AppScope.of(context).questionSets;
    return AppPage(
      title: 'My question sets',
      largeTitle: false,
      children: [
        if (sets.isEmpty)
          AppEmptyState(
            icon: CupertinoIcons.doc_text_search,
            title: 'No question sets yet',
            message:
                'Add a page photo or a PDF and the AI writes MCQs, short and '
                'long questions from it.',
            actionLabel: 'Make a set',
            onAction: () => Navigator.of(context).pop(),
          )
        else
          AppSection(
            footer: 'Touch and hold a set to delete it.',
            children: [
              for (final s in sets)
                GestureDetector(
                  onLongPress: () => _menu(context, s),
                  child: AppRow(
                    icon: CupertinoIcons.doc_text_fill,
                    title: s.title,
                    subtitle:
                        '${questionMixLabel(s.items)}\n'
                        '${_status(s)} · ${formatQuizDate(s.createdAt)}',
                    subtitleLines: 2,
                    chevron: true,
                    trailing: AppNavIconButton(
                      icon: CupertinoIcons.ellipsis,
                      semanticLabel: 'Options for ${s.title}',
                      onPressed: () => _menu(context, s),
                    ),
                    onTap: () =>
                        pushPage(context, QuestionSetScreen(setId: s.id)),
                  ),
                ),
            ],
          ),
        const SizedBox(height: AppSpacing.xl),
      ],
    );
  }
}
