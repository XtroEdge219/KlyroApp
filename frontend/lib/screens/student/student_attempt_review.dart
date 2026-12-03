import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/glass.dart';
import '../../core/widgets/ios_widgets.dart';
import '../../models/models.dart';
import 'student_solver_and_mcqs.dart';

String _letter(int i) => String.fromCharCode(65 + i);

String _formatDuration(int seconds) {
  if (seconds <= 0) return 'Not timed';
  final m = seconds ~/ 60;
  final s = seconds % 60;
  if (m == 0) return '${s}s';
  if (s == 0) return '$m min';
  return '$m min ${s}s';
}

Color _bandColor(int percent) {
  if (percent >= 75) return AppColors.primary;
  if (percent >= 50) return AppColors.warning;
  return AppColors.error;
}

String _verdictTitle(int percent) {
  if (percent >= 90) return 'Outstanding';
  if (percent >= 75) return 'Strong work';
  if (percent >= 50) return 'Getting there';
  return 'Keep practising';
}

String _verdictBody(int percent, int missed) {
  if (percent >= 90) {
    return 'You have this material down. Try a harder difficulty next.';
  }
  if (percent >= 75) {
    return 'Solid grasp overall. Review the $missed you missed to lock it in.';
  }
  if (percent >= 50) {
    return 'You know the basics. Go through your mistakes and retry them.';
  }
  return 'This topic needs another pass. Review the explanations, then retry the missed questions.';
}

bool _isMissed(QuizAttempt a, int i) => a.answers[i] != a.questions[i].correct;

/// Score summary shown after a practice set or test.
class AttemptResultsScreen extends StatelessWidget {
  final QuizAttempt attempt;

  /// True right after finishing a set: hides the back button because the
  /// screen replaced the question flow.
  final bool fresh;

  const AttemptResultsScreen({
    super.key,
    required this.attempt,
    this.fresh = false,
  });

  List<McqQuestion> get _missed => [
    for (var i = 0; i < attempt.questions.length; i++)
      if (_isMissed(attempt, i)) attempt.questions[i],
  ];

  List<({String topic, int right, int total})> get _topics {
    final order = <String>[];
    final right = <String, int>{};
    final total = <String, int>{};
    for (var i = 0; i < attempt.questions.length; i++) {
      final t = attempt.questions[i].topic;
      if (!total.containsKey(t)) order.add(t);
      total[t] = (total[t] ?? 0) + 1;
      if (!_isMissed(attempt, i)) right[t] = (right[t] ?? 0) + 1;
    }
    return [
      for (final t in order) (topic: t, right: right[t] ?? 0, total: total[t]!),
    ];
  }

  void _retryMissed(BuildContext context) {
    final missed = _missed;
    if (missed.isEmpty) return;
    final page = McqPracticeScreen(
      title: 'Retry: ${attempt.title}',
      questions: missed,
    );
    final nav = Navigator.of(context);
    if (nav == Navigator.of(context, rootNavigator: true)) {
      nav.pushReplacement(CupertinoPageRoute<void>(builder: (_) => page));
    } else {
      pushFullScreen(context, page);
    }
  }

  @override
  Widget build(BuildContext context) {
    final percent = attempt.percent;
    final missed = _missed;
    final skipped = attempt.answers.where((a) => a == null).length;
    final topics = _topics;

    return AppFlowPage(
      title: 'Results',
      showBackButton: !fresh,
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
            GlassSurface(
              padding: const EdgeInsets.all(AppSpacing.standard),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _ScoreRing(percent: percent, size: 104),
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
                          '${attempt.correctCount} of ${attempt.total} correct',
                          style: AppTypography.body.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (attempt.negativeMarking) ...[
                          const SizedBox(height: 2),
                          Text(
                            'Score ${_marks(attempt.score)} of ${attempt.total} '
                            '(−0.25 per wrong answer)',
                            style: AppTypography.bodySecondary,
                          ),
                        ],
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
                                _formatDuration(attempt.durationSeconds),
                                style: AppTypography.bodySecondary,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        if (skipped > 0) ...[
                          const SizedBox(height: AppSpacing.sm),
                          AppPill('$skipped skipped', tone: AppTone.warning),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              _verdictBody(percent, missed.length),
              style: AppTypography.bodySecondary,
            ),
            const SizedBox(height: AppSpacing.xl),
            const AppSectionTitle('By topic'),
            GlassSurface(
              padding: const EdgeInsets.all(AppSpacing.standard),
              child: Column(
                children: [
                  for (var i = 0; i < topics.length; i++) ...[
                    if (i > 0) const SizedBox(height: AppSpacing.standard),
                    _TopicBar(
                      topic: topics[i].topic,
                      right: topics[i].right,
                      total: topics[i].total,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            AppButton(
              label: 'Review answers',
              icon: CupertinoIcons.list_bullet,
              onPressed: () =>
                  pushPage(context, AttemptReviewScreen(attempt: attempt)),
            ),
            const SizedBox(height: AppSpacing.md),
            AppButton(
              label: missed.isEmpty
                  ? 'Nothing to retry'
                  : 'Retry missed (${missed.length})',
              icon: CupertinoIcons.arrow_counterclockwise,
              style: AppButtonStyle.tinted,
              onPressed: missed.isEmpty ? null : () => _retryMissed(context),
            ),
          ],
        ),
      ),
    );
  }
}

class _TopicBar extends StatelessWidget {
  final String topic;
  final int right;
  final int total;

  const _TopicBar({
    required this.topic,
    required this.right,
    required this.total,
  });

  @override
  Widget build(BuildContext context) {
    final pct = total == 0 ? 0 : (right * 100 / total).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                topic,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.body.copyWith(fontWeight: FontWeight.w500),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Text('$right/$total', style: AppTypography.bodySecondary),
          ],
        ),
        const SizedBox(height: 6),
        Semantics(
          label: '$topic $pct percent',
          child: AppProgressBar(
            value: total == 0 ? 0 : right / total,
            height: 8,
            color: _bandColor(pct),
          ),
        ),
      ],
    );
  }
}

class _ScoreRing extends StatelessWidget {
  final int percent;
  final double size;

  const _ScoreRing({required this.percent, required this.size});

  @override
  Widget build(BuildContext context) {
    final color = _bandColor(percent);
    return Semantics(
      label: 'Score $percent percent',
      child: SizedBox(
        width: size,
        height: size,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: percent / 100),
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeOutCubic,
          builder: (context, v, _) => CustomPaint(
            painter: _RingPainter(progress: v, color: color),
            child: Center(
              child: Text(
                '$percent%',
                style: AppTypography.title1.copyWith(color: color),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress;
  final Color color;

  _RingPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 10.0;
    final rect = Offset.zero & size;
    final arcRect = rect.deflate(stroke / 2);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = AppColors.surfaceContainer;
    canvas.drawArc(arcRect, 0, math.pi * 2, false, track);
    if (progress <= 0) return;
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawArc(
      arcRect,
      -math.pi / 2,
      math.pi * 2 * progress.clamp(0.0, 1.0),
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress || old.color != color;
}

// ───────────────────────────── Review ─────────────────────────────

enum _ReviewFilter { all, incorrect }

/// Per-question review of a finished attempt.
class AttemptReviewScreen extends StatefulWidget {
  final QuizAttempt attempt;

  const AttemptReviewScreen({super.key, required this.attempt});

  @override
  State<AttemptReviewScreen> createState() => _AttemptReviewScreenState();
}

class _AttemptReviewScreenState extends State<AttemptReviewScreen> {
  _ReviewFilter _filter = _ReviewFilter.all;
  final Set<int> _saved = {};

  void _saveCard(int index) {
    final q = widget.attempt.questions[index];
    AppScope.read(context).addFlashcard(
      q.text,
      'Answer: ${q.options[q.correct]}. ${q.explanation}',
      source: '${widget.attempt.title} · ${q.topic}',
    );
    setState(() => _saved.add(index));
    AppToast.show(context, 'Saved to your flashcards');
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.attempt;
    final indexes = [
      for (var i = 0; i < a.questions.length; i++)
        if (_filter == _ReviewFilter.all || _isMissed(a, i)) i,
    ];

    return AppPage(
      title: 'Review',
      children: [
        AppSegmented<_ReviewFilter>(
          options: const {
            _ReviewFilter.all: 'All',
            _ReviewFilter.incorrect: 'Incorrect',
          },
          value: _filter,
          onChanged: (v) => setState(() => _filter = v),
        ),
        const SizedBox(height: AppSpacing.standard),
        if (indexes.isEmpty)
          const AppEmptyState(
            icon: CupertinoIcons.checkmark_seal,
            title: 'No mistakes to review',
            message: 'Every question in this set was answered correctly.',
          )
        else
          for (final i in indexes)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: _ReviewCard(
                number: i + 1,
                question: a.questions[i],
                chosen: a.answers[i],
                saved: _saved.contains(i),
                showExplanation: !a.hideExplanations,
                onSave: () => _saveCard(i),
              ),
            ),
      ],
    );
  }
}

class _ReviewCard extends StatelessWidget {
  final int number;
  final McqQuestion question;
  final int? chosen;
  final bool saved;
  final bool showExplanation;
  final VoidCallback onSave;

  const _ReviewCard({
    required this.number,
    required this.question,
    required this.chosen,
    required this.saved,
    required this.showExplanation,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    final correct = chosen == question.correct;
    final skipped = chosen == null;
    final (label, tone) = correct
        ? ('Correct', AppTone.success)
        : skipped
        ? ('Skipped', AppTone.warning)
        : ('Incorrect', AppTone.danger);

    return GlassSurface(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Question $number', style: AppTypography.caption),
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                child: Text(
                  question.topic,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
              ),
              const Spacer(),
              AppPill(label, tone: tone),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(question.text, style: AppTypography.headline),
          const SizedBox(height: AppSpacing.md),
          _AnswerLine(
            caption: 'Your answer',
            text: skipped
                ? 'Not answered'
                : '${_letter(chosen!)}. ${question.options[chosen!]}',
            good: correct,
            neutral: skipped,
          ),
          if (!correct) ...[
            const SizedBox(height: AppSpacing.sm),
            _AnswerLine(
              caption: 'Correct answer',
              text:
                  '${_letter(question.correct)}. ${question.options[question.correct]}',
              good: true,
            ),
          ],
          if (showExplanation) ...[
            const SizedBox(height: AppSpacing.md),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: AppColors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppRadius.sm + 2),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Explanation', style: AppTypography.caption),
                  const SizedBox(height: 2),
                  Text(
                    question.explanation,
                    style: AppTypography.bodySecondary.copyWith(
                      color: AppColors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          AppButton(
            label: saved ? 'Saved as flashcard' : 'Save as flashcard',
            icon: saved
                ? CupertinoIcons.checkmark_alt
                : CupertinoIcons.rectangle_stack_badge_plus,
            style: AppButtonStyle.tinted,
            height: 44,
            onPressed: saved ? null : onSave,
          ),
        ],
      ),
    );
  }
}

class _AnswerLine extends StatelessWidget {
  final String caption;
  final String text;
  final bool good;
  final bool neutral;

  const _AnswerLine({
    required this.caption,
    required this.text,
    required this.good,
    this.neutral = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = neutral
        ? AppColors.textSecondary
        : good
        ? AppColors.primaryDark
        : AppColors.errorText;
    final icon = neutral
        ? CupertinoIcons.minus_circle
        : good
        ? CupertinoIcons.checkmark_circle_fill
        : CupertinoIcons.xmark_circle_fill;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 18, color: color),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(caption, style: AppTypography.caption),
              Text(
                text,
                style: AppTypography.body.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 7.5 → "7.5", 8.0 → "8".
String _marks(double v) => v == v.roundToDouble()
    ? v.round().toString()
    : v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
