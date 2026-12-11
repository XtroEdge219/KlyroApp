import 'dart:typed_data';

import 'package:flutter/cupertino.dart';

import '../../../core/services/papers/paper_pdf.dart';
import '../../../core/services/papers/question_ai.dart';
import '../../../core/services/papers/question_models.dart';
import '../../../core/services/quiz/quiz_errors.dart';
import '../../../core/services/quiz/quiz_services.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ios_widgets.dart';
import '../../shared/question_widgets.dart';
import '../ai_quiz/ai_quiz_widgets.dart' show QuizGlassCard, formatQuizDate;
import 'question_set_results_screen.dart';
import 'question_set_solve_screen.dart';

/// A generated set: every question by type, "Solve with AI" (answers appear
/// under each question), "Solve manually" (the student answers, then sees
/// their answers next to the AI's) and PDF downloads.
class QuestionSetScreen extends StatefulWidget {
  final String setId;

  /// Shown once on arrival (parts the AI skipped, plan cut-offs…).
  final String? notice;

  const QuestionSetScreen({super.key, required this.setId, this.notice});

  @override
  State<QuestionSetScreen> createState() => _QuestionSetScreenState();
}

class _QuestionSetScreenState extends State<QuestionSetScreen> {
  QuestionType? _filter;
  late String? _notice = widget.notice;
  QuizCancelToken? _solving;
  int _solved = 0;
  int _toSolve = 0;
  bool _exporting = false;

  @override
  void dispose() {
    _solving?.cancel();
    super.dispose();
  }

  Future<void> _solveWithAi(QuestionSet set) async {
    final services = QuizServicesScope.read(context);
    final state = AppScope.read(context);
    final client = services.buildAiClient();
    if (client == null) {
      await showAppAlert(
        context,
        title: 'AI isn’t available',
        message: 'Sign in to a StudyBuddy account to have the AI answer questions.',
      );
      return;
    }
    if (set.mode == SolveMode.manual && !set.submitted && set.answeredCount > 0) {
      final go = await showAppConfirm(
        context,
        title: 'Show the AI’s answers?',
        message:
            'You have answered ${set.answeredCount} questions. Your answers '
            'are kept, but you will see the correct answers before you finish.',
        confirmLabel: 'Show answers',
      );
      if (!go || !mounted) return;
    }
    final token = _solving = QuizCancelToken();
    setState(() {
      _solved = 0;
      _toSolve = set.items.where((q) => !q.hasAnswer).length;
    });
    try {
      final items = set.fullySolved
          ? set.items
          : await QuestionSolver(client).solve(
              set.items,
              sourceText: set.sourceText,
              subject: set.subject,
              concurrency: state.subscription.limits.priorityAi ? 4 : 2,
              cancel: token,
              onProgress: (done, total) {
                if (mounted && !token.isCancelled) {
                  setState(() {
                    _solved = done;
                    _toSolve = total;
                  });
                }
              },
            );
      if (!mounted || token.isCancelled) return;
      final latest = state.questionSetById(set.id) ?? set;
      state.saveQuestionSet(
        latest.copyWith(
          items: items,
          mode: latest.submitted ? SolveMode.manual : SolveMode.ai,
        ),
      );
      final missing = items.where((q) => !q.hasAnswer).length;
      if (missing > 0) {
        setState(
          () => _notice =
              '$missing question${missing == 1 ? ' was' : 's were'} not answered. '
              'Tap “Answer the rest” to try again.',
        );
      }
    } on QuizException catch (e) {
      if (!mounted || e.kind == QuizErrorKind.cancelled) return;
      await showAppAlert(context, title: 'Could not solve', message: e.message);
    } finally {
      if (mounted && identical(_solving, token)) setState(() => _solving = null);
    }
  }

  Future<void> _solveManually(QuestionSet set) async {
    final state = AppScope.read(context);
    var current = set;
    if (set.submitted) {
      final again = await showAppConfirm(
        context,
        title: 'Start again?',
        message: 'Your previous answers and marks will be cleared.',
        confirmLabel: 'Start again',
      );
      if (!again || !mounted) return;
      current = state.saveQuestionSet(
        set.copyWith(
          studentAnswers: const {},
          evaluation: const {},
          mode: SolveMode.manual,
          clearSubmitted: true,
        ),
      );
    } else if (set.mode != SolveMode.manual) {
      current = state.saveQuestionSet(set.copyWith(mode: SolveMode.manual));
    }
    if (!mounted) return;
    await pushFullScreen(context, QuestionSetSolveScreen(setId: current.id));
  }

  Future<void> _download(QuestionSet set) async {
    if (_exporting) return;
    final options = <(String, Future<Uint8List> Function(), String)>[
      ('Questions only', () => PaperPdf.questionSet(set, answers: false), ''),
      if (set.fullySolved)
        (
          'Questions with answers',
          () => PaperPdf.questionSet(set),
          'Answers',
        ),
      if (set.submitted)
        ('My answers and marks', () => PaperPdf.report(set), 'My results'),
    ];
    final pick = await showAppActionSheet(
      context,
      title: 'Download PDF',
      message: set.fullySolved
          ? null
          : 'Solve with AI to add the answers to the PDF.',
      actions: [for (final o in options) o.$1],
    );
    if (pick == null || !mounted) return;
    final (_, build, suffix) = options[pick];
    setState(() => _exporting = true);
    await exportPdf(
      context,
      build: build,
      fileName: PaperPdf.fileName(set.title, suffix),
    );
    if (mounted) setState(() => _exporting = false);
  }

  Future<void> _more(QuestionSet set) async {
    final pick = await showAppActionSheet(
      context,
      actions: const ['Rename', 'Delete set'],
      destructive: const {1},
    );
    if (!mounted || pick == null) return;
    final state = AppScope.read(context);
    if (pick == 0) {
      final name = await showTextPrompt(
        context,
        title: 'Rename set',
        initial: set.title,
      );
      if (name != null) state.saveQuestionSet(set.copyWith(title: name));
    } else {
      final ok = await showAppConfirm(
        context,
        title: 'Delete this set?',
        message: '${set.items.length} questions and any answers will be removed.',
        confirmLabel: 'Delete',
        destructive: true,
      );
      if (!ok || !mounted) return;
      _solving?.cancel();
      state.deleteQuestionSet(set.id);
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final set = state.questionSetById(widget.setId);
    if (set == null) {
      return const AppPage(
        title: 'Question set',
        children: [
          AppEmptyState(
            icon: CupertinoIcons.trash,
            title: 'This set was deleted',
            message: 'Go back to your question sets.',
          ),
        ],
      );
    }
    final reveal = set.mode == SolveMode.ai || set.submitted;
    final items = _filter == null ? set.items : ofType(set.items, _filter!);
    final number = {for (var i = 0; i < set.items.length; i++) set.items[i].id: i + 1};

    return AppPage(
      title: 'Question set',
      largeTitle: false,
      trailing: AppNavIconButton(
        icon: CupertinoIcons.ellipsis_circle,
        semanticLabel: 'More',
        onPressed: () => _more(set),
      ),
      bottom: AppButton(
        label: _exporting ? 'Preparing PDF…' : 'Download PDF',
        icon: CupertinoIcons.arrow_down_doc_fill,
        style: AppButtonStyle.tinted,
        loading: _exporting,
        onPressed: _exporting ? null : () => _download(set),
      ),
      children: [
        _Header(set: set),
        if (_notice != null) ...[
          const SizedBox(height: AppSpacing.md),
          AnswerPanel(
            label: 'Note',
            text: _notice!,
            icon: CupertinoIcons.info_circle_fill,
            tone: AppTone.warning,
            trailing: CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(28, 28),
              onPressed: () => setState(() => _notice = null),
              child: Icon(
                CupertinoIcons.xmark,
                size: 14,
                color: AppColors.amberBadgeText,
                semanticLabel: 'Dismiss',
              ),
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.standard),
        _actions(set),
        const SizedBox(height: AppSpacing.xl),
        QuestionTypeFilter(
          items: set.items,
          value: _filter,
          onChanged: (t) => setState(() => _filter = t),
        ),
        const SizedBox(height: AppSpacing.md),
        if (!reveal)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: Text(
              'Answers are hidden until you solve the set.',
              style: AppTypography.caption,
            ),
          ),
        for (final q in items)
          QuestionView(
            number: number[q.id] ?? 0,
            q: q,
            reveal: reveal,
            children: [
              if (reveal && !q.isMcq)
                AnswerPanel(
                  label: 'AI answer',
                  text: q.answer.isEmpty ? 'Not answered yet.' : q.answer,
                ),
              if (reveal && q.explanation.isNotEmpty)
                AnswerPanel(
                  label: q.isMcq ? 'Why' : 'Marking points',
                  text: q.explanation,
                  icon: CupertinoIcons.lightbulb,
                  tone: AppTone.neutral,
                ),
            ],
          ),
      ],
    );
  }

  Widget _actions(QuestionSet set) {
    if (_solving != null) {
      return QuizGlassCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                _toSolve == 0
                    ? 'Solving with AI…'
                    : 'Solving with AI… $_solved of $_toSolve answered',
                style: AppTypography.headline,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            AppProgressBar(value: _toSolve == 0 ? 0 : _solved / _toSolve),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'MCQ answers are already known; short and long answers are '
              'written from your material.',
              style: AppTypography.caption,
            ),
            const SizedBox(height: AppSpacing.sm),
            AppButton(
              label: 'Stop',
              style: AppButtonStyle.plain,
              height: 40,
              onPressed: () {
                _solving?.cancel();
                setState(() => _solving = null);
              },
            ),
          ],
        ),
      );
    }

    if (set.submitted) {
      final pct = set.totalMarks == 0
          ? 0
          : (set.scoredMarks / set.totalMarks * 100).round();
      return Column(
        children: [
          AppButton(
            label: 'See my results · $pct%',
            icon: CupertinoIcons.chart_bar_alt_fill,
            onPressed: () =>
                pushPage(context, QuestionSetResultsScreen(setId: set.id)),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: 'Solve again',
                  icon: CupertinoIcons.arrow_counterclockwise,
                  style: AppButtonStyle.outline,
                  onPressed: () => _solveManually(set),
                ),
              ),
              if (!set.fullySolved) ...[
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: AppButton(
                    label: 'Answer the rest',
                    icon: CupertinoIcons.sparkles,
                    style: AppButtonStyle.outline,
                    onPressed: () => _solveWithAi(set),
                  ),
                ),
              ],
            ],
          ),
        ],
      );
    }

    final inProgress = set.mode == SolveMode.manual && set.answeredCount > 0;
    final aiDone = set.mode == SolveMode.ai && set.fullySolved;
    return Row(
      children: [
        Expanded(
          child: _ModeButton(
            icon: CupertinoIcons.pencil_outline,
            title: inProgress ? 'Continue' : 'Solve manually',
            subtitle: inProgress
                ? '${set.answeredCount} of ${set.items.length} answered'
                : 'Answer, submit, compare',
            primary: true,
            onTap: () => _solveManually(set),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: _ModeButton(
            icon: CupertinoIcons.sparkles,
            title: aiDone
                ? 'Solved by AI'
                : set.mode == SolveMode.ai
                ? 'Answer the rest'
                : 'Solve with AI',
            subtitle: aiDone ? 'Answers shown below' : 'See every answer',
            onTap: aiDone ? null : () => _solveWithAi(set),
          ),
        ),
      ],
    );
  }
}

class _ModeButton extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool primary;
  final VoidCallback? onTap;

  const _ModeButton({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.primary = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = primary ? CupertinoColors.white : AppColors.primaryDark;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: '$title. $subtitle',
      excludeSemantics: true,
      child: AppTap(
        onTap: onTap,
        child: Opacity(
          opacity: onTap == null ? 0.6 : 1,
          child: Container(
            constraints: const BoxConstraints(minHeight: 96),
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: primary
                  ? AppColors.primary
                  : AppColors.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppRadius.card),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Icon(icon, color: fg, size: 22),
                const SizedBox(height: AppSpacing.md),
                Text(
                  title,
                  style: AppTypography.headline.copyWith(color: fg),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption.copyWith(
                    color: primary
                        ? CupertinoColors.white.withValues(alpha: 0.85)
                        : AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final QuestionSet set;
  const _Header({required this.set});

  @override
  Widget build(BuildContext context) {
    final meta = [
      if (set.subject.isNotEmpty) set.subject,
      formatQuizDate(set.createdAt),
      if (set.sourceNames.isNotEmpty)
        set.sourceNames.length == 1
            ? set.sourceNames.first
            : '${set.sourceNames.length} files',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(set.title, style: AppTypography.title2),
        const SizedBox(height: AppSpacing.xs),
        Text(meta, style: AppTypography.bodySecondary),
        const SizedBox(height: AppSpacing.standard),
        Row(
          children: [
            CountTile(value: '${set.mcqs.length}', label: 'MCQs'),
            const SizedBox(width: AppSpacing.sm),
            CountTile(value: '${set.shorts.length}', label: 'Short'),
            const SizedBox(width: AppSpacing.sm),
            CountTile(value: '${set.longs.length}', label: 'Long'),
            const SizedBox(width: AppSpacing.sm),
            CountTile(
              value: '${set.totalMarks}',
              label: 'Marks',
              color: AppColors.primary,
            ),
          ],
        ),
      ],
    );
  }
}
