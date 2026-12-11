import 'package:flutter/cupertino.dart';

import '../../../core/services/papers/question_ai.dart';
import '../../../core/services/papers/question_models.dart';
import '../../../core/services/quiz/quiz_errors.dart';
import '../../../core/services/quiz/quiz_services.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_loader.dart';
import '../../../core/widgets/ios_widgets.dart';
import '../../../core/widgets/question_card.dart';
import '../../shared/question_widgets.dart';
import '../ai_quiz/ai_quiz_widgets.dart' show QuizOptionTile, OptionVisual;
import 'question_set_results_screen.dart';

/// "Solve manually": one question at a time, MCQs by tapping an option,
/// short and long answers typed. Answers are kept when the student leaves.
/// Submitting has the AI write its own answers and mark the student's.
class QuestionSetSolveScreen extends StatefulWidget {
  final String setId;
  const QuestionSetSolveScreen({super.key, required this.setId});

  @override
  State<QuestionSetSolveScreen> createState() => _QuestionSetSolveScreenState();
}

class _QuestionSetSolveScreenState extends State<QuestionSetSolveScreen> {
  late QuestionSet _set;
  late final Map<String, StudentAnswer> _answers;
  final Map<String, TextEditingController> _fields = {};
  int _index = 0;
  bool _marking = false;
  String _markingDetail = '';
  final _scroll = ScrollController();
  QuizCancelToken? _token;

  @override
  void initState() {
    super.initState();
    final state = AppScope.read(context);
    _set = state.questionSetById(widget.setId)!;
    _answers = {..._set.studentAnswers};
    // Start at the first unanswered question.
    final first = _set.items.indexWhere(
      (q) => _answers[q.id]?.isEmpty ?? true,
    );
    _index = first < 0 ? 0 : first;
  }

  @override
  void dispose() {
    _token?.cancel();
    for (final c in _fields.values) {
      c.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  QuestionItem get _q => _set.items[_index];

  int get _answered =>
      _set.items.where((q) => !(_answers[q.id]?.isEmpty ?? true)).length;

  TextEditingController _field(QuestionItem q) => _fields.putIfAbsent(
    q.id,
    () => TextEditingController(text: _answers[q.id]?.text ?? ''),
  );

  void _go(int i) {
    if (i < 0 || i >= _set.items.length) return;
    FocusScope.of(context).unfocus();
    setState(() => _index = i);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _saveDraft() {
    final state = AppScope.read(context);
    final latest = state.questionSetById(_set.id);
    if (latest == null || latest.submitted) return;
    state.saveQuestionSet(
      latest.copyWith(
        studentAnswers: {
          for (final e in _answers.entries)
            if (!e.value.isEmpty) e.key: e.value,
        },
        mode: SolveMode.manual,
      ),
    );
  }

  Future<void> _close() async {
    if (_marking) return;
    _saveDraft();
    if (_answered > 0) AppToast.show(context, 'Answers saved');
    Navigator.of(context).pop();
  }

  Future<void> _jump() async {
    final picked = await showAppSheet<int>(
      context,
      title: 'Questions',
      builder: (sheet) => SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.standard),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final t in QuestionType.values)
              if (_set.items.any((q) => q.type == t)) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Text(t.sectionTitle, style: AppTypography.headline),
                ),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    for (var i = 0; i < _set.items.length; i++)
                      if (_set.items[i].type == t)
                        _NumberChip(
                          number: i + 1,
                          answered: !(_answers[_set.items[i].id]?.isEmpty ?? true),
                          current: i == _index,
                          onTap: () => Navigator.of(sheet).pop(i),
                        ),
                  ],
                ),
                const SizedBox(height: AppSpacing.standard),
              ],
          ],
        ),
      ),
    );
    if (picked != null && mounted) _go(picked);
  }

  Future<void> _submit() async {
    final left = _set.items.length - _answered;
    final ok = await showAppConfirm(
      context,
      title: left == 0 ? 'Submit your answers?' : 'Submit with $left unanswered?',
      message: left == 0
          ? 'The AI will mark your answers and show its own next to them.'
          : 'Unanswered questions score 0. The AI will mark the rest and show its own answers.',
      confirmLabel: 'Submit',
      cancelLabel: 'Keep going',
    );
    if (!ok || !mounted) return;
    FocusScope.of(context).unfocus();

    final state = AppScope.read(context);
    final client = QuizServicesScope.read(context).buildAiClient();
    final token = _token = QuizCancelToken();
    final answers = {
      for (final e in _answers.entries)
        if (!e.value.isEmpty) e.key: e.value,
    };
    var items = _set.items;
    var evaluation = <String, AnswerMark>{};
    String? problem;
    setState(() {
      _marking = true;
      _markingDetail = 'Writing the AI’s answers';
    });
    final concurrency = state.subscription.limits.priorityAi ? 4 : 2;
    if (client != null) {
      try {
        items = await QuestionSolver(client).solve(
          items,
          sourceText: _set.sourceText,
          subject: _set.subject,
          concurrency: concurrency,
          cancel: token,
          onProgress: (d, t) => _detail('Writing the AI’s answers · $d of $t'),
        );
      } on QuizException catch (e) {
        if (e.kind == QuizErrorKind.cancelled) return;
        problem = e.message;
      }
      final byId = {for (final q in items) q.id: q};
      final written = [
        for (final q in _set.items)
          if (!q.isMcq) (byId[q.id]!, answers[q.id]?.text ?? ''),
      ];
      if (written.isNotEmpty) {
        try {
          _detail('Marking your answers');
          evaluation = await AnswerEvaluator(client).evaluate(
            written,
            concurrency: concurrency,
            cancel: token,
            onProgress: (d, t) => _detail('Marking your answers · $d of $t'),
          );
        } on QuizException catch (e) {
          if (e.kind == QuizErrorKind.cancelled) return;
          problem = e.message;
          // Blank answers are still marked 0 without the AI.
          evaluation = {
            for (final (q, a) in written)
              if (a.trim().isEmpty)
                q.id: AnswerMark(marks: 0, max: q.effectiveMarks, feedback: 'Not answered.'),
          };
        }
      }
    } else if (_set.items.any((q) => !q.isMcq)) {
      problem = 'Sign in to a StudyBuddy account to have written answers marked.';
    }
    if (!mounted || token.isCancelled) return;
    final latest = state.questionSetById(_set.id) ?? _set;
    state.saveQuestionSet(
      latest.copyWith(
        items: items,
        studentAnswers: answers,
        evaluation: evaluation,
        mode: SolveMode.manual,
        submittedAt: DateTime.now(),
      ),
    );
    Navigator.of(context).pushReplacement(
      CupertinoPageRoute<void>(
        builder: (_) =>
            QuestionSetResultsScreen(setId: _set.id, problem: problem),
      ),
    );
  }

  void _detail(String d) {
    if (mounted && _marking) setState(() => _markingDetail = d);
  }

  @override
  Widget build(BuildContext context) {
    final total = _set.items.length;
    final last = _index == total - 1;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: AppFlowPage(
        title: _marking ? 'Marking' : 'Question ${_index + 1} of $total',
        showBackButton: false,
        leading: _marking
            ? null
            : AppNavTextButton(label: 'Close', onPressed: _close),
        trailing: _marking
            ? null
            : AppNavIconButton(
                icon: CupertinoIcons.square_grid_2x2,
                semanticLabel: 'All questions',
                onPressed: _jump,
              ),
        bottom: _marking
            ? null
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  QuestionNavBar(
                    index: _index,
                    total: total,
                    onPrevious: _index == 0 ? null : () => _go(_index - 1),
                    onNext: last ? _submit : () => _go(_index + 1),
                    nextLabel: last ? 'Submit' : 'Next',
                    nextIcon: last
                        ? CupertinoIcons.checkmark_alt
                        : CupertinoIcons.arrow_right,
                  ),
                  if (!last) ...[
                    const SizedBox(height: AppSpacing.xs),
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(44, 36),
                      onPressed: _submit,
                      child: Text(
                        'Submit now · $_answered of $total answered',
                        style: AppTypography.caption.copyWith(
                          color: AppColors.primaryDark,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
        child: _marking ? _markingView() : _question(),
      ),
    );
  }

  Widget _markingView() => Center(
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const AppSpinner(size: 40),
          const SizedBox(height: AppSpacing.standard),
          Semantics(
            liveRegion: true,
            child: Text(
              _markingDetail,
              textAlign: TextAlign.center,
              style: AppTypography.headline,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'MCQs are checked instantly; written answers are marked against the AI’s model answer.',
            textAlign: TextAlign.center,
            style: AppTypography.bodySecondary,
          ),
        ],
      ),
    ),
  );

  Widget _question() {
    final q = _q;
    final choice = _answers[q.id]?.choice;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.standard,
            AppSpacing.sm,
            AppSpacing.standard,
            0,
          ),
          child: AppProgressBar(value: _answered / _set.items.length),
        ),
        Expanded(
          child: SingleChildScrollView(
            controller: _scroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.all(AppSpacing.standard),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    AppPill(q.type.label, tone: AppTone.info),
                    AppPill(marksLabel(q.effectiveMarks)),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                QuestionCard(
                  key: ValueKey('card:${q.id}'),
                  topic: q.topic.isEmpty ? q.type.label : q.topic,
                  difficulty: difficultyName(q.difficulty),
                  text: q.text,
                  options: q.options,
                ),
                const SizedBox(height: AppSpacing.standard),
                if (q.isMcq)
                  for (var i = 0; i < q.options.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                      child: QuizOptionTile(
                        index: i,
                        text: q.options[i],
                        visual: choice == i
                            ? OptionVisual.selected
                            : OptionVisual.idle,
                        onTap: () => setState(() {
                          _answers[q.id] = choice == i
                              ? const StudentAnswer()
                              : StudentAnswer(choice: i);
                        }),
                      ),
                    )
                else
                  AppTextField(
                    key: ValueKey('field:${q.id}'),
                    label: 'Your answer',
                    placeholder: q.type == QuestionType.long
                        ? 'Write a structured answer. Aim for the key points worth ${q.effectiveMarks} marks.'
                        : 'Answer in one to three sentences.',
                    controller: _field(q),
                    minLines: q.type == QuestionType.long ? 8 : 3,
                    maxLines: q.type == QuestionType.long ? 24 : 8,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    textCapitalization: TextCapitalization.sentences,
                    onChanged: (v) => setState(
                      () => _answers[q.id] = StudentAnswer(text: v),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _NumberChip extends StatelessWidget {
  final int number;
  final bool answered;
  final bool current;
  final VoidCallback onTap;

  const _NumberChip({
    required this.number,
    required this.answered,
    required this.current,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Question $number${answered ? ', answered' : ''}${current ? ', current' : ''}',
      excludeSemantics: true,
      child: AppTap(
        onTap: onTap,
        child: Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: answered
                ? AppColors.primary
                : AppColors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppRadius.button),
            border: current
                ? Border.all(color: AppColors.primaryDark, width: 2)
                : null,
          ),
          child: Text(
            '$number',
            style: AppTypography.body.copyWith(
              fontWeight: FontWeight.w700,
              color: answered ? CupertinoColors.white : AppColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
