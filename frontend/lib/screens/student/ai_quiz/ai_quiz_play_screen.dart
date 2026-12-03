import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../../core/services/quiz/quiz_pipeline.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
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
    if (missing > 0) {
      final go = await showAppConfirm(
        context,
        title: 'Submit with $missing unanswered?',
        message: missing == 1
            ? '1 question has no answer and will count as incorrect.'
            : '$missing questions have no answer and will count as incorrect.',
        confirmLabel: 'Submit',
        cancelLabel: 'Keep answering',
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
        title: 'Question ${_index + 1} of $total',
        showBackButton: false,
        leading: AppNavIconButton(
          icon: CupertinoIcons.xmark,
          semanticLabel: 'Close quiz',
          onPressed: _confirmExit,
          color: AppColors.textPrimary,
        ),
        trailing: AppNavTextButton(
          label: 'Submit',
          bold: true,
          onPressed: _submit,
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
              height: 56,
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
                    Wrap(
                      spacing: AppSpacing.xs,
                      runSpacing: AppSpacing.xs,
                      children: [
                        AppPill(q.topic, tone: AppTone.success),
                        AppPill(
                          difficultyName(q.difficulty),
                          tone: difficultyTone(q.difficulty),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(q.text, style: AppTypography.title3),
                    const SizedBox(height: AppSpacing.lg),
                    for (var i = 0; i < q.options.length; i++) ...[
                      QuizOptionTile(
                        index: i,
                        text: q.options[i],
                        visual: selected == i
                            ? OptionVisual.selected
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

class _QuestionDot extends StatelessWidget {
  final int number;
  final bool current;
  final bool answered;
  final VoidCallback onTap;

  const _QuestionDot({
    required this.number,
    required this.current,
    required this.answered,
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
      label: 'Question $number${answered ? ', answered' : ''}',
      child: AppTap(
        onTap: onTap,
        child: Container(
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
      ),
    );
  }
}
