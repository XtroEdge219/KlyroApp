import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../../core/services/papers/duplicates.dart';
import '../../../core/services/papers/paper_pdf.dart';
import '../../../core/services/papers/question_ai.dart';
import '../../../core/services/papers/question_models.dart';
import '../../../core/services/quiz/quiz_errors.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ios_widgets.dart';
import '../../shared/question_widgets.dart';
import '../../student/ai_quiz/ai_quiz_widgets.dart' show QuizGlassCard;
import 'ai_question_generator_screen.dart';
import 'answer_check_screen.dart';
import 'question_bank_screen.dart';
import 'question_editor_screen.dart';

/// Section letter of [t] in [p] ("A" for the first section present).
String sectionLetter(QuestionPaper p, QuestionType t) =>
    String.fromCharCode(65 + p.sections.indexOf(t));

/// Items grouped MCQ → short → long, keeping their order within each type.
List<QuestionItem> paperOrder(Iterable<QuestionItem> items) => [
  for (final t in QuestionType.values) ...ofType(items, t),
];

/// Builds one question paper: header details, MCQ / short / long sections,
/// marks per question with an automatic total, duplicate warnings, AI
/// generation, an AI answer key, and separate paper / answer key PDFs.
/// Every change is saved straight away.
class PaperEditorScreen extends StatefulWidget {
  final String paperId;
  const PaperEditorScreen({super.key, required this.paperId});

  @override
  State<PaperEditorScreen> createState() => _PaperEditorScreenState();
}

class _PaperEditorScreenState extends State<PaperEditorScreen> {
  QuizCancelToken? _keying;
  int _keyDone = 0;
  int _keyTotal = 0;
  bool _exporting = false;

  @override
  void dispose() {
    _keying?.cancel();
    super.dispose();
  }

  QuestionPaper? get _paper => AppScope.read(context).paperById(widget.paperId);

  QuestionPaper _save(QuestionPaper p) =>
      AppScope.read(context).savePaper(p.copyWith(items: paperOrder(p.items)));

  QuestionDefaults _defaults(QuestionPaper p) => QuestionDefaults(
    subject: p.subject,
    chapter: p.chapter,
    level: p.grade,
  );

  /// Adds [items], warning about ones that repeat the paper.
  Future<void> _addItems(List<QuestionItem> items) async {
    final p = _paper;
    if (p == null || items.isEmpty) return;
    var fresh = DuplicateDetector.dedupe(items, existing: p.items);
    final repeats = items.length - fresh.length;
    if (repeats > 0) {
      final keepAll = await showAppConfirm(
        context,
        title: '$repeats question${repeats == 1 ? ' is' : 's are'} already in the paper',
        message: 'Skip the repeats, or add them anyway?',
        confirmLabel: 'Add anyway',
        cancelLabel: 'Skip repeats',
      );
      if (!mounted) return;
      if (keepAll) fresh = items;
    }
    if (fresh.isEmpty) return;
    _save(p.copyWith(items: [...p.items, ...fresh]));
    AppToast.show(
      context,
      fresh.length == 1 ? 'Question added' : '${fresh.length} questions added',
    );
  }

  Future<void> _addMenu() async {
    final p = _paper;
    if (p == null) return;
    final pick = await showAppActionSheet(
      context,
      title: 'Add questions',
      actions: const [
        'Write an MCQ',
        'Write a short question',
        'Write a long question',
        'Generate with AI',
        'From the question bank',
      ],
    );
    if (pick == null || !mounted) return;
    switch (pick) {
      case 0 || 1 || 2:
        final q = await editQuestion(
          context,
          type: QuestionType.values[pick],
          defaults: _defaults(p),
        );
        if (q != null && mounted) await _addItems([q]);
      case 3:
        final got = await generateQuestions(
          context,
          defaults: _defaults(p),
          existing: p.items,
        );
        if (got != null && mounted) await _addItems(got);
      default:
        final got = await pickFromBank(
          context,
          subject: p.subject,
          inPaper: p.items,
        );
        if (got == null || !mounted) return;
        // The paper keeps its own copies, so bank edits never change it.
        await _addItems([for (final q in got) q.copyWith(id: newQuestionId())]);
    }
  }

  Future<void> _questionMenu(QuestionItem q) async {
    final p = _paper;
    if (p == null) return;
    final ofSameType = ofType(p.items, q.type);
    final at = ofSameType.indexWhere((e) => e.id == q.id);
    final labels = [
      'Edit or improve with AI',
      if (at > 0) 'Move up',
      if (at < ofSameType.length - 1) 'Move down',
      'Save to question bank',
      'Remove from paper',
    ];
    final pick = await showAppActionSheet(
      context,
      actions: labels,
      destructive: {labels.length - 1},
    );
    if (pick == null || !mounted) return;
    final state = AppScope.read(context);
    switch (labels[pick]) {
      case 'Edit or improve with AI':
        final edited = await editQuestion(context, initial: q, defaults: _defaults(p));
        if (edited == null || !mounted) return;
        final latest = _paper!;
        _save(latest.copyWith(items: [
          for (final e in latest.items) e.id == q.id ? edited : e,
        ]));
      case 'Move up' || 'Move down':
        final other = ofSameType[labels[pick] == 'Move up' ? at - 1 : at + 1];
        final items = [...p.items];
        final i = items.indexWhere((e) => e.id == q.id);
        final j = items.indexWhere((e) => e.id == other.id);
        items[i] = other;
        items[j] = q;
        _save(p.copyWith(items: items));
      case 'Save to question bank':
        final twin = DuplicateDetector.findIn(q, state.bank);
        if (twin != null) {
          AppToast.show(context, 'Already in your question bank');
          return;
        }
        state.saveToBank([
          q.copyWith(
            id: newQuestionId(),
            subject: q.subject.isEmpty ? p.subject : null,
            chapter: q.chapter.isEmpty ? p.chapter : null,
          ),
        ]);
        AppToast.show(context, 'Saved to the question bank');
      default:
        _save(p.copyWith(items: [
          for (final e in p.items)
            if (e.id != q.id) e,
        ]));
        AppToast.show(context, 'Question removed');
    }
  }

  Future<void> _sectionMarks(QuestionType t) async {
    final p = _paper;
    if (p == null) return;
    final current = ofType(p.items, t).first.effectiveMarks;
    var value = current;
    final ok = await showAppSheet<bool>(
      context,
      title: 'Marks per ${t.label.toLowerCase()}',
      doneLabel: 'Apply',
      onDone: null,
      builder: (sheet) => StatefulBuilder(
        builder: (context, set) => Padding(
          padding: const EdgeInsets.all(AppSpacing.standard),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Every question in Section ${sectionLetter(p, t)} gets the same marks.',
                style: AppTypography.bodySecondary,
              ),
              const SizedBox(height: AppSpacing.standard),
              Center(
                child: AppStepper(
                  value: value,
                  min: 1,
                  max: 100,
                  format: (v) => marksLabel(v),
                  onChanged: (v) => set(() => value = v),
                ),
              ),
              const SizedBox(height: AppSpacing.standard),
              AppButton(
                label: 'Apply to ${ofType(p.items, t).length} questions',
                onPressed: () => Navigator.of(sheet).pop(true),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final latest = _paper!;
    _save(latest.copyWith(items: [
      for (final q in latest.items) q.type == t ? q.copyWith(marks: value) : q,
    ]));
  }

  void _removeRepeats(List<List<QuestionItem>> groups) {
    final p = _paper;
    if (p == null) return;
    final drop = {
      for (final g in groups)
        for (final q in g.skip(1)) q.id,
    };
    _save(p.copyWith(items: [
      for (final q in p.items)
        if (!drop.contains(q.id)) q,
    ]));
    AppToast.show(context, '${drop.length} repeats removed');
  }

  void _organize() {
    final p = _paper;
    if (p == null) return;
    // Easy → hard inside each section, then by topic so related questions sit together.
    final sorted = [
      for (final t in QuestionType.values)
        ...(ofType(p.items, t).asMap().entries.toList()..sort((a, b) {
              final d = a.value.difficulty.compareTo(b.value.difficulty);
              if (d != 0) return d;
              final c = a.value.topic.toLowerCase().compareTo(b.value.topic.toLowerCase());
              return c != 0 ? c : a.key.compareTo(b.key);
            }))
            .map((e) => e.value),
    ];
    _save(p.copyWith(items: sorted));
    AppToast.show(context, 'Sorted easy to hard in each section');
  }

  Future<void> _writeKey() async {
    final p = _paper;
    if (p == null) return;
    final client = await teacherAiClient(context);
    if (client == null || !mounted) return;
    final token = _keying = QuizCancelToken();
    setState(() {
      _keyDone = 0;
      _keyTotal = p.items.where((q) => !q.hasAnswer).length;
    });
    try {
      final items = await QuestionSolver(client).solve(
        p.items,
        subject: p.subject,
        level: p.grade,
        concurrency: AppScope.read(context).subscription.limits.priorityAi ? 4 : 2,
        cancel: token,
        onProgress: (d, t) {
          if (mounted && !token.isCancelled) {
            setState(() {
              _keyDone = d;
              _keyTotal = t;
            });
          }
        },
      );
      if (!mounted || token.isCancelled) return;
      final byId = {for (final q in items) q.id: q};
      final latest = _paper!;
      _save(latest.copyWith(items: [
        for (final q in latest.items)
          q.hasAnswer ? q : (byId[q.id] ?? q),
      ]));
      final missing = _paper!.items.where((q) => !q.hasAnswer).length;
      AppToast.show(
        context,
        missing == 0 ? 'Answer key ready' : '$missing answers still missing',
      );
    } on QuizException catch (e) {
      if (mounted && e.kind != QuizErrorKind.cancelled) {
        await showAppAlert(context, title: 'Could not write the answer key', message: e.message);
      }
    } finally {
      if (mounted && identical(_keying, token)) setState(() => _keying = null);
    }
  }

  Future<void> _download() async {
    final p = _paper;
    if (p == null || _exporting) return;
    if (p.items.isEmpty) {
      await showAppAlert(
        context,
        title: 'The paper is empty',
        message: 'Add questions before downloading.',
      );
      return;
    }
    final missing = p.items.where((q) => !q.hasAnswer).length;
    final pick = await showAppActionSheet(
      context,
      title: 'Download PDF',
      message: missing == 0
          ? 'The paper and its answer key are separate files.'
          : '$missing written answers are missing from the answer key.',
      actions: const ['Question paper', 'Answer key'],
    );
    if (pick == null || !mounted) return;
    final (Future<Uint8List> Function() build, String suffix) = pick == 0
        ? (() => PaperPdf.questionPaper(p), '')
        : (() => PaperPdf.answerKey(p), 'Answer key');
    setState(() => _exporting = true);
    await exportPdf(context, build: build, fileName: PaperPdf.fileName(p.title, suffix));
    if (mounted) setState(() => _exporting = false);
  }

  Future<void> _more() async {
    final p = _paper;
    if (p == null) return;
    final labels = [
      'Edit paper details',
      p.status == PaperStatus.ready ? 'Mark as draft' : 'Mark as ready',
      if (p.items.length > 1) 'Sort easy to hard',
      if (p.items.isNotEmpty) 'Save all to question bank',
      if (p.items.isNotEmpty) 'Check a student’s answers',
      'Duplicate paper',
      'Delete paper',
    ];
    final pick = await showAppActionSheet(
      context,
      title: p.title,
      actions: labels,
      destructive: {labels.length - 1},
    );
    if (pick == null || !mounted) return;
    final state = AppScope.read(context);
    switch (labels[pick]) {
      case 'Edit paper details':
        await _editDetails();
      case 'Mark as ready':
        final missing = p.items.where((q) => !q.hasAnswer).length;
        if (p.items.isEmpty) {
          await showAppAlert(context, title: 'Add questions first');
          return;
        }
        if (missing > 0) {
          final go = await showAppConfirm(
            context,
            title: '$missing answers missing',
            message: 'The answer key is incomplete. Mark the paper ready anyway?',
            confirmLabel: 'Mark ready',
          );
          if (!go || !mounted) return;
        }
        _save(p.copyWith(status: PaperStatus.ready));
      case 'Mark as draft':
        _save(p.copyWith(status: PaperStatus.draft));
      case 'Sort easy to hard':
        _organize();
      case 'Save all to question bank':
        final fresh = [
          for (final q in p.items)
            if (DuplicateDetector.findIn(q, state.bank) == null)
              q.copyWith(
                id: newQuestionId(),
                subject: q.subject.isEmpty ? p.subject : null,
                chapter: q.chapter.isEmpty ? p.chapter : null,
              ),
        ];
        state.saveToBank(fresh);
        AppToast.show(
          context,
          fresh.isEmpty
              ? 'Every question is already in the bank'
              : '${fresh.length} questions saved to the bank',
        );
      case 'Check a student’s answers':
        await pushPage(context, AnswerCheckScreen(paperId: p.id));
      case 'Duplicate paper':
        final copy = state.savePaper(
          QuestionPaper(
            id: state.newId('pp'),
            title: _clip('${p.title} (copy)', 300),
            subject: p.subject,
            grade: p.grade,
            chapter: p.chapter,
            schoolName: p.schoolName,
            durationMinutes: p.durationMinutes,
            instructions: p.instructions,
            items: [for (final q in p.items) q.copyWith(id: newQuestionId())],
            createdAt: DateTime.now(),
          ),
        );
        if (!mounted) return;
        Navigator.of(context).pushReplacement(
          CupertinoPageRoute<void>(
            builder: (_) => PaperEditorScreen(paperId: copy.id),
          ),
        );
      default:
        final ok = await showAppConfirm(
          context,
          title: 'Delete “${p.title}”?',
          message: 'The paper and its ${p.items.length} questions are removed. '
              'Questions saved to the bank stay there.',
          confirmLabel: 'Delete',
          destructive: true,
        );
        if (!ok || !mounted) return;
        _keying?.cancel();
        state.deletePaper(p.id);
        Navigator.of(context).pop();
    }
  }

  Future<void> _editDetails() async {
    final p = _paper;
    if (p == null) return;
    final updated = await pushFullScreen<QuestionPaper>(
      context,
      PaperDetailsScreen(paper: p),
      fullscreenDialog: true,
    );
    if (updated != null && mounted) _save(updated);
  }

  @override
  Widget build(BuildContext context) {
    final p = AppScope.of(context).paperById(widget.paperId);
    if (p == null) {
      return const AppPage(
        title: 'Paper',
        children: [
          AppEmptyState(
            icon: CupertinoIcons.trash,
            title: 'This paper was deleted',
            message: 'Go back to your papers.',
          ),
        ],
      );
    }
    final groups = DuplicateDetector.groups(p.items);
    final missing = p.items.where((q) => !q.hasAnswer).length;
    var number = 0;

    return AppPage(
      title: 'Paper builder',
      largeTitle: false,
      trailing: AppNavIconButton(
        icon: CupertinoIcons.ellipsis_circle,
        semanticLabel: 'More',
        onPressed: _more,
      ),
      bottom: Row(
        children: [
          Expanded(
            flex: 3,
            child: AppButton(
              label: 'Add questions',
              icon: CupertinoIcons.plus,
              onPressed: _addMenu,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            flex: 2,
            child: AppButton(
              label: 'PDF',
              icon: CupertinoIcons.arrow_down_doc_fill,
              style: AppButtonStyle.tinted,
              loading: _exporting,
              onPressed: _exporting ? null : _download,
            ),
          ),
        ],
      ),
      children: [
        _PaperHeader(paper: p, onEdit: _editDetails),
        const SizedBox(height: AppSpacing.md),
        _MarksSummary(paper: p),
        if (groups.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          AnswerPanel(
            label: 'Possible duplicates',
            text: [
              for (final g in groups)
                'Q${[for (final q in g) p.items.indexWhere((e) => e.id == q.id) + 1].join(', Q')} '
                    'ask nearly the same thing.',
            ].join('\n'),
            icon: CupertinoIcons.square_on_square,
            tone: AppTone.warning,
            trailing: CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(44, 28),
              onPressed: () => _removeRepeats(groups),
              child: Text(
                'Remove repeats',
                style: AppTypography.caption.copyWith(
                  color: AppColors.amberBadgeText,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
        if (p.items.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          _keyCard(p, missing),
        ],
        const SizedBox(height: AppSpacing.lg),
        if (p.items.isEmpty)
          AppEmptyState(
            icon: CupertinoIcons.doc_text,
            title: 'No questions yet',
            message:
                'Write MCQs, short and long questions yourself, generate them '
                'with AI from a chapter or topic, or pick them from your bank.',
            actionLabel: 'Add questions',
            onAction: _addMenu,
          ),
        for (final t in p.sections) ...[
          AppSectionTitle(
            'Section ${sectionLetter(p, t)} · ${t.sectionTitle}',
            actionLabel: 'Marks',
            onAction: () => _sectionMarks(t),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Text(
              '${ofType(p.items, t).length} questions · ${marksLabel(p.marksOf(t))}',
              style: AppTypography.caption,
            ),
          ),
          for (final q in ofType(p.items, t))
            QuestionView(
              key: ValueKey(q.id),
              number: ++number,
              q: q,
              reveal: true,
              pills: [if (q.fromAi) const AppPill('AI')],
              trailing: AppNavIconButton(
                icon: CupertinoIcons.ellipsis,
                semanticLabel: 'Options for question $number',
                onPressed: () => _questionMenu(q),
              ),
              children: [
                if (!q.isMcq)
                  AnswerPanel(
                    label: 'Answer key',
                    text: q.answer.isEmpty ? 'Not written yet.' : q.answer,
                    tone: q.answer.isEmpty ? AppTone.neutral : AppTone.info,
                  ),
              ],
            ),
          const SizedBox(height: AppSpacing.md),
        ],
        const SizedBox(height: AppSpacing.xl),
      ],
    );
  }

  Widget _keyCard(QuestionPaper p, int missing) {
    if (_keying != null) {
      return QuizGlassCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                _keyTotal == 0
                    ? 'Writing the answer key…'
                    : 'Writing the answer key · $_keyDone of $_keyTotal',
                style: AppTypography.headline,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            AppProgressBar(value: _keyTotal == 0 ? 0 : _keyDone / _keyTotal),
            const SizedBox(height: AppSpacing.sm),
            AppButton(
              label: 'Stop',
              style: AppButtonStyle.plain,
              height: 40,
              onPressed: () {
                _keying?.cancel();
                setState(() => _keying = null);
              },
            ),
          ],
        ),
      );
    }
    return QuizGlassCard(
      child: Row(
        children: [
          Icon(
            missing == 0
                ? CupertinoIcons.checkmark_seal_fill
                : CupertinoIcons.doc_text_search,
            color: missing == 0 ? AppColors.primary : AppColors.warning,
            size: 26,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  missing == 0 ? 'Answer key complete' : 'Answer key',
                  style: AppTypography.headline,
                ),
                Text(
                  missing == 0
                      ? 'Download it as its own PDF.'
                      : '$missing written answer${missing == 1 ? '' : 's'} missing.',
                  style: AppTypography.caption,
                ),
              ],
            ),
          ),
          if (missing > 0)
            AppButton(
              label: 'Write with AI',
              icon: CupertinoIcons.sparkles,
              style: AppButtonStyle.tinted,
              expand: false,
              height: 40,
              onPressed: _writeKey,
            ),
        ],
      ),
    );
  }
}

String _clip(String s, int max) => s.length <= max ? s : s.substring(0, max).trim();

class _PaperHeader extends StatelessWidget {
  final QuestionPaper paper;
  final VoidCallback onEdit;
  const _PaperHeader({required this.paper, required this.onEdit});

  @override
  Widget build(BuildContext context) {
    final meta = [
      if (paper.subject.isNotEmpty) paper.subject,
      if (paper.grade.isNotEmpty) paper.grade,
      if (paper.chapter.isNotEmpty) paper.chapter,
    ].join(' · ');
    return QuizGlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (paper.schoolName.isNotEmpty)
                      Text(
                        paper.schoolName.toUpperCase(),
                        style: AppTypography.caption.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                        ),
                      ),
                    Text(paper.title, style: AppTypography.title2),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(meta, style: AppTypography.bodySecondary),
                    ],
                  ],
                ),
              ),
              AppPill(
                paper.status == PaperStatus.ready ? 'Ready' : 'Draft',
                tone: paper.status == PaperStatus.ready
                    ? AppTone.success
                    : AppTone.neutral,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: AppSpacing.md,
                  runSpacing: AppSpacing.xs,
                  children: [
                    _Meta(CupertinoIcons.clock, '${paper.durationMinutes} min'),
                    _Meta(CupertinoIcons.star, '${paper.totalMarks} marks'),
                  ],
                ),
              ),
              CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(44, 32),
                onPressed: onEdit,
                child: Text(
                  'Edit details',
                  style: AppTypography.caption.copyWith(
                    color: AppColors.primaryDark,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Meta extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Meta(this.icon, this.text);

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 15, color: AppColors.textSecondary),
      const SizedBox(width: 4),
      Text(text, style: AppTypography.caption),
    ],
  );
}

class _MarksSummary extends StatelessWidget {
  final QuestionPaper paper;
  const _MarksSummary({required this.paper});

  @override
  Widget build(BuildContext context) {
    String tile(QuestionType t) {
      final n = ofType(paper.items, t).length;
      return n == 0 ? '–' : '$n · ${paper.marksOf(t)}m';
    }

    return Semantics(
      container: true,
      label:
          'Marks: ${paper.marksOf(QuestionType.mcq)} for MCQs, '
          '${paper.marksOf(QuestionType.short)} for short, '
          '${paper.marksOf(QuestionType.long)} for long. Total ${paper.totalMarks}.',
      child: ExcludeSemantics(
        child: Row(
          children: [
            CountTile(value: tile(QuestionType.mcq), label: 'MCQs'),
            const SizedBox(width: AppSpacing.sm),
            CountTile(value: tile(QuestionType.short), label: 'Short'),
            const SizedBox(width: AppSpacing.sm),
            CountTile(value: tile(QuestionType.long), label: 'Long'),
            const SizedBox(width: AppSpacing.sm),
            CountTile(
              value: '${paper.totalMarks}',
              label: 'Total marks',
              color: AppColors.primary,
            ),
          ],
        ),
      ),
    );
  }
}

/// Header details of a paper (title, subject, class, chapter, school,
/// duration, instructions). Pops the updated paper.
class PaperDetailsScreen extends StatefulWidget {
  final QuestionPaper paper;
  final bool isNew;
  const PaperDetailsScreen({super.key, required this.paper, this.isNew = false});

  @override
  State<PaperDetailsScreen> createState() => _PaperDetailsScreenState();
}

class _PaperDetailsScreenState extends State<PaperDetailsScreen> {
  late final _title = TextEditingController(text: widget.paper.title);
  late final _subject = TextEditingController(text: widget.paper.subject);
  late final _grade = TextEditingController(text: widget.paper.grade);
  late final _chapter = TextEditingController(text: widget.paper.chapter);
  late final _school = TextEditingController(text: widget.paper.schoolName);
  late final _instructions = TextEditingController(
    text: widget.paper.instructions.isEmpty && widget.isNew
        ? QuestionPaper.defaultInstructions
        : widget.paper.instructions,
  );
  late int _duration = widget.paper.durationMinutes;
  String? _titleError;

  @override
  void dispose() {
    for (final c in [_title, _subject, _grade, _chapter, _school, _instructions]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _titleError = 'Give the paper a title.');
      return;
    }
    Navigator.of(context).pop(
      widget.paper.copyWith(
        title: title,
        subject: _subject.text.trim(),
        grade: _grade.text.trim(),
        chapter: _chapter.text.trim(),
        schoolName: _school.text.trim(),
        durationMinutes: _duration,
        instructions: _instructions.text.trim(),
      ),
    );
  }

  Widget _field(
    String label,
    TextEditingController c,
    int max, {
    String? placeholder,
    String? error,
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.md),
    child: AppTextField(
      label: label,
      placeholder: placeholder,
      controller: c,
      errorText: error,
      minLines: lines,
      maxLines: lines == 1 ? 1 : lines + 4,
      textCapitalization: TextCapitalization.sentences,
      inputFormatters: [LengthLimitingTextInputFormatter(max)],
      onChanged: error == null ? null : (_) => setState(() => _titleError = null),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return AppFlowPage(
      title: widget.isNew ? 'New paper' : 'Paper details',
      showBackButton: false,
      leading: AppNavTextButton(
        label: 'Cancel',
        onPressed: () => Navigator.of(context).pop(),
      ),
      trailing: AppNavTextButton(
        label: widget.isNew ? 'Create' : 'Save',
        bold: true,
        onPressed: _save,
      ),
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.all(AppSpacing.standard),
        children: [
          _field(
            'Title',
            _title,
            300,
            placeholder: 'Mid-term examination',
            error: _titleError,
          ),
          _field('Subject', _subject, 120, placeholder: 'Chemistry'),
          _field('Class or grade', _grade, 120, placeholder: 'Grade 10'),
          _field('Chapter', _chapter, 200, placeholder: 'Acids, bases and salts'),
          _field('School name', _school, 200, placeholder: 'Shown at the top of the PDF'),
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Time allowed',
                    style: AppTypography.body.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                AppStepper(
                  value: _duration,
                  min: 5,
                  max: 600,
                  step: 5,
                  format: (v) => '$v min',
                  onChanged: (v) => setState(() => _duration = v),
                ),
              ],
            ),
          ),
          _field('Instructions', _instructions, 4000, lines: 3),
          const SizedBox(height: AppSpacing.xxl),
        ],
      ),
    );
  }
}
