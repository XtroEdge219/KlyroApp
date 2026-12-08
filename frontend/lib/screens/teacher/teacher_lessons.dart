import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../core/services/lesson_generator.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/glass.dart';
import '../../core/widgets/ios_widgets.dart';
import '../../models/models.dart';
import 'teacher_lesson_and_assessment.dart' show AssessmentGeneratorSetupScreen;

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec', //
];

String _fmtDate(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  final base = '${d.day} ${_months[d.month - 1]}';
  return d.year == now.year ? base : '$base ${d.year}';
}

String _classLabel(ClassRoom c) => '${c.name} · ${c.section}';

// ───────────────────────────── Lessons tab ─────────────────────────────

class LessonsScreen extends StatelessWidget {
  const LessonsScreen({super.key});

  Future<bool> _confirmDelete(BuildContext context, LessonPlan l) =>
      showAppConfirm(
        context,
        title: 'Delete this lesson plan?',
        message: '“${l.title}” will be removed. This cannot be undone.',
        confirmLabel: 'Delete',
        destructive: true,
      );

  Future<void> _longPress(BuildContext context, LessonPlan l) async {
    final state = AppScope.read(context);
    final choice = await showAppActionSheet(
      context,
      title: l.title,
      actions: const ['Open lesson plan', 'Delete'],
      destructive: const {1},
    );
    if (!context.mounted || choice == null) return;
    if (choice == 0) {
      pushPage(context, GeneratedLessonScreen(lessonId: l.id));
    } else if (await _confirmDelete(context, l) && context.mounted) {
      state.removeLesson(l.id);
      AppToast.show(context, 'Lesson plan deleted');
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final lessons = state.lessons;

    void create() => pushPage(context, const CreateLessonPlanScreen());

    return AppPage(
      title: 'Lessons',
      showBackButton: false,
      trailing: AppNavIconButton(
        icon: CupertinoIcons.add,
        semanticLabel: 'New lesson plan',
        onPressed: create,
      ),
      children: [
        if (lessons.isEmpty)
          AppEmptyState(
            icon: CupertinoIcons.book,
            title: 'No lesson plans yet',
            message: 'Pick a topic, grade and duration and get a timed plan with objectives and activities.',
            actionLabel: 'Create lesson plan',
            onAction: create,
          )
        else ...[
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: Text(
              lessons.length == 1
                  ? '1 lesson plan'
                  : '${lessons.length} lesson plans',
              style: AppTypography.bodySecondary,
            ),
          ),
          for (final l in lessons)
            Padding(
              key: ValueKey('lesson_${l.id}'),
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: Dismissible(
                key: ValueKey('dismiss_${l.id}'),
                direction: DismissDirection.endToStart,
                confirmDismiss: (_) => _confirmDelete(context, l),
                onDismissed: (_) {
                  state.removeLesson(l.id);
                  AppToast.show(context, 'Lesson plan deleted');
                },
                background: Container(
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: AppSpacing.xl),
                  decoration: BoxDecoration(
                    color: AppColors.error,
                    borderRadius: BorderRadius.circular(AppRadius.card),
                  ),
                  child: const Icon(
                    CupertinoIcons.trash,
                    color: CupertinoColors.white,
                    size: 22,
                  ),
                ),
                child: GestureDetector(
                  onLongPress: () => _longPress(context, l),
                  child: _LessonCard(
                    lesson: l,
                    className: state.classById(l.classId) == null
                        ? null
                        : _classLabel(state.classById(l.classId)!),
                    onTap: () => pushPage(
                      context,
                      GeneratedLessonScreen(lessonId: l.id),
                    ),
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Text(
              'Swipe left or press and hold a plan to delete it.',
              style: AppTypography.caption,
            ),
          ),
        ],
      ],
    );
  }
}

class _LessonCard extends StatelessWidget {
  final LessonPlan lesson;
  final String? className;
  final VoidCallback onTap;

  const _LessonCard({
    required this.lesson,
    required this.className,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AppTap(
      onTap: onTap,
      pressedOpacity: 0.7,
      child: GlassSurface(
        padding: const EdgeInsets.all(AppSpacing.standard),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AppIconBadge(icon: CupertinoIcons.book_fill, size: 40),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    lesson.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.headline,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${lesson.subject} · ${lesson.grade} · ${lesson.durationMinutes} min',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.bodySecondary,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [?className, _fmtDate(lesson.createdAt)].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.caption,
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Padding(
              padding: EdgeInsets.only(top: 12),
              child: Icon(
                CupertinoIcons.chevron_right,
                size: 14,
                color: AppColors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────── Create ─────────────────────────────

class CreateLessonPlanScreen extends StatefulWidget {
  final String? classId;
  final String? initialTopic;

  const CreateLessonPlanScreen({super.key, this.classId, this.initialTopic});

  @override
  State<CreateLessonPlanScreen> createState() => _CreateLessonPlanScreenState();
}

class _CreateLessonPlanScreenState extends State<CreateLessonPlanScreen> {
  static const _subjects = [
    'Physics',
    'Mathematics',
    'Biology',
    'Chemistry',
    'Computer Science',
    'English',
  ];
  static const _other = 'Other';

  /// Topic hint that fits the chosen subject.
  static const _topicHints = {
    'Physics': 'e.g. Standing waves on a string',
    'Mathematics': 'e.g. Solving quadratic equations',
    'Biology': 'e.g. Photosynthesis in plants',
    'Chemistry': 'e.g. Balancing chemical equations',
    'Computer Science': 'e.g. Loops in Python',
    'English': 'e.g. Writing a persuasive essay',
  };
  static const _grades = [
    'Grade 6',
    'Grade 7',
    'Grade 8',
    'Grade 9',
    'Grade 10',
    'Grade 11',
    'Grade 12',
    'University',
  ];

  late final TextEditingController _topic;
  final _notes = TextEditingController();
  final _otherSubject = TextEditingController();

  String _subject = 'Physics';
  String _grade = 'Grade 10';
  String? _classId;
  int _duration = 50;
  LessonStyle _style = LessonStyle.lecture;
  bool _submitted = false;
  bool _generating = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _topic = TextEditingController(text: widget.initialTopic ?? '');
    final state = AppScope.read(context);
    final cls = state.classById(widget.classId);
    if (cls != null) {
      _classId = cls.id;
      _applyClassSubject(cls);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _topic.dispose();
    _notes.dispose();
    _otherSubject.dispose();
    super.dispose();
  }

  void _applyClassSubject(ClassRoom cls) {
    if (_subjects.contains(cls.subject)) {
      _subject = cls.subject;
    } else if (cls.subject.trim().isNotEmpty) {
      _subject = _other;
      _otherSubject.text = cls.subject;
    }
  }

  String get _subjectName =>
      _subject == _other ? _otherSubject.text.trim() : _subject;

  String? get _topicError {
    if (!_submitted) return null;
    final t = _topic.text.trim();
    if (t.isEmpty) return 'Enter a topic for the lesson.';
    if (t.length < 3) return 'Use at least 3 characters.';
    return null;
  }

  String? get _subjectError =>
      _submitted && _subjectName.isEmpty ? 'Enter the subject name.' : null;

  bool get _valid => _topic.text.trim().length >= 3 && _subjectName.isNotEmpty;

  void _generate() {
    setState(() => _submitted = true);
    if (!_valid || _generating) return;
    FocusScope.of(context).unfocus();
    setState(() => _generating = true);
    _timer = Timer(const Duration(milliseconds: 900), _finish);
  }

  void _finish() {
    if (!mounted) return;
    final state = AppScope.read(context);
    final plan = LessonGenerator.generate(
      id: state.newId('l'),
      topic: _topic.text,
      subject: _subjectName,
      grade: _grade,
      durationMinutes: _duration,
      style: _style,
      notes: _notes.text,
      classId: _classId,
    );
    state.addLesson(plan);
    Navigator.of(context).pushReplacement(
      CupertinoPageRoute<void>(
        builder: (_) => GeneratedLessonScreen(lessonId: plan.id),
      ),
    );
  }

  Future<void> _pickGrade() async {
    final i = await showAppActionSheet(
      context,
      title: 'Grade level',
      actions: _grades,
    );
    if (i != null && mounted) setState(() => _grade = _grades[i]);
  }

  Future<void> _pickClass() async {
    final classes = AppScope.read(context).classes;
    final i = await showAppActionSheet(
      context,
      title: 'Class',
      message: 'Link this plan to one of your classes.',
      actions: ['No class', for (final c in classes) _classLabel(c)],
    );
    if (i == null || !mounted) return;
    setState(() {
      if (i == 0) {
        _classId = null;
      } else {
        final c = classes[i - 1];
        _classId = c.id;
        _applyClassSubject(c);
      }
    });
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: AppTypography.bodySecondary.copyWith(
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final cls = state.classById(_classId);

    return AppFlowPage(
      title: 'New lesson plan',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppButton(
            label: 'Generate plan',
            icon: CupertinoIcons.sparkles,
            loading: _generating,
            onPressed: _generate,
          ),
          if (_generating)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text(
                'Building your timeline…',
                style: AppTypography.caption,
              ),
            ),
        ],
      ),
      child: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.standard,
          AppSpacing.standard,
          AppSpacing.standard,
          AppSpacing.xl,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppTextField(
              label: 'Topic',
              placeholder:
                  _topicHints[_subject] ?? 'What will this lesson cover?',
              controller: _topic,
              errorText: _topicError,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.next,
              onChanged: (_) {
                if (_submitted) setState(() {});
              },
            ),
            const SizedBox(height: AppSpacing.xl),
            _label('Subject'),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final s in [..._subjects, _other])
                  AppChip(
                    label: s,
                    selected: _subject == s,
                    onTap: () => setState(() => _subject = s),
                  ),
              ],
            ),
            if (_subject == _other) ...[
              const SizedBox(height: AppSpacing.md),
              AppTextField(
                placeholder: 'Subject name',
                controller: _otherSubject,
                errorText: _subjectError,
                textCapitalization: TextCapitalization.words,
                onChanged: (_) {
                  if (_submitted) setState(() {});
                },
              ),
            ],
            const SizedBox(height: AppSpacing.xl),
            AppSection(
              margin: const EdgeInsets.only(bottom: AppSpacing.xl),
              children: [
                AppRow(
                  icon: CupertinoIcons.person_2,
                  title: 'Grade',
                  value: _grade,
                  chevron: true,
                  onTap: _pickGrade,
                ),
                AppRow(
                  icon: CupertinoIcons.square_list,
                  title: 'Class',
                  subtitle: cls == null ? 'No class' : _classLabel(cls),
                  subtitleLines: 1,
                  chevron: true,
                  onTap: _pickClass,
                ),
                AppRow(
                  icon: CupertinoIcons.clock,
                  title: 'Duration',
                  trailing: AppStepper(
                    value: _duration,
                    min: LessonGenerator.minMinutes,
                    max: LessonGenerator.maxMinutes,
                    step: 5,
                    format: (v) => '$v min',
                    onChanged: (v) => setState(() => _duration = v),
                  ),
                ),
              ],
            ),
            _label('Teaching style'),
            AppSegmented<LessonStyle>(
              options: {for (final s in LessonStyle.values) s: s.label},
              value: _style,
              onChanged: (v) => setState(() => _style = v),
            ),
            const SizedBox(height: AppSpacing.xl),
            AppTextField(
              label: 'Objectives or notes (optional)',
              placeholder:
                  'Write each one on a new line, e.g.\n'
                  'Students can explain the key idea\n'
                  'Short quiz at the end of class',
              controller: _notes,
              minLines: 3,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              helperText: 'Added to the plan’s objectives. Plans are built on this device from templates, so review them before class.',
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────── Generated lesson ─────────────────────────────

class GeneratedLessonScreen extends StatelessWidget {
  final String lessonId;

  const GeneratedLessonScreen({super.key, required this.lessonId});

  static Color _sectionColor(int i) {
    const alphas = [1.0, 0.8, 0.62, 0.46, 0.32];
    return AppColors.primary.withValues(alpha: alphas[i % alphas.length]);
  }

  String _planText(LessonPlan l, String? className) {
    final b = StringBuffer()
      ..writeln(l.title)
      ..writeln(
        [
          l.subject,
          l.grade,
          '${l.durationMinutes} min',
          ?className,
        ].join(' · '),
      )
      ..writeln()
      ..writeln('Objectives');
    for (final o in l.objectives) {
      b.writeln('- $o');
    }
    b
      ..writeln()
      ..writeln('Timeline');
    var start = 0;
    for (var i = 0; i < l.sections.length; i++) {
      final s = l.sections[i];
      b.writeln(
        '${i + 1}. ${s.title} (${s.minutes} min, $start–${start + s.minutes}): ${s.body}',
      );
      start += s.minutes;
    }
    return b.toString().trimRight();
  }

  Future<void> _copy(BuildContext context, LessonPlan l, String? cls) async {
    await Clipboard.setData(ClipboardData(text: _planText(l, cls)));
    if (context.mounted) AppToast.show(context, 'Lesson plan copied');
  }

  Future<void> _regenerate(BuildContext context, LessonPlan l) async {
    final state = AppScope.read(context);
    final ok = await showAppConfirm(
      context,
      title: 'Regenerate this plan?',
      message: 'The timeline text will be replaced with a different version. Objectives stay the same.',
      confirmLabel: 'Regenerate',
    );
    if (!ok || !context.mounted) return;
    state.updateLesson(LessonGenerator.regenerate(l));
    AppToast.show(context, 'Plan regenerated');
  }

  Future<void> _delete(BuildContext context, LessonPlan l) async {
    final state = AppScope.read(context);
    final navigator = Navigator.of(context);
    final ok = await showAppConfirm(
      context,
      title: 'Delete this lesson plan?',
      message: '“${l.title}” will be removed. This cannot be undone.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    AppToast.show(context, 'Lesson plan deleted');
    navigator.pop();
    state.removeLesson(l.id);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final lesson = state.lessonById(lessonId);

    if (lesson == null) {
      return const AppFlowPage(
        title: 'Lesson plan',
        child: Center(
          child: AppEmptyState(
            icon: CupertinoIcons.book,
            title: 'Lesson plan not found',
            message: 'It may have been deleted.',
          ),
        ),
      );
    }

    final cls = state.classById(lesson.classId);
    final className = cls == null ? null : _classLabel(cls);
    final total = lesson.sections.fold<int>(0, (s, e) => s + e.minutes);

    var start = 0;
    final starts = <int>[];
    for (final s in lesson.sections) {
      starts.add(start);
      start += s.minutes;
    }

    return AppFlowPage(
      title: 'Lesson plan',
      trailing: AppNavIconButton(
        icon: CupertinoIcons.doc_on_doc,
        semanticLabel: 'Copy lesson plan',
        onPressed: () => _copy(context, lesson, className),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.standard,
          AppSpacing.standard,
          AppSpacing.standard,
          AppSpacing.xxl,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(lesson.title, style: AppTypography.title1),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                AppPill(lesson.subject, tone: AppTone.success),
                AppPill(lesson.grade),
                AppPill(
                  '${lesson.durationMinutes} min',
                  icon: CupertinoIcons.clock,
                ),
                if (className != null) AppPill(className, tone: AppTone.info),
              ],
            ),
            const SizedBox(height: AppSpacing.xl),
            const AppSectionTitle('Objectives'),
            GlassSurface(
              padding: const EdgeInsets.all(AppSpacing.standard),
              child: Column(
                children: [
                  for (var i = 0; i < lesson.objectives.length; i++)
                    Padding(
                      padding: EdgeInsets.only(top: i == 0 ? 0 : AppSpacing.md),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 2),
                            child: Icon(
                              CupertinoIcons.checkmark_circle_fill,
                              size: 18,
                              color: AppColors.primary,
                            ),
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Text(
                              lesson.objectives[i],
                              style: AppTypography.body,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            AppSectionTitle('Timeline · $total min'),
            Semantics(
              label:
                  'Time split: ${lesson.sections.map((s) => '${s.title} ${s.minutes} minutes').join(', ')}',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  height: 12,
                  child: Row(
                    children: [
                      for (var i = 0; i < lesson.sections.length; i++)
                        Expanded(
                          flex: lesson.sections[i].minutes,
                          child: Container(
                            margin: EdgeInsets.only(
                              right: i == lesson.sections.length - 1 ? 0 : 2,
                            ),
                            color: _sectionColor(i),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            for (var i = 0; i < lesson.sections.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: GlassSurface(
                  padding: const EdgeInsets.all(AppSpacing.standard),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: _sectionColor(i),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Text(
                              lesson.sections[i].title,
                              style: AppTypography.headline,
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          AppPill('${lesson.sections[i].minutes} min'),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Padding(
                        padding: const EdgeInsets.only(left: 18),
                        child: Text(
                          'Minutes ${starts[i]}–${starts[i] + lesson.sections[i].minutes}',
                          style: AppTypography.caption,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Text(lesson.sections[i].body, style: AppTypography.body),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: AppSpacing.md),
            AppButton(
              label: 'Copy plan',
              icon: CupertinoIcons.doc_on_doc,
              onPressed: () => _copy(context, lesson, className),
            ),
            const SizedBox(height: AppSpacing.md),
            AppButton(
              label: 'Regenerate',
              icon: CupertinoIcons.arrow_2_circlepath,
              style: AppButtonStyle.tinted,
              onPressed: () => _regenerate(context, lesson),
            ),
            const SizedBox(height: AppSpacing.md),
            AppButton(
              label: 'Create exam from this lesson',
              icon: CupertinoIcons.doc_text,
              style: AppButtonStyle.outline,
              onPressed: () => pushPage(
                context,
                AssessmentGeneratorSetupScreen(classId: lesson.classId),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            AppButton(
              label: 'Delete lesson',
              icon: CupertinoIcons.trash,
              style: AppButtonStyle.destructive,
              onPressed: () => _delete(context, lesson),
            ),
          ],
        ),
      ),
    );
  }
}
