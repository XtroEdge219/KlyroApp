import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../../core/services/papers/question_ai.dart';
import '../../../core/services/papers/question_models.dart';
import '../../../core/services/quiz/ai_client.dart';
import '../../../core/services/quiz/quiz_errors.dart';
import '../../../core/services/quiz/quiz_services.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ios_widgets.dart';
import '../../shared/question_widgets.dart';

/// The AI client, or null after telling the teacher how to get one.
Future<AiClient?> teacherAiClient(BuildContext context) async {
  final client = QuizServicesScope.read(context).buildAiClient();
  if (client == null && context.mounted) {
    await showAppAlert(
      context,
      title: 'AI isn’t available',
      message: 'Sign in to a StudyBuddy account to use the AI tools.',
    );
  }
  return client;
}

/// Where a new question belongs (prefilled in the editor).
class QuestionDefaults {
  final String subject;
  final String chapter;
  final String topic;
  final int difficulty;
  final String level;
  const QuestionDefaults({
    this.subject = '',
    this.chapter = '',
    this.topic = '',
    this.difficulty = 2,
    this.level = '',
  });
}

/// Opens the editor; returns the saved question, or null when cancelled.
Future<QuestionItem?> editQuestion(
  BuildContext context, {
  QuestionItem? initial,
  QuestionType type = QuestionType.mcq,
  QuestionDefaults defaults = const QuestionDefaults(),
}) => pushFullScreen<QuestionItem>(
  context,
  QuestionEditorScreen(initial: initial, type: type, defaults: defaults),
  fullscreenDialog: true,
);

/// Write or edit one MCQ, short or long question by hand. "Improve with AI"
/// shows a suggestion next to the teacher's version; nothing changes until
/// the teacher taps "Use this".
class QuestionEditorScreen extends StatefulWidget {
  final QuestionItem? initial;
  final QuestionType type;
  final QuestionDefaults defaults;

  const QuestionEditorScreen({
    super.key,
    this.initial,
    this.type = QuestionType.mcq,
    this.defaults = const QuestionDefaults(),
  });

  /// Server limits (`/api/bank`, `/api/papers`).
  static const maxText = 4000;
  static const maxAnswer = 8000;
  static const maxLabel = 200;
  static const maxSubject = 120;

  @override
  State<QuestionEditorScreen> createState() => _QuestionEditorScreenState();
}

class _QuestionEditorScreenState extends State<QuestionEditorScreen> {
  late QuestionType _type;
  late int _difficulty;
  late int _marks;
  late int _correct;
  late final TextEditingController _text;
  late final List<TextEditingController> _options;
  late final TextEditingController _answer;
  late final TextEditingController _explanation;
  late final TextEditingController _subject;
  late final TextEditingController _chapter;
  late final TextEditingController _topic;
  bool _marksEdited = false;
  String? _error;

  QuestionItem? _suggestion;
  bool _improving = false;

  bool get _isNew => widget.initial == null;

  @override
  void initState() {
    super.initState();
    final q = widget.initial;
    final d = widget.defaults;
    _type = q?.type ?? widget.type;
    _difficulty = q?.difficulty ?? d.difficulty;
    _marks = q?.effectiveMarks ?? _type.defaultMarks;
    _marksEdited = q != null;
    _correct = q?.correct ?? 0;
    _text = TextEditingController(text: q?.text ?? '');
    _options = [
      for (var i = 0; i < 4; i++)
        TextEditingController(
          text: q != null && i < q.options.length ? q.options[i] : '',
        ),
    ];
    _answer = TextEditingController(text: q?.answer ?? '');
    _explanation = TextEditingController(text: q?.explanation ?? '');
    _subject = TextEditingController(text: q?.subject ?? d.subject);
    _chapter = TextEditingController(text: q?.chapter ?? d.chapter);
    _topic = TextEditingController(text: q?.topic ?? d.topic);
  }

  @override
  void dispose() {
    for (final c in [
      _text,
      ..._options,
      _answer,
      _explanation,
      _subject,
      _chapter,
      _topic,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  /// The question as typed, or null with [_error] set.
  QuestionItem? _build({bool validate = true}) {
    final text = _text.text.trim();
    final options = [for (final o in _options) o.text.trim()];
    // Empty trailing options are dropped (True/False needs only two).
    while (options.isNotEmpty && options.last.isEmpty) {
      options.removeLast();
    }
    if (validate) {
      String? problem;
      if (text.length < 5) {
        problem = 'Write the question first.';
      } else if (_type == QuestionType.mcq) {
        if (options.length < 2 || options.any((o) => o.isEmpty)) {
          problem = 'Fill in at least options A and B, with no gaps.';
        } else if (options.map((o) => o.toLowerCase()).toSet().length !=
            options.length) {
          problem = 'Two options are the same.';
        } else if (_correct >= options.length) {
          problem = 'Tap the letter of the correct option.';
        }
      }
      if (problem != null) {
        setState(() => _error = problem);
        return null;
      }
    }
    final base = widget.initial;
    return QuestionItem(
      id: base?.id ?? newQuestionId(),
      type: _type,
      text: text,
      options: _type == QuestionType.mcq ? options : const [],
      correct: _type == QuestionType.mcq
          ? _correct.clamp(0, (options.length - 1).clamp(0, 3))
          : 0,
      answer: _type == QuestionType.mcq ? '' : _answer.text.trim(),
      explanation: _explanation.text.trim(),
      subject: _subject.text.trim(),
      chapter: _chapter.text.trim(),
      topic: _topic.text.trim(),
      difficulty: _difficulty,
      marks: _marks,
      fromAi: base?.fromAi ?? false,
      chunk: base?.chunk ?? -1,
    );
  }

  void _save() {
    final q = _build();
    if (q == null) return;
    Navigator.of(context).pop(q);
  }

  Future<void> _cancel() async {
    final current = _build(validate: false);
    final changed =
        current != null &&
        (_isNew
            ? current.text.isNotEmpty
            : current.toJson().toString() != widget.initial!.toJson().toString());
    if (changed) {
      final discard = await showAppConfirm(
        context,
        title: 'Discard changes?',
        confirmLabel: 'Discard',
        cancelLabel: 'Keep editing',
        destructive: true,
      );
      if (!discard || !mounted) return;
    }
    Navigator.of(context).pop();
  }

  Future<void> _improve() async {
    final current = _build();
    if (current == null) return;
    final instruction = await showTextPrompt(
      context,
      title: 'Improve with AI',
      label: 'What should change? (optional)',
      placeholder: 'e.g. make it harder, simpler words, add a diagram reference',
      action: 'Improve',
      maxLength: 300,
      maxLines: 3,
      allowEmpty: true,
    );
    if (instruction == null || !mounted) return;
    final client = await teacherAiClient(context);
    if (client == null || !mounted) return;
    setState(() {
      _improving = true;
      _suggestion = null;
    });
    try {
      final better = await QuestionImprover(client).improve(
        current,
        instruction: instruction,
        level: widget.defaults.level,
      );
      if (mounted) setState(() => _suggestion = better);
    } on QuizException catch (e) {
      if (mounted) {
        await showAppAlert(context, title: 'Could not improve', message: e.message);
      }
    } finally {
      if (mounted) setState(() => _improving = false);
    }
  }

  void _useSuggestion() {
    final s = _suggestion;
    if (s == null) return;
    setState(() {
      _text.text = s.text;
      if (s.isMcq) {
        for (var i = 0; i < 4; i++) {
          _options[i].text = i < s.options.length ? s.options[i] : '';
        }
        _correct = s.correct;
      } else {
        _answer.text = s.answer;
      }
      _explanation.text = s.explanation;
      if (_topic.text.trim().isEmpty) _topic.text = s.topic;
      _suggestion = null;
      _error = null;
    });
    AppToast.show(context, 'Suggestion applied');
  }

  @override
  Widget build(BuildContext context) {
    final limit = LengthLimitingTextInputFormatter(QuestionEditorScreen.maxText);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: AppFlowPage(
        title: _isNew ? 'New question' : 'Edit question',
        showBackButton: false,
        leading: AppNavTextButton(label: 'Cancel', onPressed: _cancel),
        trailing: AppNavTextButton(label: 'Save', bold: true, onPressed: _save),
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.all(AppSpacing.standard),
          children: [
            if (_isNew) ...[
              AppSegmented<QuestionType>(
                options: {for (final t in QuestionType.values) t: t.shortLabel},
                value: _type,
                onChanged: (t) => setState(() {
                  _type = t;
                  if (!_marksEdited) _marks = t.defaultMarks;
                  _suggestion = null;
                  _error = null;
                }),
              ),
              const SizedBox(height: AppSpacing.standard),
            ],
            AppTextField(
              label: 'Question',
              placeholder: switch (_type) {
                QuestionType.mcq => 'Which gas do plants take in for photosynthesis?',
                QuestionType.short => 'Define osmosis.',
                QuestionType.long => 'Explain how the heart pumps blood around the body.',
              },
              controller: _text,
              minLines: 2,
              maxLines: 8,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              inputFormatters: [limit],
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            const SizedBox(height: AppSpacing.standard),
            if (_type == QuestionType.mcq) ..._mcqFields() else ..._writtenFields(),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  style: AppTypography.caption.copyWith(color: AppColors.errorText),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            _suggestionArea(),
            const SizedBox(height: AppSpacing.lg),
            const AppSectionTitle('Marks and difficulty'),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Marks',
                    style: AppTypography.body.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                AppStepper(
                  value: _marks,
                  min: 1,
                  max: 100,
                  format: (v) => marksLabel(v),
                  onChanged: (v) => setState(() {
                    _marks = v;
                    _marksEdited = true;
                  }),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            AppSegmented<int>(
              options: const {1: 'Easy', 2: 'Medium', 3: 'Hard'},
              value: _difficulty,
              onChanged: (v) => setState(() => _difficulty = v),
            ),
            const SizedBox(height: AppSpacing.lg),
            const AppSectionTitle('Where it belongs'),
            AppTextField(
              label: 'Subject',
              placeholder: 'Biology',
              controller: _subject,
              textCapitalization: TextCapitalization.words,
              inputFormatters: [
                LengthLimitingTextInputFormatter(QuestionEditorScreen.maxSubject),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            AppTextField(
              label: 'Chapter',
              placeholder: 'Transport in plants',
              controller: _chapter,
              textCapitalization: TextCapitalization.sentences,
              inputFormatters: [
                LengthLimitingTextInputFormatter(QuestionEditorScreen.maxLabel),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            AppTextField(
              label: 'Topic',
              placeholder: 'Osmosis',
              controller: _topic,
              textCapitalization: TextCapitalization.sentences,
              inputFormatters: [
                LengthLimitingTextInputFormatter(QuestionEditorScreen.maxLabel),
              ],
            ),
            const SizedBox(height: AppSpacing.xxl),
          ],
        ),
      ),
    );
  }

  List<Widget> _mcqFields() => [
    Text(
      'Options · tap a letter to mark the correct answer',
      style: AppTypography.caption,
    ),
    const SizedBox(height: AppSpacing.sm),
    for (var i = 0; i < 4; i++)
      Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              button: true,
              selected: _correct == i,
              label: 'Option ${String.fromCharCode(65 + i)} is correct',
              excludeSemantics: true,
              child: AppTap(
                onTap: () => setState(() {
                  _correct = i;
                  _error = null;
                }),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _correct == i
                        ? AppColors.primary
                        : AppColors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(AppRadius.button),
                  ),
                  child: _correct == i
                      ? const Icon(
                          CupertinoIcons.checkmark_alt,
                          color: CupertinoColors.white,
                          size: 20,
                        )
                      : Text(
                          String.fromCharCode(65 + i),
                          style: AppTypography.headline.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: AppTextField(
                placeholder: i < 2 ? 'Option ${String.fromCharCode(65 + i)}' : 'Option ${String.fromCharCode(65 + i)} (optional)',
                controller: _options[i],
                maxLines: 3,
                textCapitalization: TextCapitalization.sentences,
                inputFormatters: [LengthLimitingTextInputFormatter(500)],
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
              ),
            ),
          ],
        ),
      ),
    const SizedBox(height: AppSpacing.sm),
    AppTextField(
      label: 'Explanation (optional)',
      placeholder: 'Why the answer is right, shown in the answer key.',
      controller: _explanation,
      minLines: 2,
      maxLines: 6,
      textCapitalization: TextCapitalization.sentences,
      inputFormatters: [LengthLimitingTextInputFormatter(QuestionEditorScreen.maxText)],
    ),
  ];

  List<Widget> _writtenFields() => [
    AppTextField(
      label: 'Model answer',
      placeholder: _type == QuestionType.long
          ? 'The key points a full-marks answer covers.'
          : 'The expected answer in one to three sentences.',
      helperText: 'Leave empty to have the AI write it with the answer key.',
      controller: _answer,
      minLines: _type == QuestionType.long ? 5 : 3,
      maxLines: 16,
      keyboardType: TextInputType.multiline,
      textCapitalization: TextCapitalization.sentences,
      inputFormatters: [LengthLimitingTextInputFormatter(QuestionEditorScreen.maxAnswer)],
    ),
    const SizedBox(height: AppSpacing.md),
    AppTextField(
      label: 'Marking points (optional)',
      placeholder: '1 mark for the definition, 1 for an example…',
      controller: _explanation,
      minLines: 2,
      maxLines: 8,
      keyboardType: TextInputType.multiline,
      textCapitalization: TextCapitalization.sentences,
      inputFormatters: [LengthLimitingTextInputFormatter(QuestionEditorScreen.maxText)],
    ),
  ];

  Widget _suggestionArea() {
    if (_improving) {
      return const AppButton(
        label: 'Improving…',
        style: AppButtonStyle.outline,
        loading: true,
        onPressed: null,
      );
    }
    final s = _suggestion;
    if (s == null) {
      return AppButton(
        label: 'Improve with AI',
        icon: CupertinoIcons.sparkles,
        style: AppButtonStyle.outline,
        onPressed: _improve,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AppSectionTitle('AI suggestion'),
        QuestionView(
          number: 1,
          q: s,
          reveal: true,
          pills: const [AppPill('Suggestion', tone: AppTone.info)],
          children: [
            if (!s.isMcq && s.answer.isNotEmpty)
              AnswerPanel(label: 'Model answer', text: s.answer),
            if (s.explanation.isNotEmpty)
              AnswerPanel(
                label: s.isMcq ? 'Explanation' : 'Marking points',
                text: s.explanation,
                icon: CupertinoIcons.lightbulb,
                tone: AppTone.neutral,
              ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: AppButton(
                label: 'Discard',
                style: AppButtonStyle.outline,
                onPressed: () => setState(() => _suggestion = null),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: AppButton(
                label: 'Use this',
                icon: CupertinoIcons.checkmark_alt,
                onPressed: _useSuggestion,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
