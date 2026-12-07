import 'package:flutter/cupertino.dart';

import '../../../core/services/quiz/quiz_pipeline.dart';
import '../../../core/services/subscription/plan_catalog.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ios_widgets.dart';
import '../../../models/models.dart';
import '../../shared/subscription_screens.dart';
import 'ai_quiz_generating_screen.dart';
import 'ai_quiz_play_screen.dart';
import 'ai_quiz_widgets.dart';

String _verdictTitle(int percent) {
  if (percent >= 90) return 'Outstanding';
  if (percent >= 75) return 'Strong work';
  if (percent >= 50) return 'Getting there';
  return 'Keep practising';
}

String _verdictBody(int percent, int missed) {
  if (percent >= 90)
    return 'You have this material down. Try a harder difficulty next.';
  if (percent >= 75) {
    return 'Solid grasp overall. Read the explanations for the $missed you missed.';
  }
  if (percent >= 50) {
    return 'You know the basics. Go through your mistakes, then retake the quiz.';
  }
  return 'This material needs another pass. Review the explanations, then retake the quiz.';
}

enum _Filter { all, incorrect }

/// Score, per-question review with explanations, and what to do next:
/// save, retake or generate new questions from the same material.
class AiQuizResultsScreen extends StatefulWidget {
  final QuizSession session;
  final List<int?> answers;
  final int durationSeconds;

  /// True right after submitting: the quiz screen was replaced by this one.
  final bool fresh;

  const AiQuizResultsScreen({
    super.key,
    required this.session,
    required this.answers,
    this.durationSeconds = 0,
    this.fresh = false,
  });

  @override
  State<AiQuizResultsScreen> createState() => _AiQuizResultsScreenState();
}

class _AiQuizResultsScreenState extends State<AiQuizResultsScreen> {
  late QuizSession _session = widget.session;
  _Filter _filter = _Filter.all;

  List<McqQuestion> get _qs => _session.questions;
  bool _correct(int i) => widget.answers[i] == _qs[i].correct;
  bool get _saved => _session.savedId != null;

  int get _correctCount => [
    for (var i = 0; i < _qs.length; i++)
      if (_correct(i)) i,
  ].length;
  int get _skipped => widget.answers.where((a) => a == null).length;
  int get _wrong => _qs.length - _correctCount - _skipped;
  int get _percent =>
      _qs.isEmpty ? 0 : (_correctCount * 100 / _qs.length).round();

  void _save() {
    if (_saved) return;
    final state = AppScope.read(context);
    if (!state.canSaveMoreQuizzes) {
      final max = state.subscription.limits.maxSavedQuizzes;
      showUpgradePrompt(
        context,
        title: 'Your library is full',
        message:
            'Your ${state.subscription.info.planLabel} plan keeps up to '
            '$max saved quizzes. Delete one, or move to a bigger plan.',
      );
      return;
    }
    final quiz = SavedQuiz(
      id: state.newId('qz'),
      title: _session.title,
      createdAt: DateTime.now(),
      difficulty: _session.difficulty,
      sourceNames: _session.sourceNames,
      questions: _qs,
      sourceText: _session.sourceText,
    ).withAttempt(widget.answers);
    state.saveQuiz(quiz);
    setState(() => _session = _session.withSavedId(quiz.id));
    AppToast.show(context, 'Quiz saved to your library');
  }

  void _retake() {
    Navigator.of(context).pushReplacement(
      CupertinoPageRoute<void>(
        builder: (_) => AiQuizPlayScreen(session: _session),
      ),
    );
  }

  Future<void> _regenerate() async {
    if (!AppScope.read(context).subscription.allowsRegenerate) {
      final plans = paidPlansWhere((l) => l.canRegenerate);
      await showUpgradePrompt(
        context,
        title: 'New questions are on ${planNames(plans.take(1).toList())}',
        message:
            'Writing fresh questions from the same material is part of '
            '${planNames(plans)}.',
      );
      return;
    }
    final labels = [
      for (var d = 1; d <= 3; d++)
        d == _session.difficulty
            ? '${difficultyName(d)} (current)'
            : difficultyName(d),
    ];
    final pick = await showAppActionSheet(
      context,
      title: 'New questions',
      message: 'Write ${_qs.length} fresh questions from the same material.',
      actions: labels,
    );
    if (pick == null || !mounted) return;
    Navigator.of(context).pushReplacement(
      CupertinoPageRoute<void>(
        builder: (_) => AiQuizGeneratingScreen(
          job: QuizJob.regenerate(
            sourceText: _session.sourceText,
            sourceNames: _session.sourceNames,
            count: _qs.length,
            difficulty: pick + 1,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final percent = _percent;
    final shown = [
      for (var i = 0; i < _qs.length; i++)
        if (_filter == _Filter.all || !_correct(i)) i,
    ];
    final canRegenerate = _session.sourceText.trim().isNotEmpty;

    return AppFlowPage(
      title: 'Results',
      showBackButton: !widget.fresh,
      bottom: AppButton(
        label: 'Done',
        onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
      ),
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.standard,
          AppSpacing.standard,
          AppSpacing.standard,
          AppSpacing.xl,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            QuizGlassCard(
              child: Row(
                children: [
                  QuizScoreRing(percent: percent),
                  const SizedBox(width: AppSpacing.standard),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _verdictTitle(percent),
                          style: AppTypography.title3,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$_correctCount of ${_qs.length} correct',
                          key: const ValueKey('score-summary'),
                          style: AppTypography.body.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Row(
                          children: [
                            Icon(
                              CupertinoIcons.clock,
                              size: 14,
                              color: AppColors.textSecondary,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                formatQuizDuration(widget.durationSeconds),
                                style: AppTypography.bodySecondary,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                AppPill(
                  '$_correctCount correct',
                  tone: AppTone.success,
                  icon: CupertinoIcons.checkmark,
                ),
                AppPill(
                  '$_wrong incorrect',
                  tone: _wrong > 0 ? AppTone.danger : AppTone.neutral,
                  icon: CupertinoIcons.xmark,
                ),
                if (_skipped > 0)
                  AppPill('$_skipped unanswered', tone: AppTone.warning),
                AppPill(difficultyName(_session.difficulty)),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              _verdictBody(percent, _wrong + _skipped),
              style: AppTypography.bodySecondary,
            ),
            const SizedBox(height: AppSpacing.xl),
            Row(
              children: [
                Expanded(
                  child: AppButton(
                    label: _saved ? 'Saved' : 'Save quiz',
                    icon: _saved
                        ? CupertinoIcons.checkmark_alt
                        : CupertinoIcons.bookmark,
                    style: _saved
                        ? AppButtonStyle.tinted
                        : AppButtonStyle.filled,
                    onPressed: _saved ? null : _save,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: AppButton(
                    label: 'Retake',
                    icon: CupertinoIcons.arrow_counterclockwise,
                    style: AppButtonStyle.outline,
                    onPressed: _retake,
                  ),
                ),
              ],
            ),
            if (canRegenerate) ...[
              const SizedBox(height: AppSpacing.md),
              AppButton(
                label: 'Generate new questions',
                icon: AppScope.of(context).subscription.allowsRegenerate
                    ? CupertinoIcons.sparkles
                    : CupertinoIcons.lock_fill,
                style: AppButtonStyle.tinted,
                onPressed: _regenerate,
              ),
            ],
            const SizedBox(height: AppSpacing.xl),
            const AppSectionTitle('Review'),
            AppSegmented<_Filter>(
              options: {
                _Filter.all: 'All (${_qs.length})',
                _Filter.incorrect: 'Incorrect (${_wrong + _skipped})',
              },
              value: _filter,
              onChanged: (v) => setState(() => _filter = v),
            ),
            const SizedBox(height: AppSpacing.md),
            if (shown.isEmpty)
              QuizGlassCard(
                child: Row(
                  children: [
                    const Icon(
                      CupertinoIcons.checkmark_seal_fill,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Text(
                        'Every answer was correct. Nothing to review.',
                        style: AppTypography.body,
                      ),
                    ),
                  ],
                ),
              )
            else
              for (final i in shown) ...[
                _ReviewCard(
                  number: i + 1,
                  question: _qs[i],
                  chosen: widget.answers[i],
                ),
                const SizedBox(height: AppSpacing.md),
              ],
          ],
        ),
      ),
    );
  }
}

class _ReviewCard extends StatelessWidget {
  final int number;
  final McqQuestion question;
  final int? chosen;

  const _ReviewCard({
    required this.number,
    required this.question,
    required this.chosen,
  });

  @override
  Widget build(BuildContext context) {
    final q = question;
    final right = chosen == q.correct;
    final skipped = chosen == null;
    final (label, tone, icon) = right
        ? ('Correct', AppTone.success, CupertinoIcons.checkmark_circle_fill)
        : skipped
        ? ('Not answered', AppTone.warning, CupertinoIcons.minus_circle_fill)
        : ('Incorrect', AppTone.danger, CupertinoIcons.xmark_circle_fill);

    return QuizGlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              Text('Question $number', style: AppTypography.caption),
              AppPill(label, tone: tone, icon: icon),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(q.text, style: AppTypography.headline),
          const SizedBox(height: AppSpacing.md),
          for (var i = 0; i < q.options.length; i++) ...[
            QuizOptionTile(
              index: i,
              text: q.options[i],
              visual: i == q.correct
                  ? OptionVisual.correct
                  : i == chosen
                  ? OptionVisual.wrong
                  : OptionVisual.dimmed,
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          const SizedBox(height: AppSpacing.xs),
          Text('Correct answer', style: AppTypography.caption),
          const SizedBox(height: 2),
          Text(
            '${optionLetter(q.correct)}. ${q.options[q.correct]}',
            style: AppTypography.body.copyWith(
              fontWeight: FontWeight.w600,
              color: AppColors.primaryDark,
            ),
          ),
          if (q.explanation.trim().isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: AppColors.softMint,
                borderRadius: BorderRadius.circular(AppRadius.button),
                border: Border.all(color: AppColors.citationBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Explanation', style: AppTypography.caption),
                  const SizedBox(height: 2),
                  Text(q.explanation, style: AppTypography.body),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
