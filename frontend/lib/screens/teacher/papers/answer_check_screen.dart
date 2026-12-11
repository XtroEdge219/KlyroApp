import 'package:flutter/cupertino.dart';

import '../../../core/services/papers/question_ai.dart';
import '../../../core/services/papers/question_models.dart';
import '../../../core/services/quiz/quiz_errors.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ios_widgets.dart';
import '../../shared/question_widgets.dart';
import '../../student/ai_quiz/ai_quiz_widgets.dart'
    show QuizGlassCard, QuizScoreRing;
import 'question_editor_screen.dart' show teacherAiClient;

/// The teacher types in one student's answers to a paper; MCQs are marked
/// straight away, the AI suggests marks and feedback for written answers,
/// and the teacher can change any mark before reading off the total.
class AnswerCheckScreen extends StatefulWidget {
  final String paperId;
  const AnswerCheckScreen({super.key, required this.paperId});

  @override
  State<AnswerCheckScreen> createState() => _AnswerCheckScreenState();
}

class _AnswerCheckScreenState extends State<AnswerCheckScreen> {
  final _student = TextEditingController();
  final _choices = <String, int>{};
  final _fields = <String, TextEditingController>{};
  final _marks = <String, AnswerMark>{};

  /// Marks the teacher set by hand; the AI never overwrites them.
  final _manual = <String>{};
  QuizCancelToken? _marking;
  String _progress = '';

  @override
  void dispose() {
    _marking?.cancel();
    _student.dispose();
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _field(QuestionItem q) =>
      _fields.putIfAbsent(q.id, TextEditingController.new);

  double? _scoreOf(QuestionItem q) {
    if (q.isMcq) {
      final c = _choices[q.id];
      if (c == null) return _marks[q.id]?.marks ?? (_anyEntered ? 0 : null);
      return c == q.correct ? q.effectiveMarks.toDouble() : 0;
    }
    return _marks[q.id]?.marks;
  }

  bool get _anyEntered =>
      _choices.isNotEmpty || _fields.values.any((c) => c.text.trim().isNotEmpty);

  Future<void> _suggest(QuestionPaper p) async {
    final written = [
      for (final q in p.items)
        if (!q.isMcq && !_manual.contains(q.id)) q,
    ];
    if (written.isEmpty) return;
    if (written.every((q) => _field(q).text.trim().isEmpty)) {
      await showAppAlert(
        context,
        title: 'No written answers yet',
        message: 'Type the student’s short and long answers first.',
      );
      return;
    }
    final client = await teacherAiClient(context);
    if (client == null || !mounted) return;
    final state = AppScope.read(context);
    final concurrency = state.subscription.limits.priorityAi ? 4 : 2;
    final token = _marking = QuizCancelToken();
    setState(() => _progress = 'Getting ready…');
    try {
      var items = written;
      if (items.any((q) => !q.hasAnswer)) {
        setState(() => _progress = 'Writing the missing answer key…');
        items = await QuestionSolver(client).solve(
          items,
          subject: p.subject,
          level: p.grade,
          concurrency: concurrency,
          cancel: token,
        );
        if (!mounted || token.isCancelled) return;
        // Keep the new model answers on the paper too.
        final byId = {for (final q in items) q.id: q};
        final latest = state.paperById(p.id);
        if (latest != null) {
          state.savePaper(latest.copyWith(items: [
            for (final q in latest.items) q.hasAnswer ? q : (byId[q.id] ?? q),
          ]));
        }
      }
      final got = await AnswerEvaluator(client).evaluate(
        [for (final q in items) (q, _field(q).text)],
        concurrency: concurrency,
        cancel: token,
        onProgress: (d, t) {
          if (mounted && !token.isCancelled) {
            setState(() => _progress = 'Marking answer $d of $t');
          }
        },
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        for (final e in got.entries) {
          if (!_manual.contains(e.key)) _marks[e.key] = e.value;
        }
      });
      AppToast.show(context, 'Marks suggested · check and adjust them');
    } on QuizException catch (e) {
      if (mounted && e.kind != QuizErrorKind.cancelled) {
        await showAppAlert(context, title: 'Could not mark the answers', message: e.message);
      }
    } finally {
      if (mounted && identical(_marking, token)) setState(() => _marking = null);
    }
  }

  Future<void> _setMark(QuestionItem q) async {
    final max = q.effectiveMarks;
    var halves = ((_marks[q.id]?.marks ?? 0) * 2).round().clamp(0, max * 2);
    final ok = await showAppSheet<bool>(
      context,
      title: 'Marks',
      builder: (sheet) => StatefulBuilder(
        builder: (context, set) => Padding(
          padding: const EdgeInsets.all(AppSpacing.standard),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Out of ${marksLabel(max)}', style: AppTypography.bodySecondary),
              const SizedBox(height: AppSpacing.standard),
              Center(
                child: AppStepper(
                  value: halves,
                  min: 0,
                  max: max * 2,
                  format: (v) => formatMarks(v / 2),
                  onChanged: (v) => set(() => halves = v),
                ),
              ),
              const SizedBox(height: AppSpacing.standard),
              AppButton(
                label: 'Set marks',
                onPressed: () => Navigator.of(sheet).pop(true),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _manual.add(q.id);
      _marks[q.id] = (_marks[q.id] ?? AnswerMark(marks: 0, max: max))
          .copyWith(marks: halves / 2);
    });
  }

  void _clear() {
    setState(() {
      _student.clear();
      _choices.clear();
      _marks.clear();
      _manual.clear();
      for (final c in _fields.values) {
        c.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = AppScope.of(context).paperById(widget.paperId);
    if (p == null) {
      return const AppPage(
        title: 'Check answers',
        children: [
          AppEmptyState(
            icon: CupertinoIcons.trash,
            title: 'This paper was deleted',
            message: 'Go back to your papers.',
          ),
        ],
      );
    }
    final scored = [for (final q in p.items) _scoreOf(q)];
    final got = scored.whereType<double>().fold<double>(0, (s, v) => s + v);
    final unmarked = [
      for (var i = 0; i < p.items.length; i++)
        if (!p.items[i].isMcq && scored[i] == null) p.items[i],
    ];
    final total = p.totalMarks;
    final percent = total == 0 ? 0 : (got / total * 100).round();
    final busy = _marking != null;
    var number = 0;

    return AppPage(
      title: 'Check answers',
      largeTitle: false,
      trailing: AppNavTextButton(
        label: 'Clear',
        onPressed: _anyEntered || _marks.isNotEmpty ? _clear : null,
      ),
      bottom: busy
          ? Row(
              children: [
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(_progress, style: AppTypography.bodySecondary),
                  ),
                ),
                AppButton(
                  label: 'Stop',
                  style: AppButtonStyle.plain,
                  expand: false,
                  onPressed: () {
                    _marking?.cancel();
                    setState(() => _marking = null);
                  },
                ),
              ],
            )
          : AppButton(
              label: unmarked.isEmpty
                  ? 'Suggest marks again'
                  : 'Suggest marks with AI · ${unmarked.length}',
              icon: CupertinoIcons.sparkles,
              onPressed: p.items.any((q) => !q.isMcq) ? () => _suggest(p) : null,
            ),
      children: [
        QuizGlassCard(
          child: Row(
            children: [
              QuizScoreRing(percent: percent, size: 72),
              const SizedBox(width: AppSpacing.standard),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.title, style: AppTypography.headline),
                    const SizedBox(height: 2),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        '${formatMarks(got)} of $total marks',
                        style: AppTypography.title3,
                      ),
                    ),
                    Text(
                      unmarked.isEmpty
                          ? 'Every answer has a mark.'
                          : '${unmarked.length} written answer${unmarked.length == 1 ? '' : 's'} not marked yet.',
                      style: AppTypography.caption,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        AppTextField(
          label: 'Student',
          placeholder: 'Name or roll number (optional)',
          controller: _student,
          textCapitalization: TextCapitalization.words,
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'Tap the option each student picked for MCQs and type their written '
          'answers. AI marks are suggestions: tap a mark to change it.',
          style: AppTypography.caption,
        ),
        const SizedBox(height: AppSpacing.lg),
        for (final t in p.sections) ...[
          AppSectionTitle(t.sectionTitle),
          for (final q in ofType(p.items, t))
            _AnswerRow(
              key: ValueKey(q.id),
              number: ++number,
              q: q,
              choice: _choices[q.id],
              field: q.isMcq ? null : _field(q),
              mark: _marks[q.id],
              score: _scoreOf(q),
              edited: _manual.contains(q.id),
              enabled: !busy,
              onChoose: (i) => setState(() {
                if (_choices[q.id] == i) {
                  _choices.remove(q.id);
                } else {
                  _choices[q.id] = i;
                }
              }),
              onTyped: () => setState(() {
                // A changed answer needs marking again unless the teacher set it.
                if (!_manual.contains(q.id)) _marks.remove(q.id);
              }),
              onSetMark: () => _setMark(q),
            ),
          const SizedBox(height: AppSpacing.md),
        ],
        const SizedBox(height: AppSpacing.xl),
      ],
    );
  }
}

class _AnswerRow extends StatelessWidget {
  final int number;
  final QuestionItem q;
  final int? choice;
  final TextEditingController? field;
  final AnswerMark? mark;
  final double? score;
  final bool edited;
  final bool enabled;
  final ValueChanged<int> onChoose;
  final VoidCallback onTyped;
  final VoidCallback onSetMark;

  const _AnswerRow({
    super.key,
    required this.number,
    required this.q,
    required this.choice,
    required this.field,
    required this.mark,
    required this.score,
    required this.edited,
    required this.enabled,
    required this.onChoose,
    required this.onTyped,
    required this.onSetMark,
  });

  @override
  Widget build(BuildContext context) {
    final max = q.effectiveMarks;
    final tone = score == null
        ? AppTone.neutral
        : score! >= max
        ? AppTone.success
        : score! > 0
        ? AppTone.warning
        : AppTone.danger;
    final scoreText = score == null ? '– / $max' : '${formatMarks(score!)} / $max';

    return QuestionView(
      number: number,
      q: q,
      chosen: choice,
      trailing: q.isMcq
          ? AppPill(scoreText, tone: tone)
          : Semantics(
              button: true,
              label: 'Marks $scoreText. Change',
              child: AppTap(
                onTap: enabled ? onSetMark : null,
                child: ExcludeSemantics(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppPill(scoreText, tone: tone),
                      const SizedBox(width: 2),
                      Icon(
                        CupertinoIcons.pencil,
                        size: 16,
                        color: AppColors.textSecondary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
      children: [
        if (q.isMcq)
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (var i = 0; i < q.options.length; i++)
                AppChip(
                  label: 'Picked ${String.fromCharCode(65 + i)}',
                  selected: choice == i,
                  onTap: enabled ? () => onChoose(i) : null,
                ),
            ],
          )
        else ...[
          AppTextField(
            label: 'Student’s answer',
            placeholder: 'Type what the student wrote',
            controller: field,
            minLines: q.type == QuestionType.long ? 4 : 2,
            maxLines: q.type == QuestionType.long ? 14 : 6,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => onTyped(),
          ),
          if (mark != null && mark!.feedback.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            AnswerPanel(
              label: edited ? 'AI feedback · mark set by you' : 'AI feedback',
              text: mark!.feedback,
              tone: tone,
            ),
          ],
        ],
      ],
    );
  }
}
