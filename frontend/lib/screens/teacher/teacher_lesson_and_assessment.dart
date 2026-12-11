import 'package:flutter/cupertino.dart';

import '../../core/services/exam_generator.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/glass.dart';
import '../../core/widgets/ios_widgets.dart';
import '../../models/models.dart';
import 'papers/question_papers_screen.dart';
import 'teacher_omr_and_grading.dart';

// ───────────────────────────── Shared helpers ─────────────────────────────

String _plural(int n, String one, [String? many]) =>
    '$n ${n == 1 ? one : (many ?? '${one}s')}';

AppTone _toneFor(ExamStatus s) => switch (s) {
  ExamStatus.draft => AppTone.neutral,
  ExamStatus.ready => AppTone.info,
  ExamStatus.grading => AppTone.warning,
  ExamStatus.published => AppTone.success,
};

String _statusLabel(ExamStatus s) => switch (s) {
  ExamStatus.draft => 'Draft',
  ExamStatus.ready => 'Ready',
  ExamStatus.grading => 'Grading',
  ExamStatus.published => 'Published',
};

/// Validates the exam, marks a draft as ready and opens the sets and OMR
/// studio. Returns false when the exam still has problems (an alert explains).
Future<bool> _continueToSets(
  BuildContext context,
  Exam exam, {
  void Function(int index)? onFix,
}) async {
  final state = AppScope.read(context);
  final issue = ExamGenerator.validate(exam);
  if (issue != null) {
    await showAppAlert(
      context,
      title: 'Finish your questions',
      message: issue.message,
    );
    if (issue.index >= 0) onFix?.call(issue.index);
    return false;
  }
  if (exam.status == ExamStatus.draft) {
    state.updateExam(exam.copyWith(status: ExamStatus.ready));
  }
  if (!context.mounted) return true;
  await pushPage(context, ExamBrandingSetsStudioScreen(examId: exam.id));
  return true;
}

// ───────────────────────────── Exams list ─────────────────────────────

enum _ExamFilter { all, drafts, ready, grading, published }

class ExamsListScreen extends StatefulWidget {
  const ExamsListScreen({super.key});

  @override
  State<ExamsListScreen> createState() => _ExamsListScreenState();
}

class _ExamsListScreenState extends State<ExamsListScreen> {
  _ExamFilter _filter = _ExamFilter.all;

  static const _labels = {
    _ExamFilter.all: 'All',
    _ExamFilter.drafts: 'Drafts',
    _ExamFilter.ready: 'Ready',
    _ExamFilter.grading: 'Grading',
    _ExamFilter.published: 'Published',
  };

  bool _matches(Exam e) => switch (_filter) {
    _ExamFilter.all => true,
    _ExamFilter.drafts => e.status == ExamStatus.draft,
    _ExamFilter.ready => e.status == ExamStatus.ready,
    _ExamFilter.grading => e.status == ExamStatus.grading,
    _ExamFilter.published => e.status == ExamStatus.published,
  };

  void _newExam() => pushPage(context, const AssessmentGeneratorSetupScreen());

  void _open(Exam exam) {
    switch (exam.status) {
      case ExamStatus.draft:
        pushPage(context, AssessmentEditorScreen(examId: exam.id));
      case ExamStatus.ready:
        pushPage(context, ExamBrandingSetsStudioScreen(examId: exam.id));
      case ExamStatus.grading:
      case ExamStatus.published:
        pushPage(context, ExamSubmissionsAiGradingScreen(examId: exam.id));
    }
  }

  @override
  void initState() {
    super.initState();
    AppScope.read(context).refreshExamSubmissions();
  }

  /// Hands [exam] to its class (asking for a class and deadline as needed).
  Future<void> _assign(Exam exam) async {
    final state = AppScope.read(context);
    if (!state.isRemote) {
      await showAppAlert(
        context,
        title: 'Sign in to assign tests',
        message:
            'Students receive assigned tests through their StudyBuddy '
            'account. Sign in with a school account to use this.',
      );
      return;
    }
    final issue = ExamGenerator.validate(exam);
    if (issue != null) {
      await showAppAlert(
        context,
        title: 'Finish your questions',
        message: issue.message,
      );
      return;
    }
    var classId = exam.classId;
    if (state.classById(classId) == null) {
      final classes = state.classes;
      if (classes.isEmpty) {
        await showAppAlert(
          context,
          title: 'Create a class first',
          message: 'Tests are assigned to a class. Add one under Classes.',
        );
        return;
      }
      final picked = await showAppActionSheet(
        context,
        title: 'Assign to which class?',
        actions: [for (final c in classes) c.name],
      );
      if (picked == null || !mounted) return;
      classId = classes[picked].id;
    }
    final due = await _pickDeadline(exam.dueAt);
    if (due == null || !mounted) return;
    state.updateExam(
      exam.copyWith(
        classId: classId,
        assigned: true,
        status: exam.status == ExamStatus.draft ? ExamStatus.ready : null,
        dueAt: due.date,
        clearDueAt: due.date == null,
      ),
    );
    AppToast.show(
      context,
      'Assigned to ${state.classById(classId)?.name ?? 'the class'}',
      icon: CupertinoIcons.paperplane_fill,
    );
  }

  /// A deadline from presets or a date picker. `(date: null)` = no deadline;
  /// null = cancelled.
  Future<({DateTime? date})?> _pickDeadline(DateTime? current) async {
    final now = DateTime.now();
    DateTime endOf(int addDays) {
      final d = now.add(Duration(days: addDays));
      return DateTime(d.year, d.month, d.day, 23, 59);
    }

    final choice = await showAppActionSheet(
      context,
      title: 'Deadline',
      message: 'Students can start until the deadline. The answer key opens '
          'to them afterwards.',
      actions: [
        'No deadline',
        'Tomorrow',
        'In 3 days',
        'In 1 week',
        'Pick a date and time…',
      ],
    );
    if (choice == null || !mounted) return null;
    switch (choice) {
      case 0:
        return (date: null);
      case 1:
        return (date: endOf(1));
      case 2:
        return (date: endOf(3));
      case 3:
        return (date: endOf(7));
      default:
        final picked = await _pickDateTime(
          current != null && current.isAfter(now) ? current : endOf(1),
        );
        return picked == null ? null : (date: picked);
    }
  }

  Future<DateTime?> _pickDateTime(DateTime initial) {
    var value = initial;
    return showCupertinoModalPopup<DateTime>(
      context: context,
      builder: (ctx) => Container(
        height: 320,
        color: AppColors.sheetFill,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  CupertinoButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Cancel'),
                  ),
                  CupertinoButton(
                    onPressed: () => Navigator.of(ctx).pop(value),
                    child: const Text('Set deadline'),
                  ),
                ],
              ),
              Expanded(
                child: CupertinoDatePicker(
                  initialDateTime: initial,
                  minimumDate: DateTime.now(),
                  onDateTimeChanged: (d) => value = d,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _unassign(Exam exam) async {
    final ok = await showAppConfirm(
      context,
      title: 'Stop assigning "${exam.title}"?',
      message:
          'Students no longer see it. Results already handed in are kept.',
      confirmLabel: 'Unassign',
      destructive: true,
    );
    if (ok && mounted) {
      AppScope.read(context).updateExam(exam.copyWith(assigned: false));
      AppToast.show(context, 'Test unassigned', icon: CupertinoIcons.tray_arrow_up);
    }
  }

  Future<void> _showActions(Exam exam) async {
    final locked = exam.submissions.isNotEmpty;
    final labels = [
      locked ? 'View questions' : 'Edit questions',
      exam.assigned ? 'Change deadline' : 'Assign to class',
      if (exam.assigned) 'Unassign',
      'Sets & OMR',
      exam.onlineCount > 0 ? 'Results & grading' : 'Scan preview',
      'Duplicate',
      'Delete',
    ];
    final choice = await showAppActionSheet(
      context,
      title: exam.title,
      actions: labels,
      destructive: {labels.length - 1},
    );
    if (choice == null || !mounted) return;
    switch (labels[choice]) {
      case 'View questions' || 'Edit questions':
        await pushPage(context, AssessmentEditorScreen(examId: exam.id));
      case 'Assign to class' || 'Change deadline':
        await _assign(exam);
      case 'Unassign':
        await _unassign(exam);
      case 'Sets & OMR':
        await _continueToSets(context, exam);
      case 'Results & grading' || 'Scan preview':
        await pushPage(
          context,
          ExamSubmissionsAiGradingScreen(examId: exam.id),
        );
      case 'Duplicate':
        final state = AppScope.read(context);
        final copy = ExamGenerator.duplicate(exam, id: state.newId('e'));
        state.addExam(copy);
        AppToast.show(context, 'Duplicated as a draft');
      default:
        final ok = await showAppConfirm(
          context,
          title: 'Delete "${exam.title}"?',
          message: exam.submissions.isEmpty
              ? 'The exam and its questions will be removed.'
              : 'The exam, its questions and ${_plural(exam.submissions.length, 'scanned paper')} will be removed.',
          confirmLabel: 'Delete',
          destructive: true,
        );
        if (ok && mounted) {
          AppScope.read(context).removeExam(exam.id);
          AppToast.show(context, 'Exam deleted', icon: CupertinoIcons.trash);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final all = state.exams;
    final exams = all.where(_matches).toList();

    return AppPage(
      title: 'Exams',
      trailing: AppNavIconButton(
        icon: CupertinoIcons.add,
        semanticLabel: 'New exam',
        onPressed: _newExam,
      ),
      children: [
        AppSection(
          margin: EdgeInsets.zero,
          children: [
            AppRow(
              icon: CupertinoIcons.doc_richtext,
              iconColor: AppColors.primary,
              title: 'Question papers',
              subtitle: 'MCQ, short and long questions · answer key · PDF',
              chevron: true,
              onTap: () => pushPage(context, const QuestionPapersScreen()),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.standard),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final f in _ExamFilter.values) ...[
                AppChip(
                  label: _labels[f]!,
                  selected: _filter == f,
                  onTap: () => setState(() => _filter = f),
                ),
                const SizedBox(width: AppSpacing.sm),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.standard),
        if (exams.isEmpty)
          AppEmptyState(
            icon: CupertinoIcons.doc_text,
            title: all.isEmpty
                ? 'No exams yet'
                : 'No ${_labels[_filter]!.toLowerCase()} exams',
            message: all.isEmpty
                ? 'Generate a multiple-choice exam from the question bank, edit it, then print sets and OMR sheets.'
                : 'Nothing matches this filter right now.',
            actionLabel: 'Create exam',
            onAction: _newExam,
          )
        else
          for (final e in exams)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: _ExamCard(
                exam: e,
                className:
                    state.classById(e.classId)?.name ?? 'No class assigned',
                onTap: () => _open(e),
                onMore: () => _showActions(e),
              ),
            ),
      ],
    );
  }
}

String _assignedLine(Exam e) {
  final due = e.dueAt;
  final online = e.onlineCount;
  final parts = <String>[
    'Assigned',
    if (due != null) 'due ${due.day}/${due.month}',
    if (online > 0) '${_plural(online, 'result')} in',
  ];
  return parts.join(' · ');
}

class _ExamCard extends StatelessWidget {
  final Exam exam;
  final String className;
  final VoidCallback onTap;
  final VoidCallback onMore;

  const _ExamCard({
    required this.exam,
    required this.className,
    required this.onTap,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final scanned = exam.submissions.where((s) => !s.online).length;
    final needReview = exam.submissions.where((s) => s.needsReview).length;
    return GestureDetector(
      onLongPress: onMore,
      child: AppTap(
        onTap: onTap,
        child: GlassSurface(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.standard,
            AppSpacing.standard,
            AppSpacing.xs,
            AppSpacing.standard,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      exam.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.headline,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      className,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.bodySecondary,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        AppPill(
                          _statusLabel(exam.status),
                          tone: _toneFor(exam.status),
                        ),
                        Text(
                          '${_plural(exam.questions.length, 'question')} · ${_plural(exam.totalMarks, 'mark')}',
                          style: AppTypography.caption,
                        ),
                      ],
                    ),
                    if (exam.assigned) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Row(
                        children: [
                          const Icon(
                            CupertinoIcons.paperplane_fill,
                            size: 14,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _assignedLine(exam),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.caption.copyWith(
                                color: AppColors.primaryDark,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (scanned > 0) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Row(
                        children: [
                          Icon(
                            needReview > 0
                                ? CupertinoIcons.exclamationmark_circle_fill
                                : CupertinoIcons.checkmark_circle_fill,
                            size: 14,
                            color: needReview > 0
                                ? AppColors.warning
                                : AppColors.primary,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              needReview > 0
                                  ? '$scanned scanned · $needReview need review'
                                  : '$scanned scanned',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.caption.copyWith(
                                color: needReview > 0
                                    ? AppColors.amberBadgeText
                                    : AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              Semantics(
                button: true,
                label: 'More actions for ${exam.title}',
                child: CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(44, 44),
                  onPressed: onMore,
                  child: Icon(
                    CupertinoIcons.ellipsis_circle,
                    size: 24,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────────────────────── Generator setup ─────────────────────────────

class AssessmentGeneratorSetupScreen extends StatefulWidget {
  final String? classId;
  const AssessmentGeneratorSetupScreen({super.key, this.classId});

  @override
  State<AssessmentGeneratorSetupScreen> createState() =>
      _AssessmentGeneratorSetupScreenState();
}

class _AssessmentGeneratorSetupScreenState
    extends State<AssessmentGeneratorSetupScreen> {
  late final TextEditingController _title;
  late final TextEditingController _school;
  ClassRoom? _class;
  Set<String> _topics = {};
  int _count = 10;
  int _difficulty = 0;
  int _marks = 1;
  int _duration = 60;
  bool _titleEdited = false;
  bool _generating = false;
  bool _submitted = false;

  String get _subject => ExamGenerator.bankSubject(_class?.subject);

  @override
  void initState() {
    super.initState();
    final state = AppScope.read(context);
    final classes = state.classes;
    _class =
        state.classById(widget.classId) ??
        (classes.isEmpty ? null : classes.first);
    _topics = ExamGenerator.topicsFor(_class?.subject).toSet();
    _title = TextEditingController(text: ExamGenerator.defaultTitle(_subject));
    final inst = state.profile.institution;
    _school = TextEditingController(text: inst);
  }

  @override
  void dispose() {
    _title.dispose();
    _school.dispose();
    super.dispose();
  }

  Future<void> _pickClass() async {
    final classes = AppScope.read(context).classes;
    final i = await showAppActionSheet(
      context,
      title: 'Choose a class',
      actions: [for (final c in classes) c.name],
    );
    if (i == null || !mounted) return;
    setState(() {
      _class = classes[i];
      _topics = ExamGenerator.topicsFor(_class!.subject).toSet();
      if (!_titleEdited) _title.text = ExamGenerator.defaultTitle(_subject);
    });
  }

  String? get _titleError => _submitted && _title.text.trim().isEmpty
      ? 'Give the exam a title.'
      : null;

  Future<void> _generate() async {
    setState(() => _submitted = true);
    if (_title.text.trim().isEmpty || _topics.isEmpty || _class == null) {
      AppToast.show(
        context,
        'Check the highlighted fields',
        icon: CupertinoIcons.exclamationmark_circle_fill,
        iconColor: AppColors.warning,
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _generating = true);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;
    final state = AppScope.read(context);
    final cls = _class!;
    final school = _school.text.trim();
    final exam = ExamGenerator.generate(
      id: state.newId('e'),
      title: _title.text.trim(),
      classId: cls.id,
      subject: cls.subject,
      topics: _topics.toList(),
      count: _count,
      difficulty: _difficulty,
      marksPerQuestion: _marks,
      durationMinutes: _duration,
      schoolName: school.isEmpty ? state.profile.institution : school,
    );
    state.addExam(exam);
    Navigator.of(context).pushReplacement(
      CupertinoPageRoute<void>(
        builder: (_) => AssessmentEditorScreen(examId: exam.id),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final topicChoices = ExamGenerator.topicsFor(_class?.subject);
    final unique = ExamGenerator.uniqueAvailable(_subject, _topics);
    final repeats = _topics.isNotEmpty && _count > unique;

    return AppFlowPage(
      title: 'New exam',
      bottom: AppButton(
        label: 'Generate exam',
        icon: CupertinoIcons.sparkles,
        loading: _generating,
        onPressed: _generating ? null : _generate,
      ),
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.standard,
          AppSpacing.standard,
          AppSpacing.standard,
          AppSpacing.xl,
        ),
        children: [
          AppTextField(
            label: 'Exam title',
            controller: _title,
            placeholder: 'e.g. Physics Quiz',
            textCapitalization: TextCapitalization.words,
            errorText: _titleError,
            onChanged: (_) => setState(() => _titleEdited = true),
          ),
          const SizedBox(height: AppSpacing.xl),
          AppSection(
            header: 'Class',
            footer: 'Questions are drawn from the offline question bank for the class subject.',
            children: [
              if (state.classes.isEmpty)
                const AppRow(
                  icon: CupertinoIcons.person_2,
                  title: 'No classes yet',
                  subtitle: 'Add a class from the Classes tab first.',
                )
              else ...[
                AppRow(
                  title: 'Class',
                  value: _class?.name,
                  chevron: true,
                  onTap: _pickClass,
                ),
                AppRow(title: 'Subject', value: _subject),
              ],
            ],
          ),
          AppSection(
            header: 'Topics',
            headerTrailing: AppTap(
              onTap: () => setState(() {
                _topics = _topics.length == topicChoices.length
                    ? {}
                    : topicChoices.toSet();
              }),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                child: Text(
                  _topics.length == topicChoices.length
                      ? 'Clear'
                      : 'Select all',
                  style: AppTypography.caption.copyWith(
                    color: AppColors.primary,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.standard),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.sm,
                      children: [
                        for (final t in topicChoices)
                          AppChip(
                            label: t,
                            selected: _topics.contains(t),
                            onTap: () => setState(() {
                              _topics.contains(t)
                                  ? _topics.remove(t)
                                  : _topics.add(t);
                            }),
                          ),
                      ],
                    ),
                    if (_submitted && _topics.isEmpty) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        'Pick at least one topic.',
                        style: AppTypography.caption.copyWith(
                          color: AppColors.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          AppSection(
            header: 'Paper',
            footer: repeats
                ? 'Only ${_plural(unique, 'distinct question')} match these topics, so the extras repeat with shuffled options.'
                : '${_plural(_count, 'question')} × ${_plural(_marks, 'mark')} = ${_plural(_count * _marks, 'mark')} in total.',
            children: [
              _PaperRow(
                title: 'Questions',
                stepper: AppStepper(
                  value: _count,
                  min: ExamGenerator.minQuestions,
                  max: ExamGenerator.maxQuestions,
                  onChanged: (v) => setState(() => _count = v),
                ),
              ),
              _PaperRow(
                title: 'Marks per question',
                stepper: AppStepper(
                  value: _marks,
                  min: 1,
                  max: 10,
                  onChanged: (v) => setState(() => _marks = v),
                ),
              ),
              _PaperRow(
                title: 'Duration',
                stepper: AppStepper(
                  value: _duration,
                  min: 15,
                  max: 180,
                  step: 5,
                  format: (v) => '$v min',
                  onChanged: (v) => setState(() => _duration = v),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.standard,
                  AppSpacing.sm,
                  AppSpacing.standard,
                  AppSpacing.md,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Difficulty', style: AppTypography.bodySecondary),
                    const SizedBox(height: 6),
                    AppSegmented<int>(
                      options: const {
                        1: 'Easy',
                        2: 'Medium',
                        3: 'Hard',
                        0: 'Mixed',
                      },
                      value: _difficulty,
                      onChanged: (v) => setState(() => _difficulty = v),
                    ),
                  ],
                ),
              ),
            ],
          ),
          AppTextField(
            label: 'Paper header',
            controller: _school,
            placeholder: 'School or institution name',
            helperText: 'Printed at the top of every exam paper and OMR sheet.',
            textCapitalization: TextCapitalization.words,
          ),
        ],
      ),
    );
  }
}

/// Compact title + stepper row for the Paper section: the stepper's 44pt
/// buttons already give the height, so the row adds only a little padding.
class _PaperRow extends StatelessWidget {
  final String title;
  final Widget stepper;

  const _PaperRow({required this.title, required this.stepper});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(
        left: AppSpacing.standard,
        // The +/- circles are 32pt inside 44pt targets: 10 + 6 lines the
        // visible edge up with the Difficulty control below.
        right: 10,
        top: 2,
        bottom: 2,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: AppTypography.body.copyWith(
                fontSize: 16,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          stepper,
        ],
      ),
    );
  }
}

// ───────────────────────────── Editor ─────────────────────────────

/// Mutable copy of a question used while its edit sheet is open.
class _QuestionDraft {
  String text;
  List<String> options;
  int correct;
  int marks;
  String topic;
  bool deleted = false;

  _QuestionDraft(ExamQuestion q)
    : text = q.text,
      options = [
        for (var i = 0; i < 4; i++) i < q.options.length ? q.options[i] : '',
      ],
      correct = q.correct.clamp(0, 3),
      marks = q.marks,
      topic = q.topic;

  bool get isBlank =>
      text.trim().isEmpty && options.every((o) => o.trim().isEmpty);

  ExamQuestion applyTo(ExamQuestion q) {
    var opts = options.map((o) => o.trim()).toList();
    var correctIdx = correct;
    // Drop empty slots when the key is a real option, keeping the key aligned.
    if (opts[correctIdx].isNotEmpty) {
      correctIdx = opts.take(correctIdx).where((o) => o.isNotEmpty).length;
      opts = opts.where((o) => o.isNotEmpty).toList();
    }
    return q.copyWith(
      text: text.trim(),
      options: opts,
      correct: correctIdx,
      marks: marks,
      topic: topic,
    );
  }
}

class AssessmentEditorScreen extends StatefulWidget {
  final String examId;
  const AssessmentEditorScreen({super.key, required this.examId});

  @override
  State<AssessmentEditorScreen> createState() => _AssessmentEditorScreenState();
}

class _AssessmentEditorScreenState extends State<AssessmentEditorScreen> {
  late final TextEditingController _title;
  final FocusNode _titleFocus = FocusNode();
  int _swapSeed = 0;

  @override
  void initState() {
    super.initState();
    final exam = AppScope.read(context).examById(widget.examId);
    _title = TextEditingController(text: exam?.title ?? '');
    _titleFocus.addListener(() {
      if (_titleFocus.hasFocus || !mounted) return;
      final e = AppScope.read(context).examById(widget.examId);
      if (e != null && _title.text.trim().isEmpty) _title.text = e.title;
    });
  }

  @override
  void dispose() {
    _title.dispose();
    _titleFocus.dispose();
    super.dispose();
  }

  AppState get _state => AppScope.read(context);
  Exam? get _exam => _state.examById(widget.examId);

  void _setQuestions(Exam exam, List<ExamQuestion> qs) =>
      _state.updateExam(exam.copyWith(questions: qs));

  void _reorder(Exam exam, int oldIndex, int newIndex) {
    if (oldIndex == newIndex) return;
    final qs = List<ExamQuestion>.of(exam.questions);
    qs.insert(newIndex, qs.removeAt(oldIndex));
    _setQuestions(exam, qs);
  }

  Future<void> _addQuestion() async {
    final exam = _exam;
    if (exam == null) return;
    final topics = ExamGenerator.topicsFor(exam.subject);
    final q = ExamGenerator.blank(
      id: _state.newId('eq'),
      topic: exam.questions.isNotEmpty
          ? exam.questions.last.topic
          : (topics.isNotEmpty ? topics.first : 'General'),
      marks: exam.questions.isNotEmpty ? exam.questions.last.marks : 1,
    );
    _setQuestions(exam, [...exam.questions, q]);
    await _editQuestion(q.id, isNew: true);
  }

  void _swapQuestion(Exam exam, int index) {
    final target = exam.questions[index];
    final repl = ExamGenerator.replacement(
      subject: exam.subject,
      existing: exam.questions,
      target: target,
      newId: _state.newId('eq'),
      seed: _swapSeed++,
    );
    if (repl == null) {
      AppToast.show(
        context,
        'No other questions available',
        icon: CupertinoIcons.info_circle_fill,
        iconColor: AppColors.warning,
      );
      return;
    }
    final qs = List<ExamQuestion>.of(exam.questions)..[index] = repl;
    _setQuestions(exam, qs);
    AppToast.show(
      context,
      'Question ${index + 1} replaced',
      icon: CupertinoIcons.arrow_2_circlepath,
    );
  }

  Future<void> _editQuestion(String qid, {bool isNew = false}) async {
    final exam = _exam;
    if (exam == null) return;
    final index = exam.questions.indexWhere((q) => q.id == qid);
    if (index < 0) return;
    final draft = _QuestionDraft(exam.questions[index]);
    final locked = exam.submissions.isNotEmpty;
    final topics = {
      ...ExamGenerator.topicsFor(exam.subject),
      draft.topic,
    }.toList();

    await showAppSheet<void>(
      context,
      title: 'Question ${index + 1}',
      builder: (sheetContext) => _QuestionSheetBody(
        draft: draft,
        topics: topics,
        canDelete: !locked,
        onDelete: () async {
          final ok = await showAppConfirm(
            sheetContext,
            title: 'Delete question ${index + 1}?',
            message: 'This removes it from the exam.',
            confirmLabel: 'Delete',
            destructive: true,
          );
          if (ok && sheetContext.mounted) {
            draft.deleted = true;
            Navigator.of(sheetContext, rootNavigator: true).pop();
          }
        },
      ),
    );
    if (!mounted) return;

    final latest = _exam;
    if (latest == null) return;
    final at = latest.questions.indexWhere((q) => q.id == qid);
    if (at < 0) return;
    if (draft.deleted || (isNew && draft.isBlank)) {
      _setQuestions(latest, List.of(latest.questions)..removeAt(at));
      if (draft.deleted) {
        AppToast.show(context, 'Question deleted', icon: CupertinoIcons.trash);
      }
      return;
    }
    final qs = List<ExamQuestion>.of(latest.questions);
    qs[at] = draft.applyTo(qs[at]);
    _setQuestions(latest, qs);
  }

  Future<void> _continue(Exam exam) async {
    await _continueToSets(
      context,
      exam,
      onFix: (i) {
        if (mounted && i < exam.questions.length)
          _editQuestion(exam.questions[i].id);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final exam = state.examById(widget.examId);
    if (exam == null) {
      return const AppFlowPage(
        title: 'Edit exam',
        child: Center(
          child: AppEmptyState(
            icon: CupertinoIcons.doc_text_search,
            title: 'Exam not found',
            message: 'This exam was deleted or is no longer available.',
          ),
        ),
      );
    }

    final locked = exam.submissions.isNotEmpty;
    final className =
        state.classById(exam.classId)?.name ?? 'No class assigned';
    final isDraft = exam.status == ExamStatus.draft;

    Widget questionItem(int i) {
      final q = exam.questions[i];
      return Padding(
        key: ValueKey(q.id),
        padding: const EdgeInsets.only(bottom: AppSpacing.md),
        child: _QuestionCard(
          index: i,
          question: q,
          issue: ExamGenerator.questionIssue(q, i),
          handle: locked
              ? null
              : ReorderableDragStartListener(
                  index: i,
                  child: Semantics(
                    label: 'Reorder question ${i + 1}',
                    child: Container(
                      key: ValueKey('handle-$i'),
                      width: 44,
                      height: 44,
                      color: const Color(0x00000000),
                      alignment: Alignment.center,
                      child: Icon(
                        CupertinoIcons.line_horizontal_3,
                        size: 22,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ),
                ),
          onTap: () => _editQuestion(q.id),
          onSwap: locked ? null : () => _swapQuestion(exam, i),
        ),
      );
    }

    final headerSliver = SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.standard,
          AppSpacing.standard,
          AppSpacing.standard,
          AppSpacing.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GlassSurface(
              padding: const EdgeInsets.all(AppSpacing.standard),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CupertinoTextField(
                    key: const ValueKey('exam-title'),
                    controller: _title,
                    focusNode: _titleFocus,
                    placeholder: 'Exam title',
                    padding: EdgeInsets.zero,
                    decoration: null,
                    maxLines: 2,
                    minLines: 1,
                    style: AppTypography.title2,
                    placeholderStyle: AppTypography.title2.copyWith(
                      color: AppColors.textMuted,
                    ),
                    cursorColor: AppColors.primary,
                    textCapitalization: TextCapitalization.words,
                    suffix: Padding(
                      padding: EdgeInsets.only(left: AppSpacing.sm),
                      child: Icon(
                        CupertinoIcons.pencil,
                        size: 18,
                        color: AppColors.textMuted,
                      ),
                    ),
                    onChanged: (v) {
                      final t = v.trim();
                      if (t.isNotEmpty && t != exam.title) {
                        _state.updateExam(exam.copyWith(title: t));
                      }
                    },
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$className · ${exam.subject}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.bodySecondary,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      AppPill(
                        _statusLabel(exam.status),
                        tone: _toneFor(exam.status),
                      ),
                      Text(
                        '${_plural(exam.questions.length, 'question')} · ${_plural(exam.totalMarks, 'mark')} · ${exam.durationMinutes} min',
                        style: AppTypography.caption,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (locked) ...[
              const SizedBox(height: AppSpacing.md),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: AppColors.warningBg,
                  borderRadius: BorderRadius.circular(AppRadius.button),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      CupertinoIcons.lock_fill,
                      size: 16,
                      color: AppColors.amberBadgeText,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        '${_plural(exam.submissions.length, 'scanned paper')} attached. Questions can’t be added, removed or reordered, but you can still fix wording and the answer key.',
                        style: AppTypography.caption.copyWith(
                          color: AppColors.amberBadgeText,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ] else if (exam.questions.length > 1) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                'Drag the handle on the right to reorder. Tap a question to edit it.',
                style: AppTypography.caption,
              ),
            ],
          ],
        ),
      ),
    );

    final listPadding = const EdgeInsets.symmetric(
      horizontal: AppSpacing.standard,
    );

    return AppFlowPage(
      title: 'Edit exam',
      trailing: locked
          ? null
          : AppNavIconButton(
              icon: CupertinoIcons.add,
              semanticLabel: 'Add question',
              onPressed: _addQuestion,
            ),
      bottom: LayoutBuilder(
        builder: (context, c) {
          final save = AppButton(
            label: isDraft ? 'Save draft' : 'Save changes',
            style: AppButtonStyle.tinted,
            onPressed: () => AppToast.show(
              context,
              isDraft ? 'Draft saved' : 'Changes saved',
            ),
          );
          final next = AppButton(
            label: 'Continue to sets & OMR',
            icon: CupertinoIcons.arrow_right,
            onPressed: () => _continue(exam),
          );
          if (c.maxWidth < 380) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                next,
                const SizedBox(height: AppSpacing.sm),
                save,
              ],
            );
          }
          return Row(
            children: [
              Expanded(flex: 2, child: save),
              const SizedBox(width: AppSpacing.md),
              Expanded(flex: 3, child: next),
            ],
          );
        },
      ),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: [
          headerSliver,
          if (exam.questions.isEmpty)
            SliverToBoxAdapter(
              child: AppEmptyState(
                icon: CupertinoIcons.question_circle,
                title: 'No questions yet',
                message: 'Add a question to start building this exam.',
                actionLabel: locked ? null : 'Add question',
                onAction: locked ? null : _addQuestion,
              ),
            )
          else if (locked)
            SliverPadding(
              padding: listPadding,
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (c, i) => questionItem(i),
                  childCount: exam.questions.length,
                ),
              ),
            )
          else
            SliverPadding(
              padding: listPadding,
              sliver: SliverReorderableList(
                itemCount: exam.questions.length,
                itemBuilder: (c, i) => questionItem(i),
                onReorderItem: (o, n) => _reorder(exam, o, n),
                proxyDecorator: (child, index, animation) => DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.card),
                    boxShadow: AppShadows.float,
                  ),
                  child: child,
                ),
              ),
            ),
          if (!locked && exam.questions.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.standard,
                  AppSpacing.xs,
                  AppSpacing.standard,
                  AppSpacing.xl,
                ),
                child: AppButton(
                  label: 'Add question',
                  icon: CupertinoIcons.add,
                  style: AppButtonStyle.outline,
                  onPressed: _addQuestion,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _QuestionCard extends StatelessWidget {
  final int index;
  final ExamQuestion question;
  final String? issue;
  final Widget? handle;
  final VoidCallback onTap;
  final VoidCallback? onSwap;

  const _QuestionCard({
    required this.index,
    required this.question,
    required this.issue,
    required this.handle,
    required this.onTap,
    required this.onSwap,
  });

  @override
  Widget build(BuildContext context) {
    final q = question;
    final hasText = q.text.trim().isNotEmpty;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.glass,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(
          color: issue != null ? AppColors.warning : AppColors.glassEdge,
          width: issue != null ? 1 : 0.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppTap(
            onTap: onTap,
            pressedOpacity: 0.7,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                AppSpacing.standard,
                AppSpacing.standard,
                handle == null ? AppSpacing.standard : 0,
                AppSpacing.xs,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppColors.primaryLight,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '${index + 1}',
                      style: AppTypography.caption.copyWith(
                        color: AppColors.primaryDark,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        hasText
                            ? q.text
                            : 'Untitled question — tap to write it',
                        style: hasText
                            ? AppTypography.headline.copyWith(
                                fontWeight: FontWeight.w500,
                              )
                            : AppTypography.headline.copyWith(
                                color: AppColors.textMuted,
                              ),
                      ),
                    ),
                  ),
                  if (handle != null) handle! else const SizedBox.shrink(),
                ],
              ),
            ),
          ),
          AppTap(
            onTap: onTap,
            pressedOpacity: 0.7,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.standard,
                AppSpacing.xs,
                AppSpacing.standard,
                AppSpacing.xs,
              ),
              child: Column(
                children: [
                  for (var i = 0; i < q.options.length; i++)
                    if (q.options[i].trim().isNotEmpty)
                      _OptionLine(
                        letter: String.fromCharCode(65 + i),
                        text: q.options[i],
                        correct: i == q.correct,
                      ),
                  if (q.options.every((o) => o.trim().isEmpty))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'No answer options yet',
                          style: AppTypography.caption,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.standard,
              AppSpacing.xs,
              AppSpacing.sm,
              AppSpacing.xs,
            ),
            child: Wrap(
              spacing: AppSpacing.sm,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                AppPill(q.topic, tone: AppTone.info),
                AppPill(_plural(q.marks, 'mark'), tone: AppTone.neutral),
                if (issue != null)
                  const AppPill(
                    'Needs attention',
                    tone: AppTone.warning,
                    icon: CupertinoIcons.exclamationmark_triangle_fill,
                  ),
                if (onSwap != null)
                  AppTap(
                    onTap: onSwap,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: 44,
                        minWidth: 44,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            CupertinoIcons.arrow_2_circlepath,
                            size: 16,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Replace',
                            style: AppTypography.bodySecondary.copyWith(
                              color: AppColors.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OptionLine extends StatelessWidget {
  final String letter;
  final String text;
  final bool correct;
  const _OptionLine({
    required this.letter,
    required this.text,
    required this.correct,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: 8,
      ),
      decoration: BoxDecoration(
        color: correct ? AppColors.softMint : AppColors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(
          color: correct ? AppColors.citationBorder : const Color(0x00000000),
          width: 1,
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 20,
            child: Text(
              letter,
              style: AppTypography.bodySecondary.copyWith(
                fontWeight: FontWeight.w700,
                color: correct
                    ? AppColors.primaryDark
                    : AppColors.textSecondary,
              ),
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: AppTypography.body.copyWith(
                fontSize: 14,
                fontWeight: correct ? FontWeight.w600 : FontWeight.w400,
                color: correct ? AppColors.primaryDark : AppColors.textPrimary,
              ),
            ),
          ),
          if (correct) ...[
            const SizedBox(width: AppSpacing.sm),
            const Icon(
              CupertinoIcons.checkmark_circle_fill,
              size: 18,
              color: AppColors.primary,
            ),
          ],
        ],
      ),
    );
  }
}

// ───────────────────────────── Question edit sheet ─────────────────────────────

class _QuestionSheetBody extends StatefulWidget {
  final _QuestionDraft draft;
  final List<String> topics;
  final bool canDelete;
  final VoidCallback onDelete;

  const _QuestionSheetBody({
    required this.draft,
    required this.topics,
    required this.canDelete,
    required this.onDelete,
  });

  @override
  State<_QuestionSheetBody> createState() => _QuestionSheetBodyState();
}

class _QuestionSheetBodyState extends State<_QuestionSheetBody> {
  late final TextEditingController _text;
  late final List<TextEditingController> _opts;

  _QuestionDraft get d => widget.draft;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: d.text);
    _opts = [for (final o in d.options) TextEditingController(text: o)];
  }

  @override
  void dispose() {
    _text.dispose();
    for (final c in _opts) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final correctBlank = d.options[d.correct].trim().isEmpty;
    final filled = d.options.where((o) => o.trim().isNotEmpty).length;
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        AppSpacing.md,
        AppSpacing.standard,
        AppSpacing.xl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppTextField(
            key: const ValueKey('q-text'),
            label: 'Question',
            controller: _text,
            placeholder: 'Write the question',
            minLines: 2,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (v) => d.text = v,
          ),
          const SizedBox(height: AppSpacing.lg),
          Text(
            'Answer options',
            style: AppTypography.bodySecondary.copyWith(
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Select the circle next to the correct answer.',
            style: AppTypography.caption,
          ),
          const SizedBox(height: AppSpacing.sm),
          for (var i = 0; i < 4; i++)
            Row(
              children: [
                Semantics(
                  button: true,
                  selected: d.correct == i,
                  label:
                      'Mark option ${String.fromCharCode(65 + i)} as correct',
                  child: AppTap(
                    key: ValueKey('correct-$i'),
                    onTap: () => setState(() => d.correct = i),
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(
                        d.correct == i
                            ? CupertinoIcons.checkmark_circle_fill
                            : CupertinoIcons.circle,
                        size: 26,
                        color: d.correct == i
                            ? AppColors.primary
                            : AppColors.textMuted,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: AppTextField(
                      key: ValueKey('opt-$i'),
                      controller: _opts[i],
                      placeholder: 'Option ${String.fromCharCode(65 + i)}',
                      textCapitalization: TextCapitalization.sentences,
                      onChanged: (v) => setState(() => d.options[i] = v),
                    ),
                  ),
                ),
              ],
            ),
          if (filled < 2 || correctBlank) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              filled < 2
                  ? 'Add at least two answer options.'
                  : 'The correct answer can’t be blank.',
              style: AppTypography.caption.copyWith(color: AppColors.error),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          AppSection(
            margin: EdgeInsets.zero,
            children: [
              AppRow(
                title: 'Marks',
                trailing: AppStepper(
                  value: d.marks,
                  min: 1,
                  max: 20,
                  onChanged: (v) => setState(() => d.marks = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Text(
            'Topic',
            style: AppTypography.bodySecondary.copyWith(
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final t in widget.topics)
                AppChip(
                  label: t,
                  selected: d.topic == t,
                  onTap: () => setState(() => d.topic = t),
                ),
            ],
          ),
          if (widget.canDelete) ...[
            const SizedBox(height: AppSpacing.xl),
            AppButton(
              label: 'Delete question',
              icon: CupertinoIcons.trash,
              style: AppButtonStyle.destructive,
              onPressed: widget.onDelete,
            ),
          ],
        ],
      ),
    );
  }
}
