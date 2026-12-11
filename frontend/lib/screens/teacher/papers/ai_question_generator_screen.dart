import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../../core/services/api/api_client.dart';
import '../../../core/services/papers/duplicates.dart';
import '../../../core/services/papers/question_ai.dart';
import '../../../core/services/papers/question_models.dart';
import '../../../core/services/quiz/quiz_errors.dart';
import '../../../core/services/subscription/subscription_backend.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_loader.dart';
import '../../../core/widgets/ios_widgets.dart';
import '../../shared/question_widgets.dart';
import '../../shared/subscription_screens.dart';
import 'question_editor_screen.dart';

/// Opens the generator; returns the questions the teacher approved.
Future<List<QuestionItem>?> generateQuestions(
  BuildContext context, {
  QuestionDefaults defaults = const QuestionDefaults(),
  List<QuestionItem> existing = const [],
  String addLabel = 'Add to paper',
}) => pushFullScreen<List<QuestionItem>>(
  context,
  AiQuestionGeneratorScreen(
    defaults: defaults,
    existing: existing,
    addLabel: addLabel,
  ),
  fullscreenDialog: true,
);

/// The teacher's AI question generator: subject, chapter, topics, level,
/// difficulty and how many MCQs / short / long questions (no fixed cap). The
/// questions come back as suggestions to approve, edit or discard.
class AiQuestionGeneratorScreen extends StatefulWidget {
  final QuestionDefaults defaults;

  /// Questions already in the paper or bank; the AI does not repeat them.
  final List<QuestionItem> existing;

  /// Verb on the final button ("Add to paper", "Save to bank").
  final String addLabel;

  const AiQuestionGeneratorScreen({
    super.key,
    this.defaults = const QuestionDefaults(),
    this.existing = const [],
    this.addLabel = 'Add to paper',
  });

  @override
  State<AiQuestionGeneratorScreen> createState() =>
      _AiQuestionGeneratorScreenState();
}

class _AiQuestionGeneratorScreenState extends State<AiQuestionGeneratorScreen> {
  late final _subject = TextEditingController(text: widget.defaults.subject);
  late final _chapter = TextEditingController(text: widget.defaults.chapter);
  late final _topics = TextEditingController(text: widget.defaults.topic);
  late final _level = TextEditingController(text: widget.defaults.level);
  final _material = TextEditingController();
  late int _difficulty = widget.defaults.difficulty;
  int _mcqs = 10;
  int _shorts = 5;
  int _longs = 2;
  String? _formError;

  QuizCancelToken? _token;
  GenerationTicket? _ticket;
  late final _subscription = AppScope.read(context).subscription;
  int _done = 0;
  int _total = 0;

  /// Suggestions, in order; approved ones are in [_approved].
  List<QuestionItem>? _suggestions;
  final Set<String> _approved = {};

  @override
  void dispose() {
    _token?.cancel();
    _giveBack();
    for (final c in [_subject, _chapter, _topics, _level, _material]) {
      c.dispose();
    }
    super.dispose();
  }

  void _giveBack() {
    final t = _ticket;
    _ticket = null;
    if (t != null) unawaited(_subscription.releaseGeneration(t));
  }

  TopicRequest _request() => TopicRequest(
    subject: _subject.text.trim(),
    chapter: _chapter.text.trim(),
    topics: _topics.text.trim(),
    level: _level.text.trim(),
    difficulty: _difficulty,
    mcqs: _mcqs,
    shorts: _shorts,
    longs: _longs,
    material: _material.text.trim(),
  );

  Future<void> _generate({bool more = false}) async {
    final r = _request();
    if (r.subject.isEmpty) {
      setState(() => _formError = 'Enter the subject.');
      return;
    }
    if (r.chapter.isEmpty && r.topics.isEmpty && r.material.isEmpty) {
      setState(() => _formError = 'Add a chapter, topics or your notes so the questions stay on track.');
      return;
    }
    if (r.total == 0) {
      setState(() => _formError = 'Ask for at least one question.');
      return;
    }
    FocusScope.of(context).unfocus();
    final client = await teacherAiClient(context);
    if (client == null || !mounted) return;
    final token = _token = QuizCancelToken();
    setState(() {
      _formError = null;
      _done = 0;
      _total = r.total;
    });
    final sub = _subscription;
    try {
      _ticket = await sub.reserveGeneration(
        questionCount: 1,
        difficulty: r.difficulty,
        files: const [],
        questionSet: true,
      );
      if (!mounted || token.isCancelled) return _giveBack();
      final got = await TopicQuestionGenerator(client).generate(
        r,
        existing: [...widget.existing, ...?_suggestions],
        cancel: token,
        onProgress: (d, t) {
          if (mounted && !token.isCancelled) {
            setState(() {
              _done = d;
              _total = t;
            });
          }
        },
      );
      if (!mounted || token.isCancelled) return _giveBack();
      _ticket = null; // used: the questions arrived.
      final topic = r.topics.contains(',') || r.topics.contains('\n')
          ? ''
          : r.topics;
      final tagged = [
        for (final q in got) q.copyWith(topic: q.topic.isEmpty ? topic : q.topic),
      ];
      setState(() {
        _suggestions = [...?(more ? _suggestions : null), ...tagged];
        _approved.addAll(tagged.map((q) => q.id));
      });
      if (got.length < r.total) {
        AppToast.show(context, '${got.length} of ${r.total} written. Generate more for the rest.');
      }
    } on PlanLimitException catch (e) {
      _giveBack();
      if (mounted) await showPaywall(context, reason: e.message);
    } on ApiException catch (e) {
      _giveBack();
      if (mounted) {
        await showAppAlert(
          context,
          title: 'Could not start',
          message: e.network
              ? 'Check your internet connection and try again.'
              : e.message,
        );
      }
    } on QuizException catch (e) {
      _giveBack();
      if (mounted && e.kind != QuizErrorKind.cancelled) {
        await showAppAlert(context, title: 'Could not write questions', message: e.message);
      }
    } finally {
      if (mounted && identical(_token, token)) setState(() => _token = null);
    }
  }

  Future<void> _edit(QuestionItem q) async {
    final edited = await editQuestion(context, initial: q);
    if (edited == null || !mounted) return;
    setState(() {
      _suggestions = [
        for (final s in _suggestions!) s.id == q.id ? edited : s,
      ];
      _approved.add(q.id);
    });
  }

  void _discard(QuestionItem q) => setState(() {
    _suggestions = [
      for (final s in _suggestions!)
        if (s.id != q.id) s,
    ];
    _approved.remove(q.id);
  });

  Future<void> _close() async {
    if (_token != null) {
      final stop = await showAppConfirm(
        context,
        title: 'Stop writing questions?',
        confirmLabel: 'Stop',
        cancelLabel: 'Keep going',
        destructive: true,
      );
      if (!stop || !mounted) return;
      _token?.cancel();
    } else if ((_suggestions?.isNotEmpty ?? false)) {
      final leave = await showAppConfirm(
        context,
        title: 'Discard ${_suggestions!.length} suggestions?',
        message: 'Questions you have not added are lost.',
        confirmLabel: 'Discard',
        cancelLabel: 'Keep',
        destructive: true,
      );
      if (!leave || !mounted) return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  void _finish() {
    final picked = [
      for (final q in _suggestions ?? const <QuestionItem>[])
        if (_approved.contains(q.id)) q,
    ];
    Navigator.of(context).pop(picked);
  }

  @override
  Widget build(BuildContext context) {
    final busy = _token != null;
    final list = _suggestions;
    final approved = list?.where((q) => _approved.contains(q.id)).length ?? 0;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: AppFlowPage(
        title: list == null ? 'AI question generator' : 'Review questions',
        showBackButton: false,
        leading: AppNavTextButton(label: 'Close', onPressed: _close),
        bottom: busy
            ? null
            : list == null
            ? AppButton(
                label: 'Write ${_mcqs + _shorts + _longs} questions',
                icon: CupertinoIcons.sparkles,
                onPressed: _mcqs + _shorts + _longs == 0 ? null : _generate,
              )
            : AppButton(
                label: approved == 0
                    ? 'Approve questions to add them'
                    : '${widget.addLabel} · $approved',
                icon: CupertinoIcons.checkmark_alt,
                onPressed: approved == 0 ? null : _finish,
              ),
        child: busy
            ? _progress()
            : list == null
            ? _form()
            : _review(list, approved),
      ),
    );
  }

  Widget _progress() => Center(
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
              _done == 0
                  ? 'Writing questions…'
                  : 'Writing questions · $_done of $_total',
              style: AppTypography.headline,
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          SizedBox(
            width: 220,
            child: AppProgressBar(value: _total == 0 ? 0 : _done / _total),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            'Each question comes with its answer. You approve every one before it is used.',
            style: AppTypography.bodySecondary,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpacing.lg),
          AppButton(
            label: 'Stop',
            style: AppButtonStyle.plain,
            expand: false,
            onPressed: () => _token?.cancel(),
          ),
        ],
      ),
    ),
  );

  Widget _counter(String label, String hint, int value, ValueChanged<int> set) =>
      Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.md),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: AppTypography.body.copyWith(fontWeight: FontWeight.w600),
                  ),
                  Text(hint, style: AppTypography.caption),
                ],
              ),
            ),
            AppStepper(value: value, min: 0, max: 200, onChanged: set),
          ],
        ),
      );

  Widget _form() {
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.all(AppSpacing.standard),
      children: [
        Text(
          'Questions are written for your subject and chapter, each with a '
          'model answer, and checked against your paper so none repeat.',
          style: AppTypography.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.lg),
        AppTextField(
          label: 'Subject',
          placeholder: 'Physics',
          controller: _subject,
          textCapitalization: TextCapitalization.words,
          inputFormatters: [LengthLimitingTextInputFormatter(120)],
          onChanged: (_) => setState(() => _formError = null),
        ),
        const SizedBox(height: AppSpacing.md),
        AppTextField(
          label: 'Chapter',
          placeholder: 'Forces and motion',
          controller: _chapter,
          textCapitalization: TextCapitalization.sentences,
          inputFormatters: [LengthLimitingTextInputFormatter(200)],
          onChanged: (_) => setState(() => _formError = null),
        ),
        const SizedBox(height: AppSpacing.md),
        AppTextField(
          label: 'Topics (optional)',
          placeholder: 'Newton’s laws, friction, momentum',
          controller: _topics,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          inputFormatters: [LengthLimitingTextInputFormatter(500)],
          onChanged: (_) => setState(() => _formError = null),
        ),
        const SizedBox(height: AppSpacing.md),
        AppTextField(
          label: 'Class or level (optional)',
          placeholder: 'Grade 9',
          controller: _level,
          textCapitalization: TextCapitalization.words,
          inputFormatters: [LengthLimitingTextInputFormatter(120)],
        ),
        const SizedBox(height: AppSpacing.lg),
        const AppSectionTitle('Difficulty'),
        AppSegmented<int>(
          options: const {1: 'Easy', 2: 'Medium', 3: 'Hard'},
          value: _difficulty,
          onChanged: (v) => setState(() => _difficulty = v),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          TopicQuestionGenerator.difficultyRule(_difficulty),
          style: AppTypography.caption,
        ),
        const SizedBox(height: AppSpacing.lg),
        const AppSectionTitle('How many'),
        _counter('MCQs', '4 options, 1 mark each', _mcqs, (v) => setState(() => _mcqs = v)),
        _counter('Short questions', '1–3 sentence answers, 2 marks', _shorts, (v) => setState(() => _shorts = v)),
        _counter('Long questions', 'Structured answers, 5 marks', _longs, (v) => setState(() => _longs = v)),
        const SizedBox(height: AppSpacing.sm),
        AppTextField(
          label: 'Your notes or chapter text (optional)',
          placeholder: 'Paste the part of the textbook the paper covers.',
          helperText: 'The first 12,000 characters are used.',
          controller: _material,
          minLines: 3,
          maxLines: 10,
          keyboardType: TextInputType.multiline,
          inputFormatters: [LengthLimitingTextInputFormatter(20000)],
          onChanged: (_) => setState(() => _formError = null),
        ),
        if (_formError != null) ...[
          const SizedBox(height: AppSpacing.md),
          Semantics(
            liveRegion: true,
            child: Text(
              _formError!,
              style: AppTypography.caption.copyWith(color: AppColors.errorText),
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.xxl),
      ],
    );
  }

  Widget _review(List<QuestionItem> list, int approved) {
    final repeats = {
      for (final q in list)
        if (DuplicateDetector.findIn(q, widget.existing) != null) q.id,
    };
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.standard),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '$approved of ${list.length} approved',
                style: AppTypography.headline,
              ),
            ),
            AppNavTextButton(
              label: approved == list.length ? 'Approve none' : 'Approve all',
              onPressed: () => setState(() {
                if (approved == list.length) {
                  _approved.clear();
                } else {
                  _approved.addAll(list.map((q) => q.id));
                }
              }),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Tick the questions to keep. Edit any of them first, or discard the ones you don’t want.',
          style: AppTypography.caption,
        ),
        const SizedBox(height: AppSpacing.md),
        if (list.isEmpty)
          const AppEmptyState(
            icon: CupertinoIcons.tray,
            title: 'Nothing left to review',
            message: 'Generate more questions below.',
          ),
        for (var i = 0; i < list.length; i++)
          QuestionView(
            key: ValueKey(list[i].id),
            number: i + 1,
            q: list[i],
            reveal: true,
            pills: [
              if (repeats.contains(list[i].id))
                const AppPill('Similar exists', tone: AppTone.warning),
            ],
            trailing: _ApproveBox(
              value: _approved.contains(list[i].id),
              onChanged: (v) => setState(() {
                if (v) {
                  _approved.add(list[i].id);
                } else {
                  _approved.remove(list[i].id);
                }
              }),
            ),
            children: [
              if (!list[i].isMcq && list[i].answer.isNotEmpty)
                AnswerPanel(label: 'Model answer', text: list[i].answer),
              if (list[i].explanation.isNotEmpty)
                AnswerPanel(
                  label: list[i].isMcq ? 'Explanation' : 'Marking points',
                  text: list[i].explanation,
                  icon: CupertinoIcons.lightbulb,
                  tone: AppTone.neutral,
                ),
              Row(
                children: [
                  Expanded(
                    child: AppButton(
                      label: 'Edit',
                      icon: CupertinoIcons.pencil,
                      style: AppButtonStyle.outline,
                      height: 40,
                      onPressed: () => _edit(list[i]),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: AppButton(
                      label: 'Discard',
                      icon: CupertinoIcons.trash,
                      style: AppButtonStyle.plain,
                      height: 40,
                      onPressed: () => _discard(list[i]),
                    ),
                  ),
                ],
              ),
            ],
          ),
        const SizedBox(height: AppSpacing.sm),
        AppButton(
          label: 'Generate ${_mcqs + _shorts + _longs} more',
          icon: CupertinoIcons.sparkles,
          style: AppButtonStyle.tinted,
          onPressed: () => _generate(more: true),
        ),
        const SizedBox(height: AppSpacing.sm),
        AppButton(
          label: 'Change topic or counts',
          style: AppButtonStyle.plain,
          onPressed: () async {
            if (approved > 0) {
              final ok = await showAppConfirm(
                context,
                title: 'Start over?',
                message: 'The current suggestions are discarded.',
                confirmLabel: 'Start over',
                destructive: true,
              );
              if (!ok || !mounted) return;
            }
            setState(() {
              _suggestions = null;
              _approved.clear();
            });
          },
        ),
        const SizedBox(height: AppSpacing.xxl),
      ],
    );
  }
}

/// Round tick box for approving a suggestion.
class _ApproveBox extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  const _ApproveBox({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      checked: value,
      button: true,
      label: 'Approve',
      excludeSemantics: true,
      child: AppTap(
        onTap: () => onChanged(!value),
        child: SizedBox(
          width: 44,
          height: 32,
          child: Align(
            alignment: Alignment.topRight,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: value ? AppColors.primary : null,
                border: value
                    ? null
                    : Border.all(color: AppColors.textMuted, width: 1.5),
              ),
              child: value
                  ? const Icon(
                      CupertinoIcons.checkmark_alt,
                      size: 16,
                      color: CupertinoColors.white,
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
