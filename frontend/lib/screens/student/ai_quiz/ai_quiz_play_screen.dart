import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../../core/services/quiz/quiz_hint.dart';
import '../../../core/services/quiz/quiz_pipeline.dart';
import '../../../core/services/quiz/quiz_services.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_loader.dart';
import '../../../core/widgets/ios_widgets.dart';
import '../../../models/models.dart';
import 'ai_quiz_results_screen.dart';
import 'ai_quiz_widgets.dart';

/// Answer every question at your own pace, change your mind, then submit.
class AiQuizPlayScreen extends StatefulWidget {
  final QuizSession session;
  const AiQuizPlayScreen({super.key, required this.session});

  @override
  State<AiQuizPlayScreen> createState() => _AiQuizPlayScreenState();
}

class _AiQuizPlayScreenState extends State<AiQuizPlayScreen> {
  late final List<int?> _answers = List<int?>.filled(
    widget.session.questions.length,
    null,
  );
  final Stopwatch _clock = Stopwatch()..start();
  final ScrollController _dots = ScrollController();
  int _index = 0;
  bool _submitted = false;

  /// Questions bookmarked to look at again before submitting.
  final Set<int> _marked = {};

  /// Hints already shown, by question index; [_hintLoading] is being fetched.
  final Map<int, QuizHint> _hints = {};
  int? _hintLoading;

  List<McqQuestion> get _qs => widget.session.questions;
  int get _answered => _answers.where((a) => a != null).length;
  bool get _isLast => _index == _qs.length - 1;

  @override
  void dispose() {
    _clock.stop();
    _dots.dispose();
    super.dispose();
  }

  Future<void> _confirmExit() async {
    if (_submitted) return;
    if (_answered == 0) {
      Navigator.of(context).pop();
      return;
    }
    final leave = await showAppConfirm(
      context,
      title: 'Leave this quiz?',
      message: 'Your answers so far will be lost.',
      confirmLabel: 'Leave',
      cancelLabel: 'Keep going',
      destructive: true,
    );
    if (leave && mounted) Navigator.of(context).pop();
  }

  void _select(int option) {
    if (AppScope.read(context).settings.haptics)
      HapticFeedback.selectionClick();
    setState(() => _answers[_index] = option);
  }

  void _toggleMark() {
    final on = !_marked.contains(_index);
    setState(() => on ? _marked.add(_index) : _marked.remove(_index));
    AppToast.show(
      context,
      on ? 'Marked for review' : 'Removed from review',
      icon: on ? CupertinoIcons.bookmark_fill : CupertinoIcons.bookmark,
      iconColor: AppColors.warning,
    );
  }

  Future<void> _askHint() async {
    final i = _index;
    if (_hints.containsKey(i) || _hintLoading != null) return;
    setState(() => _hintLoading = i);
    final hint = await QuizHints.forQuestion(
      _qs[i],
      ai: QuizServicesScope.read(context).buildAiClient(),
    );
    if (!mounted) return;
    setState(() {
      _hints[i] = hint;
      _hintLoading = null;
    });
  }

  void _goTo(int i) {
    if (i < 0 || i >= _qs.length) return;
    setState(() => _index = i);
    if (_dots.hasClients) {
      final target = (i * 44.0 - 120).clamp(
        0.0,
        _dots.position.maxScrollExtent,
      );
      _dots.animateTo(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _submit() async {
    if (_submitted) return;
    final missing = _qs.length - _answered;
    final marked = (_marked.toList()..sort()).map((i) => '${i + 1}').join(', ');
    final markedNote = _marked.isEmpty
        ? ''
        : _marked.length == 1
        ? 'You marked question $marked for review.'
        : 'You marked questions $marked for review.';
    if (missing > 0 || _marked.isNotEmpty) {
      final go = await showAppConfirm(
        context,
        title: missing > 0
            ? 'Submit with $missing unanswered?'
            : 'Submit with ${_marked.length} marked for review?',
        message: [
          if (missing == 1)
            '1 question has no answer and will count as incorrect.'
          else if (missing > 1)
            '$missing questions have no answer and will count as incorrect.',
          if (markedNote.isNotEmpty) markedNote,
        ].join(' '),
        confirmLabel: 'Submit',
        cancelLabel: missing > 0 ? 'Keep answering' : 'Review',
      );
      if (!go || !mounted) return;
    }
    _submitted = true;
    _clock.stop();
    final state = AppScope.read(context);
    final session = widget.session;
    final answers = List<int?>.of(_answers);
    final attempt = QuizAttempt(
      id: state.newId('a'),
      title: session.title,
      kind: AttemptKind.practice,
      date: DateTime.now(),
      questions: List.of(_qs),
      answers: answers,
      durationSeconds: _clock.elapsed.inSeconds,
    );
    state.recordAttempt(attempt);
    final savedId = session.savedId;
    if (savedId != null) state.recordSavedQuizAttempt(savedId, answers);
    Navigator.of(context).pushReplacement(
      CupertinoPageRoute<void>(
        builder: (_) => AiQuizResultsScreen(
          session: session,
          answers: answers,
          durationSeconds: attempt.durationSeconds,
          fresh: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final total = _qs.length;
    final q = _qs[_index];
    final selected = _answers[_index];
    final hint = _hints[_index];
    final isMarked = _marked.contains(_index);
    final note =
        session.notice ??
        (session.usedAi
            ? null
            : 'Built without AI, so these are simple fill-in-the-blank questions.');

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmExit();
      },
      child: AppFlowPage(
        // Two lines in a 44 pt bar: tight line heights, and scale down
        // rather than overflow at large text sizes.
        titleWidget: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Question ${_index + 1} of $total',
                style: const TextStyle(fontSize: 16, height: 1.2),
              ),
              const SizedBox(height: 1),
              _ElapsedClock(clock: _clock),
            ],
          ),
        ),
        showBackButton: false,
        leading: AppNavIconButton(
          icon: CupertinoIcons.xmark,
          semanticLabel: 'Close quiz',
          onPressed: _confirmExit,
          color: AppColors.textPrimary,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppNavIconButton(
              icon: isMarked
                  ? CupertinoIcons.bookmark_fill
                  : CupertinoIcons.bookmark,
              semanticLabel: isMarked
                  ? 'Unmark question ${_index + 1}'
                  : 'Mark question ${_index + 1} for review',
              onPressed: _toggleMark,
              color: isMarked ? AppColors.warning : AppColors.textPrimary,
            ),
            const SizedBox(width: AppSpacing.xs),
            AppNavTextButton(label: 'Submit', bold: true, onPressed: _submit),
          ],
        ),
        bottom: Row(
          children: [
            Expanded(
              flex: 2,
              child: AppButton(
                label: 'Back',
                icon: CupertinoIcons.chevron_left,
                style: AppButtonStyle.outline,
                onPressed: _index == 0 ? null : () => _goTo(_index - 1),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              flex: 3,
              child: _isLast
                  ? AppButton(
                      label: 'Submit quiz',
                      icon: CupertinoIcons.flag_fill,
                      onPressed: _submit,
                    )
                  : AppButton(
                      label: 'Next',
                      icon: CupertinoIcons.chevron_right,
                      onPressed: () => _goTo(_index + 1),
                    ),
            ),
          ],
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.standard,
                AppSpacing.md,
                AppSpacing.standard,
                0,
              ),
              child: Semantics(
                label: '$_answered of $total answered',
                child: AppProgressBar(
                  value: total == 0 ? 0 : _answered / total,
                ),
              ),
            ),
            SizedBox(
              height: 68,
              child: ListView.separated(
                controller: _dots,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.standard,
                  vertical: AppSpacing.md,
                ),
                itemCount: total,
                separatorBuilder: (_, _) =>
                    const SizedBox(width: AppSpacing.sm),
                itemBuilder: (_, i) => _QuestionDot(
                  number: i + 1,
                  current: i == _index,
                  answered: _answers[i] != null,
                  marked: _marked.contains(i),
                  onTap: () => _goTo(i),
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                key: ValueKey('q$_index'),
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.standard,
                  0,
                  AppSpacing.standard,
                  AppSpacing.standard,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (note != null && _index == 0) ...[
                      QuizGlassCard(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              CupertinoIcons.info_circle_fill,
                              size: 18,
                              color: AppColors.info,
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Text(
                                note,
                                style: AppTypography.bodySecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                    ],
                    LayoutBuilder(
                      builder: (context, box) {
                        final pills = Wrap(
                          spacing: AppSpacing.xs,
                          runSpacing: AppSpacing.xs,
                          children: [
                            AppPill(q.topic, tone: AppTone.success),
                            AppPill(
                              difficultyName(q.difficulty),
                              tone: difficultyTone(q.difficulty),
                            ),
                          ],
                        );
                        if (hint != null) return pills;
                        final button = _HintButton(
                          loading: _hintLoading == _index,
                          onTap: _hintLoading == null ? _askHint : null,
                        );
                        // Small phones: the button goes under the pills so
                        // the topic keeps its full width.
                        if (box.maxWidth < 340) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              pills,
                              const SizedBox(height: AppSpacing.xs),
                              button,
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: pills),
                            button,
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(q.text, style: AppTypography.title3),
                    if (hint != null) ...[
                      const SizedBox(height: AppSpacing.md),
                      _HintCard(hint: hint),
                    ],
                    const SizedBox(height: AppSpacing.lg),
                    for (var i = 0; i < q.options.length; i++) ...[
                      QuizOptionTile(
                        index: i,
                        text: q.options[i],
                        visual: selected == i
                            ? OptionVisual.selected
                            : hint?.ruledOut == i
                            ? OptionVisual.dimmed
                            : OptionVisual.idle,
                        onTap: () => _select(i),
                      ),
                      const SizedBox(height: AppSpacing.sm + 2),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Time spent on the quiz, under the title. Rebuilds only itself each second.
class _ElapsedClock extends StatefulWidget {
  final Stopwatch clock;
  const _ElapsedClock({required this.clock});

  @override
  State<_ElapsedClock> createState() => _ElapsedClockState();
}

class _ElapsedClockState extends State<_ElapsedClock> {
  late final Timer _tick = Timer.periodic(const Duration(seconds: 1), (_) {
    if (widget.clock.isRunning) setState(() {});
  });

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final d = widget.clock.elapsed;
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = d.inSeconds % 60;
    final text = h > 0 ? '$h:${_two(m)}:${_two(s)}' : '${_two(m)}:${_two(s)}';
    return Semantics(
      label: 'Time spent ${h > 0 ? '$h hours ' : ''}$m minutes $s seconds',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(CupertinoIcons.timer, size: 12, color: AppColors.textSecondary),
          const SizedBox(width: 4),
          Text(
            text,
            style: AppTypography.caption.copyWith(
              color: AppColors.textSecondary,
              height: 1.2,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _HintButton extends StatelessWidget {
  final bool loading;
  final VoidCallback? onTap;
  const _HintButton({required this.loading, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final style = AppTypography.footnote.copyWith(
      color: AppColors.textSecondary,
      fontWeight: FontWeight.w600,
    );
    return Semantics(
      button: true,
      label: loading ? 'Getting a hint' : 'Need a hint?',
      excludeSemantics: true,
      child: AppTap(
        onTap: loading ? null : onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 32),
          child: Padding(
            padding: const EdgeInsets.only(left: AppSpacing.sm),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (loading)
                  AppSpinner(size: 14, color: AppColors.textSecondary)
                else
                  Icon(
                    CupertinoIcons.lightbulb,
                    size: 16,
                    color: AppColors.textSecondary,
                  ),
                const SizedBox(width: 6),
                Text(loading ? 'Thinking…' : 'Need a hint?', style: style),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HintCard extends StatelessWidget {
  final QuizHint hint;
  const _HintCard({required this.hint});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: AppColors.amberBadgeBg,
          borderRadius: BorderRadius.circular(AppRadius.button),
          border: Border.all(color: AppColors.amberBadgeBorder),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(
              CupertinoIcons.lightbulb_fill,
              size: 18,
              color: AppColors.warning,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hint.byAi ? 'AI hint' : 'Hint',
                    style: AppTypography.caption.copyWith(
                      color: AppColors.amberBadgeText,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(hint.text, style: AppTypography.bodySecondary),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuestionDot extends StatelessWidget {
  final int number;
  final bool current;
  final bool answered;
  final bool marked;
  final VoidCallback onTap;

  const _QuestionDot({
    required this.number,
    required this.current,
    required this.answered,
    required this.marked,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final Color bg = current
        ? AppColors.primary
        : answered
        ? AppColors.primaryLight
        : AppColors.glassStrong;
    final Color fg = current
        ? CupertinoColors.white
        : answered
        ? AppColors.primaryDark
        : AppColors.textSecondary;
    return Semantics(
      button: true,
      selected: current,
      label:
          'Question $number${answered ? ', answered' : ''}'
          '${marked ? ', marked for review' : ''}',
      child: AppTap(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: bg,
                shape: BoxShape.circle,
                border: Border.all(
                  color: current ? AppColors.primary : AppColors.glassEdge,
                ),
              ),
              child: Text(
                '$number',
                style: AppTypography.bodySecondary.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(height: 3),
            // Status under the number: amber = marked for review, green = answered.
            Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: marked
                    ? AppColors.warning
                    : answered || current
                    ? AppColors.primary
                    : AppColors.glassEdge,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
