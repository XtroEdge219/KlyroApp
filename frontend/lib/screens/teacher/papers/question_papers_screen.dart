import 'package:flutter/cupertino.dart';

import '../../../core/services/papers/question_models.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ios_widgets.dart';
import '../../student/ai_quiz/ai_quiz_widgets.dart' show formatQuizDate;
import 'answer_check_screen.dart';
import 'paper_editor_screen.dart';
import 'question_bank_screen.dart';

/// Asks for the header details of a new paper, saves it and opens the
/// paper builder.
Future<void> createPaper(BuildContext context) async {
  final state = AppScope.read(context);
  final draft = QuestionPaper(
    id: state.newId('pp'),
    title: '',
    subject: state.profile.subjects.isNotEmpty ? state.profile.subjects.first : '',
    instructions: QuestionPaper.defaultInstructions,
    createdAt: DateTime.now(),
  );
  final paper = await pushFullScreen<QuestionPaper>(
    context,
    PaperDetailsScreen(paper: draft, isNew: true),
    fullscreenDialog: true,
  );
  if (paper == null || !context.mounted) return;
  state.savePaper(paper);
  await pushPage(context, PaperEditorScreen(paperId: paper.id));
}

/// The teacher's question papers, plus the question bank and answer checking.
class QuestionPapersScreen extends StatelessWidget {
  const QuestionPapersScreen({super.key});

  static String _summary(QuestionPaper p) {
    if (p.items.isEmpty) return 'No questions yet';
    final mix = [
      for (final t in p.sections) '${ofType(p.items, t).length} ${t.shortLabel}',
    ].join(' · ');
    return '$mix · ${p.totalMarks} marks';
  }

  Future<void> _menu(BuildContext context, QuestionPaper p) async {
    final pick = await showAppActionSheet(
      context,
      title: p.title,
      actions: const ['Open', 'Check a student’s answers', 'Delete paper'],
      destructive: const {2},
    );
    if (pick == null || !context.mounted) return;
    switch (pick) {
      case 0:
        await pushPage(context, PaperEditorScreen(paperId: p.id));
      case 1:
        await pushPage(context, AnswerCheckScreen(paperId: p.id));
      default:
        final ok = await showAppConfirm(
          context,
          title: 'Delete “${p.title}”?',
          message: 'Questions saved to the bank stay there.',
          confirmLabel: 'Delete',
          destructive: true,
        );
        if (ok && context.mounted) {
          AppScope.read(context).deletePaper(p.id);
          AppToast.show(context, 'Paper deleted');
        }
    }
  }

  Future<void> _checkAnswers(BuildContext context, List<QuestionPaper> papers) async {
    final ready = [for (final p in papers) if (p.items.isNotEmpty) p];
    if (ready.isEmpty) {
      await showAppAlert(
        context,
        title: 'No papers with questions',
        message: 'Build a paper first, then check students’ answers against it.',
      );
      return;
    }
    final pick = ready.length == 1
        ? 0
        : await showAppActionSheet(
            context,
            title: 'Which paper?',
            actions: [for (final p in ready.take(12)) p.title],
          );
    if (pick == null || !context.mounted) return;
    await pushPage(context, AnswerCheckScreen(paperId: ready[pick].id));
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final papers = state.papers;
    final bank = state.bank;

    return AppPage(
      title: 'Question papers',
      trailing: AppNavIconButton(
        icon: CupertinoIcons.add,
        semanticLabel: 'New paper',
        onPressed: () => createPaper(context),
      ),
      children: [
        AppSection(
          margin: EdgeInsets.zero,
          children: [
            AppRow(
              icon: CupertinoIcons.tray_full,
              iconColor: AppColors.info,
              title: 'Question bank',
              subtitle: bank.isEmpty
                  ? 'Save questions by subject, chapter and topic'
                  : '${bank.length} saved question${bank.length == 1 ? '' : 's'}',
              chevron: true,
              onTap: () => pushPage(context, const QuestionBankScreen()),
            ),
            AppRow(
              icon: CupertinoIcons.checkmark_seal,
              iconColor: AppColors.success,
              title: 'Check answers',
              subtitle: 'AI suggests marks for written answers',
              chevron: true,
              onTap: () => _checkAnswers(context, papers),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),
        if (papers.isEmpty)
          AppEmptyState(
            icon: CupertinoIcons.doc_text,
            title: 'No question papers yet',
            message:
                'Combine MCQs, short and long questions, let AI draft them from '
                'a chapter, and download the paper and its answer key as PDFs.',
            actionLabel: 'New paper',
            onAction: () => createPaper(context),
          )
        else
          AppSection(
            header: 'Papers',
            margin: EdgeInsets.zero,
            children: [
              for (final p in papers)
                GestureDetector(
                  key: ValueKey(p.id),
                  onLongPress: () => _menu(context, p),
                  child: AppRow(
                    icon: p.status == PaperStatus.ready
                        ? CupertinoIcons.checkmark_seal_fill
                        : CupertinoIcons.doc_text,
                    iconColor: p.status == PaperStatus.ready
                        ? AppColors.primary
                        : AppColors.warning,
                    title: p.title,
                    subtitle:
                        '${p.subject.isEmpty ? '' : '${p.subject} · '}${_summary(p)}\n'
                        '${p.status == PaperStatus.ready ? 'Ready' : 'Draft'} · ${formatQuizDate(p.createdAt)}',
                    subtitleLines: 2,
                    trailing: AppNavIconButton(
                      icon: CupertinoIcons.ellipsis,
                      semanticLabel: 'Options for ${p.title}',
                      onPressed: () => _menu(context, p),
                    ),
                    onTap: () => pushPage(context, PaperEditorScreen(paperId: p.id)),
                  ),
                ),
            ],
          ),
        const SizedBox(height: AppSpacing.xl),
      ],
    );
  }
}
