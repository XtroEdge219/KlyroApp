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
import '../ai_quiz/ai_quiz_widgets.dart'
    show QuizGlassCard, QuizScoreRing, scoreColor;
import 'question_set_solve_screen.dart';

/// After "Solve manually": the score, then every question with the
/// student's answer and the AI's answer side by side, mistakes first in
/// the "Mistakes" filter.
class QuestionSetResultsScreen extends StatefulWidget {
  final String setId;

  /// Why some answers could not be marked or written (shown once).
  final String? problem;

  const QuestionSetResultsScreen({super.key, required this.setId, this.problem});

  @override
  State<QuestionSetResultsScreen> createState() =>
      _QuestionSetResultsScreenState();
}

/// How one answer did.
enum _Outcome { right, partly, wrong, unanswered, unmarked }

class _QuestionSetResultsScreenState extends State<QuestionSetResultsScreen> {
  QuestionType? _type;
  bool _mistakesOnly = false;
  late String? _problem = widget.problem;
  QuizCancelToken? _marking;
  bool _exporting = false;

  @override
  void dispose() {
    _marking?.cancel();
    super.dispose();
  }

  static _Outcome _outcome(QuestionSet set, QuestionItem q) {
    final a = set.studentAnswers[q.id];
    if (a == null || a.isEmpty) return _Outcome.unanswered;
    if (q.isMcq) return a.choice == q.correct ? _Outcome.right : _Outcome.wrong;
    final m = set.evaluation[q.id];
    if (m == null) return _Outcome.unmarked;
    if (m.fraction >= 0.999) return _Outcome.right;
    if (m.marks > 0) return _Outcome.partly;
    return _Outcome.wrong;
  }

  /// Written answers that were submitted but never marked (AI was down).
  List<QuestionItem> _unmarked(QuestionSet set) => [
    for (final q in set.items)
      if (!q.isMcq && _outcome(set, q) == _Outcome.unmarked) q,
  ];

  Future<void> _markNow(QuestionSet set) async {
    final client = QuizServicesScope.read(context).buildAiClient();
    if (client == null) {
      await showAppAlert(
        context,
        title: 'AI isn’t available',
        message: 'Sign in to a StudyBuddy account to have answers marked.',
      );
      return;
    }
    final state = AppScope.read(context);
    final token = _marking = QuizCancelToken();
    setState(() {});
    try {
      final concurrency = state.subscription.limits.priorityAi ? 4 : 2;
      final items = set.fullySolved
          ? set.items
          : await QuestionSolver(client).solve(
              set.items,
              sourceText: set.sourceText,
              subject: set.subject,
              concurrency: concurrency,
              cancel: token,
            );
      final byId = {for (final q in items) q.id: q};
      final marks = await AnswerEvaluator(client).evaluate(
        [
          for (final q in _unmarked(set))
            (byId[q.id]!, set.studentAnswers[q.id]?.text ?? ''),
        ],
        concurrency: concurrency,
        cancel: token,
      );
      if (!mounted || token.isCancelled) return;
      final latest = state.questionSetById(set.id) ?? set;
      state.saveQuestionSet(
        latest.copyWith(
          items: items,
          evaluation: {...latest.evaluation, ...marks},
        ),
      );
      setState(() => _problem = null);
    } on QuizException catch (e) {
      if (!mounted || e.kind == QuizErrorKind.cancelled) return;
      await showAppAlert(context, title: 'Could not mark', message: e.message);
    } finally {
      if (mounted && identical(_marking, token)) setState(() => _marking = null);
    }
  }

  Future<void> _tryAgain(QuestionSet set) async {
    final ok = await showAppConfirm(
      context,
      title: 'Try the set again?',
      message: 'Your answers and marks will be cleared.',
      confirmLabel: 'Try again',
    );
    if (!ok || !mounted) return;
    final state = AppScope.read(context);
    final fresh = state.saveQuestionSet(
      set.copyWith(
        studentAnswers: const {},
        evaluation: const {},
        mode: SolveMode.manual,
        clearSubmitted: true,
      ),
    );
    Navigator.of(context).pushReplacement(
      CupertinoPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => QuestionSetSolveScreen(setId: fresh.id),
      ),
    );
  }

  Future<void> _download(QuestionSet set) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    await exportPdf(
      context,
      build: () => PaperPdf.report(set),
      fileName: PaperPdf.fileName(set.title, 'My results'),
    );
    if (mounted) setState(() => _exporting = false);
  }

  @override
  Widget build(BuildContext context) {
    final set = AppScope.of(context).questionSetById(widget.setId);
    if (set == null) {
      return const AppPage(
        title: 'Results',
        children: [
          AppEmptyState(
            icon: CupertinoIcons.trash,
            title: 'This set was deleted',
            message: 'Go back to your question sets.',
          ),
        ],
      );
    }
    final number = {
      for (var i = 0; i < set.items.length; i++) set.items[i].id: i + 1,
    };
    final outcomes = {for (final q in set.items) q.id: _outcome(set, q)};
    bool isMistake(QuestionItem q) => outcomes[q.id] != _Outcome.right;
    final shown = [
      for (final q in set.items)
        if ((_type == null || q.type == _type) &&
            (!_mistakesOnly || isMistake(q)))
          q,
    ];
    final mistakes = set.items.where(isMistake).length;
    final unmarked = _unmarked(set);

    return AppPage(
      title: 'Results',
      largeTitle: false,
      trailing: AppNavIconButton(
        icon: CupertinoIcons.arrow_down_doc,
        semanticLabel: 'Download my results as PDF',
        onPressed: _exporting ? null : () => _download(set),
      ),
      bottom: AppButton(
        label: 'Try again',
        icon: CupertinoIcons.arrow_counterclockwise,
        style: AppButtonStyle.tinted,
        onPressed: _marking != null ? null : () => _tryAgain(set),
      ),
      children: [
        _ScoreCard(set: set, outcomes: outcomes),
        if (_problem != null || unmarked.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          AnswerPanel(
            label: unmarked.isEmpty ? 'Note' : 'Not marked yet',
            text: unmarked.isEmpty
                ? _problem!
                : '${unmarked.length} written answer${unmarked.length == 1 ? '' : 's'} '
                      'could not be marked${_problem == null ? '.' : ': $_problem'}',
            icon: CupertinoIcons.exclamationmark_circle_fill,
            tone: AppTone.warning,
          ),
          if (unmarked.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            AppButton(
              label: _marking != null ? 'Marking…' : 'Mark with AI',
              icon: CupertinoIcons.sparkles,
              style: AppButtonStyle.outline,
              loading: _marking != null,
              onPressed: _marking != null ? null : () => _markNow(set),
            ),
          ],
        ],
        const SizedBox(height: AppSpacing.xl),
        AppSegmented<bool>(
          options: {false: 'All ${set.items.length}', true: 'Mistakes $mistakes'},
          value: _mistakesOnly,
          onChanged: (v) => setState(() => _mistakesOnly = v),
        ),
        const SizedBox(height: AppSpacing.sm),
        QuestionTypeFilter(
          items: set.items,
          value: _type,
          onChanged: (t) => setState(() => _type = t),
        ),
        const SizedBox(height: AppSpacing.md),
        if (shown.isEmpty)
          AppEmptyState(
            icon: CupertinoIcons.checkmark_seal,
            title: _mistakesOnly ? 'No mistakes here' : 'No questions',
            message: _mistakesOnly
                ? 'Every answer in this view earned full marks.'
                : 'Pick another type.',
          ),
        for (final q in shown)
          _ResultCard(
            number: number[q.id] ?? 0,
            q: q,
            answer: set.studentAnswers[q.id],
            mark: set.evaluation[q.id],
            outcome: outcomes[q.id]!,
          ),
      ],
    );
  }
}

class _ScoreCard extends StatelessWidget {
  final QuestionSet set;
  final Map<String, _Outcome> outcomes;
  const _ScoreCard({required this.set, required this.outcomes});

  @override
  Widget build(BuildContext context) {
    final total = set.totalMarks;
    final scored = set.scoredMarks;
    final pct = total == 0 ? 0 : (scored / total * 100).round();
    final mcqs = set.mcqs;
    final mcqRight = mcqs.where((q) => outcomes[q.id] == _Outcome.right).length;
    final written = set.items.where((q) => !q.isMcq).toList();
    final writtenMax = written.fold<int>(0, (s, q) => s + q.effectiveMarks);
    final writtenScored = written.fold<double>(
      0,
      (s, q) => s + (set.evaluation[q.id]?.marks ?? 0),
    );
    final headline = pct >= 75
        ? 'Strong work'
        : pct >= 50
        ? 'Good effort'
        : 'Keep practising';
    return QuizGlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              QuizScoreRing(percent: pct, size: 88),
              const SizedBox(width: AppSpacing.standard),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(headline, style: AppTypography.title3),
                    const SizedBox(height: 2),
                    Text(
                      '${formatMarks(scored)} of $total marks',
                      style: AppTypography.headline.copyWith(
                        color: scoreColor(pct),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      set.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.standard),
          Row(
            children: [
              if (mcqs.isNotEmpty)
                CountTile(value: '$mcqRight/${mcqs.length}', label: 'MCQs right'),
              if (mcqs.isNotEmpty && written.isNotEmpty)
                const SizedBox(width: AppSpacing.sm),
              if (written.isNotEmpty)
                CountTile(
                  value: '${formatMarks(writtenScored)}/$writtenMax',
                  label: 'Written marks',
                ),
              const SizedBox(width: AppSpacing.sm),
              CountTile(
                value: '${set.answeredCount}/${set.items.length}',
                label: 'Answered',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  final int number;
  final QuestionItem q;
  final StudentAnswer? answer;
  final AnswerMark? mark;
  final _Outcome outcome;

  const _ResultCard({
    required this.number,
    required this.q,
    required this.answer,
    required this.mark,
    required this.outcome,
  });

  @override
  Widget build(BuildContext context) {
    final tone = switch (outcome) {
      _Outcome.right => AppTone.success,
      _Outcome.partly => AppTone.warning,
      _Outcome.wrong || _Outcome.unanswered => AppTone.danger,
      _Outcome.unmarked => AppTone.neutral,
    };
    final status = switch (outcome) {
      _Outcome.right => 'Correct',
      _Outcome.partly => 'Partly right',
      _Outcome.wrong => 'Wrong',
      _Outcome.unanswered => 'Not answered',
      _Outcome.unmarked => 'Not marked',
    };
    final scored = q.isMcq
        ? (outcome == _Outcome.right ? q.effectiveMarks.toDouble() : 0.0)
        : mark?.marks;
    final scoreText = scored == null
        ? '–/${q.effectiveMarks}'
        : '${formatMarks(scored)}/${q.effectiveMarks}';
    final chosen = answer?.choice;

    return QuestionView(
      number: number,
      q: q,
      reveal: true,
      chosen: chosen,
      pills: [AppPill(status, tone: tone)],
      children: [
        if (q.isMcq)
          AnswerPanel(
            label: 'Your answer · $scoreText',
            text: chosen == null || chosen >= q.options.length
                ? 'Not answered.'
                : '${String.fromCharCode(65 + chosen)}. ${q.options[chosen]}',
            icon: CupertinoIcons.person_fill,
            tone: tone,
          )
        else
          AnswerPanel(
            label: 'Your answer · $scoreText',
            text: (answer?.text.trim().isEmpty ?? true)
                ? 'Not answered.'
                : answer!.text,
            icon: CupertinoIcons.person_fill,
            tone: tone,
          ),
        if (!q.isMcq && (mark?.feedback.isNotEmpty ?? false))
          AnswerPanel(
            label: 'Feedback',
            text: mark!.feedback,
            icon: CupertinoIcons.chat_bubble_text_fill,
            tone: AppTone.neutral,
          ),
        if (q.isMcq && outcome != _Outcome.right)
          AnswerPanel(
            label: 'Correct answer',
            text: '${String.fromCharCode(65 + q.correct)}. ${q.correctOption}',
            icon: CupertinoIcons.checkmark_circle_fill,
            tone: AppTone.info,
          ),
        if (!q.isMcq)
          AnswerPanel(
            label: 'AI answer',
            text: q.answer.isEmpty ? 'Not written yet.' : q.answer,
          ),
        if (q.explanation.isNotEmpty)
          AnswerPanel(
            label: q.isMcq ? 'Why' : 'Marking points',
            text: q.explanation,
            icon: CupertinoIcons.lightbulb,
            tone: AppTone.neutral,
          ),
      ],
    );
  }
}
