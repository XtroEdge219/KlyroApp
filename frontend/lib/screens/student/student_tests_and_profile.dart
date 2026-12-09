import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../../core/data/question_bank.dart';
import '../../core/data/study_targets.dart';
import '../../core/data/subject_catalog.dart';
import '../../core/services/api/api_client.dart';
import '../../core/services/classroom/assignments.dart';
import '../../core/services/permissions/device_permissions.dart';
import '../../core/services/reminders/reminder_service.dart';
import '../../core/services/srs.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_loader.dart';
import '../../core/widgets/glass.dart';
import '../../core/widgets/ios_widgets.dart';
import '../../core/widgets/question_card.dart';
import '../../models/models.dart';
import '../shared/account_access_screens.dart';
import '../shared/feedback_screen.dart';
import '../shared/legal.dart';
import '../shared/permission_prompts.dart';
import '../shared/profile_photo.dart';
import '../shared/reminder_settings.dart';
import '../shared/subscription_screens.dart';
import 'assigned_tests_screens.dart';
import 'student_attempt_review.dart';
import 'student_home_and_chat.dart';
import 'study_calendar_screen.dart';
import 'subjects_screen.dart';

// ═════════════════════════════ Shared helpers ═════════════════════════════

const List<String> _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _fmtDate(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff <= 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  if (diff < 7) return '$diff days ago';
  return '${_months[d.month - 1]} ${d.day}';
}

String _fmtClock(int seconds) {
  final s = seconds < 0 ? 0 : seconds;
  final m = s ~/ 60;
  final r = s % 60;
  return '${m.toString().padLeft(2, '0')}:${r.toString().padLeft(2, '0')}';
}

String _fmtDuration(int seconds) {
  if (seconds < 60) return '${seconds}s';
  final m = seconds ~/ 60;
  final r = seconds % 60;
  return r == 0 ? '$m min' : '$m min $r s';
}

AppTone _toneForPercent(int percent) {
  if (percent >= 80) return AppTone.success;
  if (percent >= 50) return AppTone.warning;
  return AppTone.danger;
}

String _plural(int n, String one, [String? many]) =>
    '$n ${n == 1 ? one : (many ?? '${one}s')}';

// ═════════════════════════════ Test configuration ═════════════════════════════

/// Where a mock test's questions come from.
enum TestSource {
  offline('Offline Bank'),
  files('My Files'),
  mixed('Mixed');

  final String label;
  const TestSource(this.label);
}

/// Settings chosen on the "Mock test" screen and handed to the instructions
/// and test-taking screens.
class TestConfig {
  /// The subject chip that means every subject.
  static const mixedSubject = 'Mixed';

  final String subject;
  final int questionCount;
  final int durationMinutes;

  /// 1 = easy, 2 = medium, 3 = hard, null = mixed.
  final int? difficulty;

  final TestSource source;

  /// Submit by itself when the clock reaches zero. Off: the clock stops at
  /// zero and the student submits when ready.
  final bool autoSubmit;

  /// Keep explanations in the results and review.
  final bool showExplanations;

  /// Each wrong answer costs a quarter of a mark.
  final bool negativeMarking;

  /// A teacher's test: these exact questions, in this order, graded by the
  /// server. Null for ordinary mock tests.
  final List<McqQuestion>? fixedQuestions;

  /// `<teacherId>:<examId>` of the assigned test being taken, if any.
  final String? assignmentRef;

  /// Overrides the generated title (assigned tests keep the teacher's name).
  final String? customTitle;

  const TestConfig({
    required this.subject,
    this.questionCount = 10,
    this.durationMinutes = 15,
    this.difficulty,
    this.source = TestSource.offline,
    this.autoSubmit = true,
    this.showExplanations = true,
    this.negativeMarking = false,
    this.fixedQuestions,
    this.assignmentRef,
    String? title,
  }) : customTitle = title;

  /// The settings of a teacher's assigned test.
  factory TestConfig.assigned(AssignmentPaper paper) {
    final a = paper.assignment;
    return TestConfig(
      subject: a.subject.isEmpty ? mixedSubject : a.subject,
      questionCount: paper.questions.length,
      durationMinutes: a.durationMinutes < 1 ? 15 : a.durationMinutes,
      showExplanations: false,
      fixedQuestions: paper.questions,
      assignmentRef: a.ref,
      title: a.title,
    );
  }

  bool get isAssigned => assignmentRef != null;

  bool get allSubjects => subject == mixedSubject;

  String get difficultyLabel => switch (difficulty) {
    1 => 'Easy',
    2 => 'Medium',
    3 => 'Hard',
    _ => 'Mixed',
  };

  String get title =>
      customTitle ?? (allSubjects ? 'Mixed mock test' : '$subject mock test');

  /// "10 questions · 15 min"
  String get summary =>
      '${_plural(questionCount, 'question')} · $durationMinutes min';
}

/// Every question in the student's saved quizzes, once each.
List<McqQuestion> _fileQuestions(AppState state) {
  final seen = <String>{};
  return [
    for (final quiz in state.savedQuizzes)
      for (final q in quiz.questions)
        if (seen.add(q.id)) q,
  ];
}

/// Questions for the test: up to `config.questionCount`, distinct as far as
/// the chosen source allows. The offline bank prefers the chosen subject, then
/// fills from the others; a test built only from files may come up short.
List<McqQuestion> _buildTestQuestions(
  TestConfig config,
  List<McqQuestion> fromFiles,
) {
  final fixed = config.fixedQuestions;
  if (fixed != null) return List.of(fixed);
  final want = config.questionCount;
  final seen = <String>{};
  final out = <McqQuestion>[];

  void add(Iterable<McqQuestion> qs, int limit) {
    for (final q in qs) {
      if (out.length >= limit) return;
      if (seen.add(q.id)) out.add(q);
    }
  }

  if (config.source != TestSource.offline) {
    var pool = [...fromFiles]..shuffle(math.Random());
    final d = config.difficulty;
    if (d != null) {
      final matching = pool.where((q) => q.difficulty == d).toList();
      if (matching.length >= 3) pool = matching;
    }
    // Questions about the chosen subject come first; the rest top the test up.
    if (!config.allSubjects) {
      bool about(McqQuestion q) => SubjectCatalog.same(q.subject, config.subject);
      pool = [...pool.where(about), ...pool.where((q) => !about(q))];
    }
    add(pool, config.source == TestSource.files ? want : (want + 1) ~/ 2);
    if (config.source == TestSource.files) return out;
  }

  add(
    QuestionBank.pick(
      subject: config.allSubjects ? null : config.subject,
      count: want,
      difficulty: config.difficulty,
    ),
    want,
  );
  if (out.length < want) {
    final rest = QuestionBank.all.where((q) => !seen.contains(q.id)).toList();
    rest.sort((a, b) {
      final sa = a.subject == config.subject ? 0 : 1;
      final sb = b.subject == config.subject ? 0 : 1;
      return sa.compareTo(sb);
    });
    add(rest, want);
  }
  // Only if the whole bank is smaller than the request: cycle.
  var i = 0;
  while (out.length < want && out.isNotEmpty) {
    out.add(out[i++ % out.length]);
  }
  return out;
}

// ═════════════════════════════ Create test ═════════════════════════════

class CreateTestScreen extends StatefulWidget {
  const CreateTestScreen({super.key});

  @override
  State<CreateTestScreen> createState() => _CreateTestScreenState();
}

class _CreateTestScreenState extends State<CreateTestScreen> {
  /// The chip the student tapped; until then the first of their subjects that
  /// has offline questions (or Mixed when none does).
  String? _picked;
  int _count = 10;
  int _minutes = 15;
  int _difficulty = 0; // 0 = mixed
  TestSource _source = TestSource.offline;
  bool _autoSubmit = true;
  bool _showExplanations = true;
  bool _negativeMarking = false;

  String get _subject {
    final state = AppScope.read(context);
    final picked = _picked;
    if (picked == TestConfig.mixedSubject ||
        (picked != null && state.studySubjects.contains(picked))) {
      return picked!;
    }
    return state.studySubjects.firstWhere(
      SubjectCatalog.hasBank,
      orElse: () => TestConfig.mixedSubject,
    );
  }

  /// Questions the student has saved from their own files.
  int _fileCount = 0;

  /// A test from files alone cannot be longer than what they have saved.
  int get _effectiveCount =>
      _source == TestSource.files ? math.min(_count, _fileCount) : _count;

  TestConfig get _config => TestConfig(
    subject: _subject,
    questionCount: _effectiveCount,
    durationMinutes: _minutes,
    difficulty: _difficulty == 0 ? null : _difficulty,
    source: _source,
    autoSubmit: _autoSubmit,
    showExplanations: _showExplanations,
    negativeMarking: _negativeMarking,
  );

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    _fileCount = _fileQuestions(state).length;
    final noFiles = _source == TestSource.files && _fileCount == 0;
    final allSubjects = _subject == TestConfig.mixedSubject;
    final available = allSubjects
        ? QuestionBank.all.length
        : QuestionBank.all.where((q) => q.subject == _subject).length;
    final secsPer = (_minutes * 60 / math.max(1, _effectiveCount)).round();
    final pace = secsPer >= 60
        ? 'About ${_fmtDuration(secsPer)} per question.'
        : 'About $secsPer s per question. That is a tight pace.';

    return AppPage(
      title: 'Mock test',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _config.summary,
                  style: AppTypography.headline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                child: Text(
                  '${_config.subject} · ${_config.difficultyLabel}',
                  style: AppTypography.caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          AppButton(
            label: 'Continue',
            icon: CupertinoIcons.arrow_right,
            onPressed: noFiles
                ? null
                : () => pushPage(
                    context,
                    TestInstructionsScreen(config: _config),
                  ),
          ),
        ],
      ),
      children: [
        Text(
          'A timed, exam-style set from the offline question bank or your own '
          'files. Nothing is graded until you submit.',
          style: AppTypography.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.xl),
        const _FieldLabel('Subject'),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final s in [...state.studySubjects, TestConfig.mixedSubject])
              // IntrinsicWidth: AppChip centres its content and would
              // otherwise stretch to the full row inside a Wrap.
              IntrinsicWidth(
                child: AppChip(
                  label: s,
                  selected: s == _subject,
                  onTap: () => setState(() => _picked = s),
                ),
              ),
            IntrinsicWidth(
              child: AppChip(
                label: 'Add',
                icon: CupertinoIcons.plus_circle,
                onTap: () async {
                  final name = await promptAddSubject(context);
                  if (name != null && mounted) setState(() => _picked = name);
                },
              ),
            ),
          ],
        ),
        if (_source != TestSource.files &&
            !allSubjects &&
            _count > available) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            available == 0
                ? 'The offline bank has no $_subject questions, so they come '
                      'from other subjects. Choose My Files to be tested on '
                      'your own material.'
                : 'The offline bank has $available $_subject questions, so '
                      'the rest are drawn from other subjects.',
            style: AppTypography.caption,
          ),
        ],
        const SizedBox(height: AppSpacing.xl),
        AppSection(
          header: 'Length',
          footer: pace,
          children: [
            AppRow(
              title: 'Questions',
              trailing: AppStepper(
                value: _count,
                min: 5,
                max: 20,
                onChanged: (v) => setState(() => _count = v),
              ),
            ),
            AppRow(
              title: 'Duration',
              trailing: AppStepper(
                value: _minutes,
                min: 5,
                max: 60,
                step: 5,
                format: (v) => '$v min',
                onChanged: (v) => setState(() => _minutes = v),
              ),
            ),
          ],
        ),
        const _FieldLabel('Difficulty'),
        AppSegmented<int>(
          options: const {0: 'Mixed', 1: 'Easy', 2: 'Medium', 3: 'Hard'},
          value: _difficulty,
          onChanged: (v) => setState(() => _difficulty = v),
        ),
        const SizedBox(height: AppSpacing.lg),
        const _FieldLabel('Question source'),
        Row(
          children: [
            for (final src in TestSource.values) ...[
              if (src != TestSource.values.first)
                const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: AppChip(
                  label: src.label,
                  selected: src == _source,
                  onTap: () => setState(() => _source = src),
                ),
              ),
            ],
          ],
        ),
        if (_source != TestSource.offline) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            _fileCount == 0
                ? (_source == TestSource.files
                      ? 'Save a quiz from your files first (Practice › Quiz '
                            'from my files), then it appears here.'
                      : 'No saved quizzes yet, so every question comes from '
                            'the offline bank.')
                : _source == TestSource.files && _count > _fileCount
                ? 'Your saved quizzes have $_fileCount questions, so this '
                      'test will have $_fileCount.'
                : 'Drawing on $_fileCount questions from your saved quizzes.',
            style: AppTypography.caption.copyWith(
              color: _source == TestSource.files && _fileCount == 0
                  ? AppColors.errorText
                  : null,
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.xl),
        AppSection(
          header: 'Exam options',
          children: [
            AppSwitchRow(
              title: 'Auto-submit on timeout',
              value: _autoSubmit,
              onChanged: (v) => setState(() => _autoSubmit = v),
            ),
            AppSwitchRow(
              title: 'Show explanations after test',
              value: _showExplanations,
              onChanged: (v) => setState(() => _showExplanations = v),
            ),
            AppSwitchRow(
              title: 'Negative marking (−0.25)',
              value: _negativeMarking,
              onChanged: (v) => setState(() => _negativeMarking = v),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
      ],
    );
  }
}

class _FieldLabel extends StatelessWidget {
  final String text;
  const _FieldLabel(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: AppSpacing.sm),
    child: Text(
      text.toUpperCase(),
      style: AppTypography.caption.copyWith(
        letterSpacing: 0.4,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

// ═════════════════════════════ Instructions ═════════════════════════════

class TestInstructionsScreen extends StatefulWidget {
  final TestConfig config;
  const TestInstructionsScreen({super.key, required this.config});

  @override
  State<TestInstructionsScreen> createState() => _TestInstructionsScreenState();
}

class _TestInstructionsScreenState extends State<TestInstructionsScreen> {
  /// Rules the student has ticked, by index into [_rules].
  final Set<int> _read = {};

  TestConfig get _config => widget.config;

  late final List<_Rule> _rules = [
    _Rule(
      icon: CupertinoIcons.timer,
      title: 'Timed',
      text:
          'You have ${_config.durationMinutes} minutes. The clock starts as '
          'soon as you tap Start test.',
    ),
    const _Rule(
      icon: CupertinoIcons.flag_fill,
      color: AppColors.warning,
      title: 'Flag and revisit',
      text:
          'Flag any question for review and use the grid to jump back. You '
          'can change answers until you submit.',
    ),
    _Rule(
      icon: CupertinoIcons.checkmark_seal_fill,
      title: _config.autoSubmit ? 'Auto-submit at zero' : 'Manual submit',
      text: _config.autoSubmit
          ? 'When time runs out, your answers are submitted automatically. '
                'Unanswered questions count as skipped.'
          : 'The clock stops at zero but nothing is submitted until you do '
                'it. Unanswered questions count as skipped.',
    ),
    if (_config.negativeMarking)
      const _Rule(
        icon: CupertinoIcons.minus_circle_fill,
        color: AppColors.warning,
        title: 'Negative marking',
        text:
            'Each wrong answer costs 0.25 of a mark. Skipped questions cost '
            'nothing, so leave a question blank if you are unsure.',
      ),
    _Rule(
      icon: CupertinoIcons.sparkles,
      color: AppColors.textSecondary,
      title: 'No AI help',
      text:
          'Study chat and the solver are not available during the test. '
          '${_config.showExplanations ? 'Answers and explanations appear in your results.' : 'Your results show answers without explanations.'}',
    ),
  ];

  bool get _allRead => _read.length == _rules.length;

  void _toggle(int i) => setState(() {
    if (!_read.add(i)) _read.remove(i);
  });

  void _toggleAll() => setState(() {
    if (_allRead) {
      _read.clear();
    } else {
      _read.addAll([for (var i = 0; i < _rules.length; i++) i]);
    }
  });

  String get _gradingLine => _config.negativeMarking
      ? '+1 correct · −0.25 wrong · 0 skipped'
      : '+1 correct · 0 wrong · 0 skipped';

  void _explainGrading() {
    showAppAlert(
      context,
      title: 'Grading scheme',
      message: _config.negativeMarking
          ? 'Every correct answer earns 1 mark. Every wrong answer costs 0.25 '
                'of a mark, and skipped questions cost nothing. Your '
                'percentage never goes below 0.'
          : 'Every correct answer earns 1 mark. Wrong and skipped questions '
                'earn nothing and nothing is taken away.',
    );
  }

  Future<void> _start() async {
    final finished = await pushFullScreen<bool>(
      context,
      TestTakingScreen(config: _config),
    );
    // A submitted test replaces itself with the results, so tidy this screen
    // away underneath them: back from the results lands on "Mock test".
    if (finished == true && mounted) {
      final route = ModalRoute.of(context);
      if (route != null && route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = '${_config.questionCount} Qs • ${_config.durationMinutes}m';
    return AppPage(
      title: 'Instructions',
      bottom: LayoutBuilder(
        builder: (context, box) {
          final narrow = box.maxWidth < 360;
          final back = _BarPill(
            label: 'Go Back',
            icon: CupertinoIcons.chevron_left,
            onTap: () => Navigator.of(context).maybePop(),
          );
          final start = _BarPill(
            label: 'Start test',
            icon: CupertinoIcons.play_fill,
            iconAfter: true,
            primary: true,
            onTap: _allRead ? _start : null,
          );
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ReadAllRow(checked: _allRead, onTap: _toggleAll),
              const SizedBox(height: AppSpacing.md),
              if (narrow) ...[
                Text(summary, style: AppTypography.caption),
                const SizedBox(height: AppSpacing.sm),
              ],
              Container(
                padding: const EdgeInsets.all(AppSpacing.sm - 2),
                decoration: BoxDecoration(
                  color: AppColors.glassStrong,
                  borderRadius: BorderRadius.circular(AppRadius.full),
                  border: Border.all(color: AppColors.glassBorder),
                  boxShadow: AppShadows.float,
                ),
                child: Row(
                  children: [
                    if (narrow) ...[
                      Expanded(child: back),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(child: start),
                    ] else ...[
                      back,
                      Expanded(
                        child: Text(
                          summary,
                          textAlign: TextAlign.center,
                          style: AppTypography.bodySecondary,
                        ),
                      ),
                      start,
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
      children: [
        GlassSurface(
          padding: const EdgeInsets.all(AppSpacing.standard),
          child: Row(
            children: [
              const AppIconBadge(icon: CupertinoIcons.doc_text_fill, size: 44),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_config.title, style: AppTypography.headline),
                    const SizedBox(height: 2),
                    Text(
                      '${_config.summary} · ${_config.difficultyLabel}',
                      style: AppTypography.bodySecondary,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
        AppSection(
          header: 'Before you begin',
          children: [
            for (var i = 0; i < _rules.length; i++)
              AppRow(
                icon: _rules[i].icon,
                iconColor: _rules[i].color,
                title: _rules[i].title,
                subtitle: _rules[i].text,
                subtitleLines: 4,
                onTap: () => _toggle(i),
                trailing: _RuleBox(
                  checked: _read.contains(i),
                  label: 'Understood: ${_rules[i].title}',
                ),
              ),
          ],
        ),
        AppSection(
          children: [
            AppRow(
              icon: CupertinoIcons.doc_text_fill,
              title: 'Grading scheme',
              subtitle: _gradingLine,
              subtitleLines: 2,
              onTap: _explainGrading,
              trailing: const _TargetIcon(),
            ),
          ],
        ),
      ],
    );
  }
}

/// A pill inside the instructions action bar: soft tinted for secondary
/// actions, solid green with a glow for the primary one. Dims when [onTap] is
/// null.
class _BarPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool iconAfter;
  final bool primary;
  final VoidCallback? onTap;

  const _BarPill({
    required this.label,
    required this.icon,
    required this.onTap,
    this.iconAfter = false,
    this.primary = false,
  });

  @override
  Widget build(BuildContext context) {
    final fg = primary ? CupertinoColors.white : AppColors.textPrimary;
    final glyph = Icon(icon, size: primary ? 16 : 18, color: fg);
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      excludeSemantics: true,
      child: AppTap(
        onTap: onTap,
        child: Opacity(
          opacity: onTap == null ? 0.45 : 1,
          child: Container(
            height: 48,
            padding: EdgeInsets.symmetric(
              horizontal: primary ? AppSpacing.lg : AppSpacing.md,
            ),
            decoration: BoxDecoration(
              color: primary ? AppColors.primary : AppColors.inkSoft,
              borderRadius: BorderRadius.circular(AppRadius.full),
              border: primary ? null : Border.all(color: AppColors.glassBorder),
              boxShadow: primary && onTap != null
                  ? AppShadows.primaryGlow
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (!iconAfter) ...[glyph, const SizedBox(width: 6)],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.button.copyWith(color: fg),
                  ),
                ),
                if (iconAfter) ...[const SizedBox(width: 6), glyph],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bullseye with an arrow: the "Grading scheme" affordance (opens the details).
class _TargetIcon extends StatelessWidget {
  const _TargetIcon();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'About grading',
      excludeSemantics: true,
      child: SizedBox(
        width: 26,
        height: 26,
        child: CustomPaint(painter: _TargetPainter(AppColors.primary)),
      ),
    );
  }
}

class _TargetPainter extends CustomPainter {
  final Color color;
  const _TargetPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 26;
    final c = Offset(12 * k, 14 * k);
    final ring = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2 * k
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(c, 10 * k, ring);
    canvas.drawCircle(c, 5.5 * k, ring);
    canvas.drawCircle(c, 1.6 * k, Paint()..color = color);
    // Arrow flying into the centre from the top right.
    final tail = Offset(23 * k, 3 * k);
    canvas.drawLine(c, tail, ring..strokeWidth = 1.8 * k);
    final fletch = Path()
      ..moveTo(tail.dx, tail.dy)
      ..lineTo(tail.dx - 4.5 * k, tail.dy)
      ..moveTo(tail.dx, tail.dy)
      ..lineTo(tail.dx, tail.dy + 4.5 * k);
    canvas.drawPath(fletch, ring);
  }

  @override
  bool shouldRepaint(_TargetPainter old) => old.color != color;
}

class _Rule {
  final IconData icon;
  final Color color;
  final String title;
  final String text;

  const _Rule({
    required this.icon,
    this.color = AppColors.primary,
    required this.title,
    required this.text,
  });
}

/// "I read and understand the test rules": ticks every rule and unlocks Start.
class _ReadAllRow extends StatelessWidget {
  final bool checked;
  final VoidCallback onTap;

  const _ReadAllRow({required this.checked, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return AppTap(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            _RuleBox(
              checked: checked,
              label: 'I read and understand the rules',
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(
                'I read and understand the test rules',
                style: AppTypography.body,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RuleBox extends StatelessWidget {
  final bool checked;
  final String label;

  const _RuleBox({required this.checked, required this.label});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      checked: checked,
      label: label,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          color: checked ? AppColors.primary : const Color(0x00000000),
          shape: BoxShape.circle,
          border: Border.all(
            color: checked ? AppColors.primary : AppColors.textMuted,
            width: 1.5,
          ),
        ),
        child: checked
            ? const Icon(
                CupertinoIcons.checkmark_alt,
                size: 16,
                color: CupertinoColors.white,
              )
            : null,
      ),
    );
  }
}

// ═════════════════════════════ Test taking ═════════════════════════════

class TestTakingScreen extends StatefulWidget {
  final TestConfig config;
  const TestTakingScreen({super.key, required this.config});

  @override
  State<TestTakingScreen> createState() => _TestTakingScreenState();
}

class _TestTakingScreenState extends State<TestTakingScreen> {
  late final List<McqQuestion> _questions;
  late final List<int?> _answers;
  final Set<int> _flagged = {};
  int _index = 0;
  late int _remaining;
  Timer? _timer;
  bool _submitted = false;
  bool _sending = false;

  int get _totalSeconds => widget.config.durationMinutes * 60;
  int get _answeredCount => _answers.where((a) => a != null).length;

  @override
  void initState() {
    super.initState();
    _questions = _buildTestQuestions(
      widget.config,
      _fileQuestions(AppScope.read(context)),
    );
    _answers = List<int?>.filled(_questions.length, null);
    _remaining = _totalSeconds;
    _timer = Timer.periodic(const Duration(seconds: 1), _tick);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _tick(Timer t) {
    if (!mounted || _submitted) return;
    setState(() => _remaining--);
    if (_remaining <= 0) {
      t.cancel();
      if (widget.config.autoSubmit) {
        _finish(auto: true);
      } else {
        AppToast.show(
          context,
          'Time is up. Submit when you are ready.',
          icon: CupertinoIcons.timer,
          iconColor: AppColors.warning,
        );
      }
    }
  }

  void _go(int i) {
    if (i < 0 || i >= _questions.length || i == _index) return;
    setState(() => _index = i);
  }

  void _select(int option) => setState(() => _answers[_index] = option);

  void _toggleFlag() => setState(() {
    if (!_flagged.add(_index)) _flagged.remove(_index);
  });

  Future<void> _confirmLeave() async {
    if (_submitted) return;
    final leave = await showAppConfirm(
      context,
      title: 'Leave this test?',
      message:
          'Your answers will be lost and this attempt will not be '
          'saved.',
      confirmLabel: 'Leave test',
      cancelLabel: 'Keep going',
      destructive: true,
    );
    if (leave && mounted && !_submitted) {
      _timer?.cancel();
      Navigator.of(context).pop(false);
    }
  }

  Future<void> _confirmSubmit() async {
    if (_submitted) return;
    final unanswered = _questions.length - _answeredCount;
    final flagged = _flagged.length;
    final parts = <String>[
      if (unanswered > 0)
        '${_plural(unanswered, 'question')} unanswered'
      else
        'All ${_questions.length} questions answered',
      if (flagged > 0) '${_plural(flagged, 'question')} flagged for review',
    ];
    final ok = await showAppConfirm(
      context,
      title: 'Submit test?',
      message:
          '${parts.join('\n')}\n\nYou cannot change answers after '
          'submitting.',
      confirmLabel: 'Submit',
      cancelLabel: 'Keep working',
    );
    if (ok && mounted) _finish();
  }

  void _finish({bool auto = false}) {
    if (_submitted || !mounted) return;
    _submitted = true;
    _timer?.cancel();

    final state = AppScope.read(context);
    final elapsed = (_totalSeconds - _remaining).clamp(0, _totalSeconds);
    if (widget.config.isAssigned) {
      _sendAssigned(state, elapsed, auto: auto);
      return;
    }
    final attempt = QuizAttempt(
      id: state.newId('a'),
      title: widget.config.title,
      kind: AttemptKind.test,
      date: DateTime.now(),
      questions: List.of(_questions),
      answers: List.of(_answers),
      durationSeconds: elapsed,
      negativeMarking: widget.config.negativeMarking,
      hideExplanations: !widget.config.showExplanations,
    );
    state.recordAttempt(attempt);

    final nav = Navigator.of(context, rootNavigator: true);
    // Close any sheet or dialog that is open on top of the test.
    final route = ModalRoute.of(context);
    if (route != null) nav.popUntil((r) => r == route);
    if (auto) {
      AppToast.show(
        context,
        'Time is up. Your test was submitted.',
        icon: CupertinoIcons.timer,
        iconColor: AppColors.warning,
      );
    }
    nav.pushReplacement<void, bool>(
      CupertinoPageRoute<void>(
        builder: (_) => AttemptResultsScreen(attempt: attempt, fresh: true),
      ),
      result: true,
    );
  }

  /// Hands an assigned test to the server, which grades it. Nothing is lost if
  /// the network is down: the answers stay here until the student retries.
  Future<void> _sendAssigned(
    AppState state,
    int elapsed, {
    required bool auto,
  }) async {
    final ref = widget.config.assignmentRef!;
    final nav = Navigator.of(context, rootNavigator: true);
    final route = ModalRoute.of(context);
    if (route != null) nav.popUntil((r) => r == route);
    setState(() => _sending = true);
    if (auto) {
      AppToast.show(
        context,
        'Time is up. Submitting your test…',
        icon: CupertinoIcons.timer,
        iconColor: AppColors.warning,
      );
    }
    while (mounted) {
      try {
        await state.submitAssignment(ref, List.of(_answers), elapsed);
        break;
      } on ApiException catch (e) {
        if (e.code == 'already_submitted') {
          await state.refreshAssignments();
          break;
        }
        if (!mounted) return;
        if (e.code == 'assignment_closed') {
          await showAppAlert(
            context,
            title: 'This test is closed',
            message:
                'The deadline passed before your answers arrived, so they '
                'could not be accepted.',
          );
          if (mounted) Navigator.of(context).pop(false);
          return;
        }
        final retry = await showAppConfirm(
          context,
          title: 'Could not submit',
          message:
              '${e.message}\n\nYour answers are safe on this screen. Check '
              'your connection and try again.',
          confirmLabel: 'Try again',
          cancelLabel: 'Review answers',
        );
        if (!mounted) return;
        if (!retry) {
          setState(() {
            _sending = false;
            _submitted = false;
          });
          return;
        }
      }
    }
    if (!mounted) return;
    nav.pushReplacement<void, bool>(
      CupertinoPageRoute<void>(
        builder: (_) => AssignedResultScreen(assignmentRef: ref, fresh: true),
      ),
      result: true,
    );
  }

  Future<void> _openNavigator() async {
    final picked = await showAppSheet<int>(
      context,
      title: 'Questions',
      builder: (sheetContext) {
        final unanswered = _questions.length - _answeredCount;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.standard,
            AppSpacing.sm,
            AppSpacing.standard,
            AppSpacing.standard,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$_answeredCount answered · ${_flagged.length} flagged · '
                '$unanswered unanswered',
                style: AppTypography.bodySecondary,
              ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (var i = 0; i < _questions.length; i++)
                    _NavTile(
                      number: i + 1,
                      answered: _answers[i] != null,
                      flagged: _flagged.contains(i),
                      current: i == _index,
                      onTap: () => Navigator.of(sheetContext).pop(i),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.standard,
                runSpacing: AppSpacing.xs,
                children: [
                  _LegendDot(color: AppColors.primary, label: 'Answered'),
                  _LegendDot(color: AppColors.warning, label: 'Flagged'),
                  _LegendDot(color: AppColors.border, label: 'Unanswered'),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
              AppButton(
                label: 'Submit test',
                style: AppButtonStyle.tinted,
                onPressed: () => Navigator.of(sheetContext).pop(-1),
              ),
            ],
          ),
        );
      },
    );
    if (!mounted || picked == null) return;
    if (picked == -1) {
      _confirmSubmit();
    } else {
      _go(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _questions[_index];
    final isLast = _index == _questions.length - 1;
    final low = _remaining < 60;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          _page(q, isLast, low),
          if (_sending) const _SendingOverlay(),
        ],
      ),
    );
  }

  Widget _page(McqQuestion q, bool isLast, bool low) {
    return AppFlowPage(
        showBackButton: false,
        leading: GlassBackButton(
          icon: CupertinoIcons.xmark,
          label: 'Close test',
          color: AppColors.textPrimary,
          onPressed: _confirmLeave,
        ),
        titleWidget: _TimerPill(text: _fmtClock(_remaining), low: low),
        trailing: AppNavIconButton(
          icon: CupertinoIcons.square_grid_2x2,
          semanticLabel: 'Question navigator',
          onPressed: _openNavigator,
        ),
        bottom: QuestionNavBar(
          index: _index,
          total: _questions.length,
          onPrevious: _index == 0 ? null : () => _go(_index - 1),
          onNext: isLast ? _confirmSubmit : () => _go(_index + 1),
          nextLabel: isLast ? 'Submit' : 'Next',
          nextIcon: isLast
              ? CupertinoIcons.checkmark_alt
              : CupertinoIcons.arrow_right,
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Question ${_index + 1} of ${_questions.length}',
                          style: AppTypography.headline,
                        ),
                      ),
                      _FlagButton(
                        flagged: _flagged.contains(_index),
                        onTap: _toggleFlag,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  AppProgressBar(
                    value: _answeredCount / _questions.length,
                    height: 4,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '$_answeredCount of ${_questions.length} answered',
                    style: AppTypography.caption,
                  ),
                ],
              ),
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                child: SingleChildScrollView(
                  key: ValueKey<int>(_index),
                  padding: const EdgeInsets.all(AppSpacing.standard),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      QuestionCard(
                        topic: q.topic,
                        text: q.text,
                        options: q.options,
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      for (var i = 0; i < q.options.length; i++) ...[
                        _OptionTile(
                          letter: String.fromCharCode(65 + i),
                          text: q.options[i],
                          selected: _answers[_index] == i,
                          onTap: () => _select(i),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                      ],
                      if (_answers[_index] != null)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: CupertinoButton(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(44, 44),
                            onPressed: () =>
                                setState(() => _answers[_index] = null),
                            child: Text(
                              'Clear answer',
                              style: AppTypography.bodySecondary.copyWith(
                                color: AppColors.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
    );
  }
}

class _SendingOverlay extends StatelessWidget {
  const _SendingOverlay();

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.sheetFill.withValues(alpha: 0.86),
      child: const Center(child: AppLoader(label: 'Submitting your test…')),
    );
  }
}

class _TimerPill extends StatelessWidget {
  final String text;
  final bool low;
  const _TimerPill({required this.text, required this.low});

  @override
  Widget build(BuildContext context) {
    final fg = low ? AppColors.amberBadgeText : AppColors.textPrimary;
    return Semantics(
      label: 'Time remaining $text',
      child: Container(
        key: const ValueKey('test-timer'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: low ? AppColors.warningBg : AppColors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(AppRadius.full),
          border: low ? Border.all(color: AppColors.warning, width: 1) : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(CupertinoIcons.timer, size: 16, color: fg),
            const SizedBox(width: 4),
            Text(
              text,
              style: AppTypography.headline.copyWith(
                color: fg,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FlagButton extends StatelessWidget {
  final bool flagged;
  final VoidCallback onTap;
  const _FlagButton({required this.flagged, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = flagged ? AppColors.amberBadgeText : AppColors.textSecondary;
    return Semantics(
      button: true,
      toggled: flagged,
      label: flagged ? 'Remove flag' : 'Flag for review',
      child: AppTap(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                flagged ? CupertinoIcons.flag_fill : CupertinoIcons.flag,
                size: 18,
                color: flagged ? AppColors.warning : AppColors.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                flagged ? 'Flagged' : 'Flag',
                style: AppTypography.bodySecondary.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OptionTile extends StatelessWidget {
  final String letter;
  final String text;
  final bool selected;
  final VoidCallback onTap;

  const _OptionTile({
    required this.letter,
    required this.text,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: 'Option $letter, $text',
      excludeSemantics: true,
      child: AppTap(
        onTap: onTap,
        pressedOpacity: 0.7,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.md,
          ),
          decoration: BoxDecoration(
            color: selected ? AppColors.softMint : AppColors.glass,
            borderRadius: BorderRadius.circular(AppRadius.button),
            border: Border.all(
              color: selected ? AppColors.primary : AppColors.glassEdge,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected
                      ? AppColors.primary
                      : AppColors.surfaceContainerLow,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  letter,
                  style: AppTypography.bodySecondary.copyWith(
                    fontWeight: FontWeight.w700,
                    color: selected
                        ? CupertinoColors.white
                        : AppColors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  text,
                  style: AppTypography.body.copyWith(
                    fontSize: 16,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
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

class _NavTile extends StatelessWidget {
  final int number;
  final bool answered;
  final bool flagged;
  final bool current;
  final VoidCallback onTap;

  const _NavTile({
    required this.number,
    required this.answered,
    required this.flagged,
    required this.current,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final status = [
      answered ? 'answered' : 'unanswered',
      if (flagged) 'flagged',
      if (current) 'current',
    ].join(', ');
    return Semantics(
      button: true,
      label: 'Question $number, $status',
      excludeSemantics: true,
      child: AppTap(
        onTap: onTap,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: answered ? AppColors.primary : AppColors.glass,
                    borderRadius: BorderRadius.circular(AppRadius.button),
                    border: Border.all(
                      color: flagged
                          ? AppColors.warning
                          : current
                          ? AppColors.textPrimary
                          : AppColors.glassEdge,
                      width: flagged || current ? 2 : 1,
                    ),
                  ),
                  child: Text(
                    '$number',
                    style: AppTypography.headline.copyWith(
                      color: answered
                          ? CupertinoColors.white
                          : AppColors.textPrimary,
                    ),
                  ),
                ),
              ),
              if (flagged)
                Positioned(
                  top: -4,
                  right: -4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppColors.glass,
                      shape: BoxShape.circle,
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(2),
                      child: Icon(
                        CupertinoIcons.flag_fill,
                        size: 12,
                        color: AppColors.warning,
                      ),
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

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      const SizedBox(width: 6),
      Text(label, style: AppTypography.caption),
    ],
  );
}

// ═════════════════════════════ Flashcards ═════════════════════════════

enum _DeckFilter { due, all, mastered }

class FlashcardsDeckScreen extends StatefulWidget {
  const FlashcardsDeckScreen({super.key});

  @override
  State<FlashcardsDeckScreen> createState() => _FlashcardsDeckScreenState();
}

class _FlashcardsDeckScreenState extends State<FlashcardsDeckScreen> {
  _DeckFilter _filter = _DeckFilter.due;
  List<String> _queue = [];
  int _total = 0;
  int _done = 0;
  int _got = 0;
  int _again = 0;
  bool _flipped = false;
  int _serial = 0;
  bool _started = false;

  void _start(AppState state) {
    final now = DateTime.now();
    final cards = state.flashcards.where(
      (c) => switch (_filter) {
        _DeckFilter.due => c.isDue(now),
        _DeckFilter.all => true,
        _DeckFilter.mastered => c.mastered,
      },
    );
    _queue = [for (final c in cards) c.id];
    _total = _queue.length;
    _done = 0;
    _got = 0;
    _again = 0;
    _flipped = false;
    _serial++;
  }

  Flashcard? _current(AppState state) {
    while (_queue.isNotEmpty) {
      final id = _queue.first;
      for (final c in state.flashcards) {
        if (c.id == id) return c;
      }
      _queue.removeAt(0); // deleted elsewhere
      _total = math.max(0, _total - 1);
    }
    return null;
  }

  void _setFilter(AppState state, _DeckFilter f) {
    setState(() {
      _filter = f;
      _start(state);
    });
  }

  void _rate(AppState state, Flashcard card, SrsRating rating) {
    if (rating == SrsRating.again) return _sendBack(state, card);
    state.reviewFlashcard(card.id, rating);
    setState(() {
      _queue.removeAt(0);
      _done++;
      _got++;
      _flipped = false;
      _serial++;
    });
  }

  void _sendBack(AppState state, Flashcard card) {
    state.reviewFlashcard(card.id, SrsRating.again);
    setState(() {
      final id = _queue.removeAt(0);
      _queue.add(id);
      _again++;
      _flipped = false;
      _serial++;
    });
  }

  Future<void> _addCard(AppState state) async {
    final added = await showAppSheet<bool>(
      context,
      title: 'New flashcard',
      doneLabel: 'Cancel',
      builder: (_) => const _AddCardForm(),
    );
    if (added != true || !mounted) return;
    final card = state.flashcards.last;
    setState(() {
      if (_queue.isEmpty || _filter == _DeckFilter.mastered) {
        if (_filter == _DeckFilter.mastered) _filter = _DeckFilter.due;
        _start(state);
      } else {
        _queue.add(card.id);
        _total++;
      }
    });
    AppToast.show(context, 'Flashcard added');
  }

  Future<void> _delete(AppState state, Flashcard card) async {
    final ok = await showAppConfirm(
      context,
      title: 'Delete this card?',
      message: '“${card.front}” will be removed from your deck.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    state.removeFlashcard(card.id);
    setState(() {
      _queue.remove(card.id);
      _total = math.max(0, _total - 1);
      _flipped = false;
      _serial++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (!_started) {
      _started = true;
      _start(state);
    }
    final card = _current(state);
    final hasCards = state.flashcards.isNotEmpty;
    final inSession = card != null;
    final dueCount = state.dueFlashcardCount;
    final masteredCount = state.flashcards.where((c) => c.mastered).length;

    Widget body;
    if (!hasCards) {
      body = _centered(
        AppEmptyState(
          icon: CupertinoIcons.rectangle_stack,
          title: 'No flashcards yet',
          message:
              'Write your own, or ask the study chat to turn your notes '
              'into cards.',
          actionLabel: 'Add a card',
          onAction: () => _addCard(state),
        ),
        extra: AppButton(
          label: 'Open study chat',
          icon: CupertinoIcons.chat_bubble_2,
          style: AppButtonStyle.plain,
          expand: false,
          onPressed: () => pushPage(context, const AiStudyChatScreen()),
        ),
      );
    } else if (_total == 0 && !inSession) {
      body = _centered(
        AppEmptyState(
          icon: _filter == _DeckFilter.due
              ? CupertinoIcons.checkmark_seal
              : CupertinoIcons.rectangle_stack,
          title: _filter == _DeckFilter.due
              ? 'All caught up'
              : 'No mastered cards yet',
          message: _filter == _DeckFilter.due
              ? 'Nothing is due right now. Review the whole deck or add a '
                    'new card.'
              : 'Cards you keep getting right graduate to here.',
          actionLabel: 'Review all cards',
          onAction: () => _setFilter(state, _DeckFilter.all),
        ),
      );
    } else if (!inSession) {
      body = _centered(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppIconBadge(
              icon: CupertinoIcons.checkmark_seal_fill,
              size: 64,
            ),
            const SizedBox(height: AppSpacing.standard),
            Text('Session complete', style: AppTypography.title2),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'You reviewed ${_plural(_total, 'card')}: $_got scheduled for later'
              '${_again > 0 ? ', ${_plural(_again, 'time')} sent back to try again' : ''}.',
              textAlign: TextAlign.center,
              style: AppTypography.bodySecondary,
            ),
            const SizedBox(height: AppSpacing.xl),
            AppButton(
              label: 'Restart',
              icon: CupertinoIcons.arrow_counterclockwise,
              expand: false,
              onPressed: () => setState(() => _start(state)),
            ),
          ],
        ),
      );
    } else {
      body = _buildSession(state, card);
    }

    return AppFlowPage(
      title: 'Flashcards',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (inSession)
            AppNavIconButton(
              icon: CupertinoIcons.trash,
              semanticLabel: 'Delete card',
              color: AppColors.error,
              onPressed: () => _delete(state, card),
            ),
          AppNavIconButton(
            icon: CupertinoIcons.add,
            semanticLabel: 'Add card',
            onPressed: () => _addCard(state),
          ),
        ],
      ),
      bottom: inSession
          ? (_flipped
                ? Row(
                    children: [
                      for (final (i, r) in SrsRating.values.indexed) ...[
                        if (i > 0) const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: _RateButton(
                            rating: r,
                            hint: Srs.hint(card, r),
                            onTap: () => _rate(state, card, r),
                          ),
                        ),
                      ],
                    ],
                  )
                : AppButton(
                    label: 'Show answer',
                    onPressed: () => setState(() => _flipped = true),
                  ))
          : null,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.standard,
              AppSpacing.sm,
              AppSpacing.standard,
              AppSpacing.sm,
            ),
            child: AppSegmented<_DeckFilter>(
              options: {
                _DeckFilter.due: 'Due',
                _DeckFilter.all: 'All',
                _DeckFilter.mastered: 'Mastered',
              },
              value: _filter,
              onChanged: (f) => _setFilter(state, f),
            ),
          ),
          if (hasCards)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.standard + 4,
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '$dueCount due · $masteredCount mastered',
                  style: AppTypography.caption,
                ),
              ),
            ),
          Expanded(child: body),
        ],
      ),
    );
  }

  Widget _centered(Widget child, {Widget? extra}) => Center(
    child: SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, children: [child, ?extra]),
    ),
  );

  Widget _buildSession(AppState state, Flashcard card) {
    final position = math.min(_done + 1, _total);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$position of $_total',
                  style: AppTypography.headline,
                ),
              ),
              if (card.source.isNotEmpty)
                Flexible(
                  child: Text(
                    card.source,
                    style: AppTypography.caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          AppProgressBar(value: _done / _total, height: 4),
          const SizedBox(height: AppSpacing.lg),
          Semantics(
            button: true,
            onTap: () => setState(() => _flipped = !_flipped),
            hint: _flipped ? 'Showing the answer' : 'Double tap to reveal the answer',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _flipped = !_flipped),
              onHorizontalDragEnd: (d) {
                final v = d.primaryVelocity ?? 0;
                // Only after the answer is showing: a swipe is a rating.
                if (!_flipped) return;
                if (v > 250) {
                  _rate(state, card, SrsRating.good);
                } else if (v < -250) {
                  _sendBack(state, card);
                }
              },
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: _FlipCard(
                  key: ValueKey<int>(_serial),
                  front: card.front,
                  back: card.back,
                  flipped: _flipped,
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            _flipped
                ? 'Swipe right for Good, left for Again.'
                : 'Tap the card to reveal the answer.',
            style: AppTypography.caption,
          ),
        ],
      ),
    );
  }
}

class _RateButton extends StatelessWidget {
  final SrsRating rating;
  final String hint;
  final VoidCallback onTap;

  const _RateButton({
    required this.rating,
    required this.hint,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (rating) {
      SrsRating.again => ('Again', AppColors.error),
      SrsRating.hard => ('Hard', AppColors.warning),
      SrsRating.good => ('Good', AppColors.primaryDark),
      SrsRating.easy => ('Easy', AppColors.info),
    };
    return Semantics(
      button: true,
      label: '$label, back in $hint',
      excludeSemantics: true,
      child: AppTap(
        onTap: onTap,
        child: GlassSurface(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
          radius: AppRadius.button,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: AppTypography.headline.copyWith(color: color),
              ),
              const SizedBox(height: 2),
              Text(hint, style: AppTypography.caption),
            ],
          ),
        ),
      ),
    );
  }
}

class _FlipCard extends StatelessWidget {
  final String front;
  final String back;
  final bool flipped;

  const _FlipCard({
    super.key,
    required this.front,
    required this.back,
    required this.flipped,
  });

  Widget _face(String label, String text, TextStyle style) => GlassSurface(
    width: double.infinity,
    constraints: const BoxConstraints(minHeight: 260),
    padding: const EdgeInsets.all(AppSpacing.xl),
    radius: AppRadius.lg,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: AppTypography.caption.copyWith(
            letterSpacing: 0.6,
            fontWeight: FontWeight.w700,
            color: AppColors.primaryDark,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Text(text, style: style),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: flipped
          ? 'Answer: $back. Tap to show question.'
          : 'Question: $front. Tap to reveal answer.',
      excludeSemantics: true,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: flipped ? 1 : 0),
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeInOut,
        builder: (context, t, _) {
          final angle = t * math.pi;
          final showBack = angle > math.pi / 2;
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.0012)
              ..rotateY(angle),
            child: showBack
                ? Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.identity()..rotateY(math.pi),
                    child: _face(
                      'Answer',
                      back,
                      AppTypography.body.copyWith(fontSize: 18),
                    ),
                  )
                : _face('Question', front, AppTypography.title2),
          );
        },
      ),
    );
  }
}

class _AddCardForm extends StatefulWidget {
  const _AddCardForm();

  @override
  State<_AddCardForm> createState() => _AddCardFormState();
}

class _AddCardFormState extends State<_AddCardForm> {
  final _front = TextEditingController();
  final _back = TextEditingController();
  bool _tried = false;

  @override
  void dispose() {
    _front.dispose();
    _back.dispose();
    super.dispose();
  }

  void _save() {
    setState(() => _tried = true);
    if (_front.text.trim().isEmpty || _back.text.trim().isEmpty) return;
    AppScope.read(context).addFlashcard(
      _front.text.trim(),
      _back.text.trim(),
      source: 'Added by you',
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppTextField(
            label: 'Front',
            placeholder: 'Question or term',
            controller: _front,
            autofocus: true,
            minLines: 1,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => setState(() {}),
            errorText: _tried && _front.text.trim().isEmpty
                ? 'Add a question or term for the front.'
                : null,
          ),
          const SizedBox(height: AppSpacing.standard),
          AppTextField(
            label: 'Back',
            placeholder: 'Answer or definition',
            controller: _back,
            minLines: 3,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => setState(() {}),
            errorText: _tried && _back.text.trim().isEmpty
                ? 'Add the answer for the back.'
                : null,
          ),
          const SizedBox(height: AppSpacing.lg),
          AppButton(label: 'Add card', onPressed: _save),
        ],
      ),
    );
  }
}

// ═════════════════════════════ Profile & settings ═════════════════════════════

class ProfileAndSettingsScreen extends StatelessWidget {
  const ProfileAndSettingsScreen({super.key});

  static const _goals = [
    'Exam preparation',
    'Daily revision',
    'Deep understanding',
  ];

  /// What each goal leads to next: button label and a one-line reason.
  static const _goalSteps = [
    ('Take a mock test', 'A timed test shows where you stand before the exam.'),
    ('Review flashcards', 'A few minutes of cards a day keeps topics fresh.'),
    ('Ask AI', 'Ask "why" and "how" questions and get step-by-step answers.'),
  ];

  Future<void> _editProfile(BuildContext context) {
    return showAppSheet<void>(
      context,
      title: 'Edit profile',
      doneLabel: 'Cancel',
      builder: (_) => const _EditProfileForm(),
    );
  }

  Future<void> _pickGoal(BuildContext context) async {
    final state = AppScope.read(context);
    final current = _goals.indexOf(state.profile.studyGoal);
    final i = await showAppActionSheet(
      context,
      title: 'Study goal',
      message: 'What are you mainly studying for?',
      actions: _goals,
      selected: current < 0 ? null : current,
    );
    if (i == null || !context.mounted) return;
    state.updateProfile((p) => p.copyWith(studyGoal: _goals[i]));
    // Choosing a goal leads straight to the thing that goal is about.
    final (label, reason) = _goalSteps[i];
    final go = await showAppConfirm(
      context,
      title: 'Goal set: ${_goals[i]}',
      message: reason,
      confirmLabel: label,
      cancelLabel: 'Not now',
    );
    if (!go || !context.mounted) return;
    switch (i) {
      case 0:
        pushFullScreen(context, const CreateTestScreen());
      case 1:
        pushPage(context, const FlashcardsDeckScreen());
      default:
        pushFullScreen(context, const AiStudyChatScreen());
    }
  }

  Future<void> _pickDailyTarget(BuildContext context) async {
    final state = AppScope.read(context);
    final i = await showAppActionSheet(
      context,
      title: 'Daily study target',
      message: 'How long do you want to study each day?',
      actions: [for (final m in StudyTarget.options) StudyTarget.label(m)],
    );
    if (i == null || !context.mounted) return;
    final minutes = StudyTarget.options[i];
    state.updateProfile((p) => p.copyWith(dailyGoalMinutes: minutes));
    AppToast.show(context, 'Daily target set to ${StudyTarget.label(minutes)}');
  }

  Future<void> _switchRole(BuildContext context) async {
    final state = AppScope.read(context);
    final ok = await showAppConfirm(
      context,
      title: 'Switch to teacher view?',
      message:
          'You will see the teacher workspace: classes, lessons and '
          'exams.',
      confirmLabel: 'Switch',
    );
    if (ok) state.switchRole(UserRole.teacher);
  }

  Future<void> _signOut(BuildContext context) async {
    final state = AppScope.read(context);
    final ok = await showAppConfirm(
      context,
      title: 'Sign out?',
      message: 'You will return to the sign-in screen.',
      confirmLabel: 'Sign out',
      destructive: true,
    );
    if (ok) state.signOut();
  }

  /// Turning a permission on shows the system prompt first; the switch only
  /// flips on when it was allowed.
  Future<void> _setPermission(
    BuildContext context,
    DevicePermission permission,
    bool on,
    AppSettings Function(AppSettings, bool) apply,
  ) async {
    final state = AppScope.read(context);
    final allowed = on ? await askForPermission(context, permission) : false;
    state.updateSettings((s) => apply(s, allowed));
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final p = state.profile;
    final s = state.settings;
    final tests = state.attempts
        .where((a) => a.kind == AttemptKind.test)
        .length;
    final mastered = state.flashcards.where((c) => c.mastered).length;
    final details = [
      if (p.affiliation.isNotEmpty) p.affiliation,
      if (p.institution.isNotEmpty) p.institution,
    ].join(' · ');

    void set(AppSettings Function(AppSettings) f) => state.updateSettings(f);

    return AppPage(
      title: 'Profile',
      showBackButton: false,
      children: [
        // Header card
        GlassSurface(
          padding: const EdgeInsets.all(AppSpacing.standard),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const ProfileAvatar(size: 64),
                  const SizedBox(width: AppSpacing.standard),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.name,
                          style: AppTypography.title2,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          p.email,
                          style: AppTypography.bodySecondary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (details.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            details,
                            style: AppTypography.caption,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.standard),
              AppButton(
                label: 'Edit profile',
                icon: CupertinoIcons.pencil,
                style: AppButtonStyle.tinted,
                height: 44,
                onPressed: () => _editProfile(context),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        // Stats
        Row(
          children: [
            Expanded(
              child: AppStat(
                value: '$tests',
                label: 'Tests taken',
                icon: CupertinoIcons.doc_text,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: AppStat(
                value: state.attempts.isEmpty ? '–' : '${state.averageScore}%',
                label: 'Average score',
                icon: CupertinoIcons.chart_bar,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Expanded(
              child: AppStat(
                value: '${state.streakDays}',
                label: state.streakDays == 1 ? 'Day streak' : 'Day streak',
                icon: CupertinoIcons.flame,
                color: AppColors.warning,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: AppStat(
                value: '$mastered',
                label: 'Cards mastered',
                icon: CupertinoIcons.rectangle_stack,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),

        const AppSection(header: 'Plan', children: [SubscriptionSettingsRow()]),

        AppSection(
          header: 'Study',
          children: [
            AppRow(
              icon: CupertinoIcons.calendar,
              title: 'Study calendar',
              value: '${state.sessions.length} scheduled',
              chevron: true,
              onTap: () => pushPage(context, const StudyCalendarScreen()),
            ),
            AppRow(
              icon: CupertinoIcons.book_fill,
              title: 'My subjects',
              value: p.subjects.isEmpty ? 'None yet' : '${p.subjects.length}',
              chevron: true,
              onTap: () => pushPage(context, const SubjectsScreen()),
            ),
            AppRow(
              icon: CupertinoIcons.rectangle_stack_fill,
              title: 'Flashcards',
              value: '${state.flashcards.length}',
              chevron: true,
              onTap: () => pushPage(context, const FlashcardsDeckScreen()),
            ),
            AppRow(
              icon: CupertinoIcons.clock_fill,
              title: 'Practice & test history',
              value: '${state.attempts.length}',
              chevron: true,
              onTap: () => pushPage(context, const AttemptHistoryScreen()),
            ),
            AppRow(
              icon: CupertinoIcons.scope,
              title: 'Study goal',
              value: p.studyGoal.isEmpty ? 'Not set' : p.studyGoal,
              chevron: true,
              onTap: () => _pickGoal(context),
            ),
            AppRow(
              icon: CupertinoIcons.clock_fill,
              title: 'Daily study target',
              value: StudyTarget.label(p.dailyGoalMinutes),
              chevron: true,
              onTap: () => _pickDailyTarget(context),
            ),
          ],
        ),

        AppSection(
          header: 'Preferences',
          children: [
            const AppearanceRow(),
            const StudyRemindersRow(),
            if (s.studyReminders && ReminderService.instance.supported)
              const ReminderTimeRow(),
            AppSwitchRow(
              icon: CupertinoIcons.bell_fill,
              title: 'Push notifications',
              value: s.pushNotifications,
              onChanged: (v) => set((x) => x.copyWith(pushNotifications: v)),
            ),
            AppSwitchRow(
              icon: CupertinoIcons.checkmark_shield_fill,
              title: 'Grounded answers only',
              subtitle: 'Answer from your notes, not general knowledge',
              value: s.groundedAnswersOnly,
              onChanged: (v) => set((x) => x.copyWith(groundedAnswersOnly: v)),
            ),
            AppSwitchRow(
              icon: CupertinoIcons.waveform,
              title: 'Haptic feedback',
              value: s.haptics,
              onChanged: (v) => set((x) => x.copyWith(haptics: v)),
            ),
            AppSwitchRow(
              icon: CupertinoIcons.cloud_download_fill,
              title: 'Offline notes',
              subtitle: 'Keep your library available without a connection',
              value: s.offlineNotes,
              onChanged: (v) => set((x) => x.copyWith(offlineNotes: v)),
            ),
          ],
        ),

        AppSection(
          header: 'Privacy',
          footer:
              'Your device asks for camera and microphone access the first '
              'time you use them. Notifications are requested when you turn '
              'them on.',
          children: [
            AppSwitchRow(
              icon: CupertinoIcons.camera_fill,
              title: 'Camera',
              subtitle: 'For scanning notes',
              value: s.cameraPermission,
              onChanged: (v) => _setPermission(
                context,
                DevicePermission.camera,
                v,
                (x, on) => x.copyWith(cameraPermission: on),
              ),
            ),
            AppSwitchRow(
              icon: CupertinoIcons.mic_fill,
              title: 'Microphone',
              subtitle: 'For voice questions',
              value: s.micPermission,
              onChanged: (v) => _setPermission(
                context,
                DevicePermission.microphone,
                v,
                (x, on) => x.copyWith(micPermission: on),
              ),
            ),
            AppSwitchRow(
              icon: CupertinoIcons.app_badge_fill,
              title: 'Notifications',
              subtitle: 'For reminders and results',
              value: s.notificationPermission,
              onChanged: (v) => _setPermission(
                context,
                DevicePermission.notifications,
                v,
                (x, on) => x.copyWith(notificationPermission: on),
              ),
            ),
          ],
        ),

        const FeedbackSection(),

        AppSection(
          header: 'About',
          children: [
            AppRow(
              icon: CupertinoIcons.info_circle_fill,
              iconColor: AppColors.textSecondary,
              title: 'Version',
              value: '1.4.7',
              onTap: () => AppToast.show(
                context,
                'StudyBuddy 1.4.7 (demo build)',
                icon: CupertinoIcons.info_circle_fill,
                iconColor: AppColors.accentGreen,
              ),
            ),
            AppRow(
              icon: CupertinoIcons.doc_plaintext,
              iconColor: AppColors.textSecondary,
              title: 'Terms of use',
              chevron: true,
              onTap: () => showLegal(context, LegalDoc.terms),
            ),
            AppRow(
              icon: CupertinoIcons.lock_shield_fill,
              iconColor: AppColors.textSecondary,
              title: 'Privacy policy',
              chevron: true,
              onTap: () => showLegal(context, LegalDoc.privacy),
            ),
          ],
        ),

        AppSection(
          header: 'Account',
          children: [
            if (state.isRemote) ...[
              AppRow(
                icon: CupertinoIcons.rectangle_stack,
                title: 'My classes',
                subtitle: state.enrollments.isEmpty
                    ? 'Join a class with a code'
                    : '${state.enrollments.length} joined',
                chevron: true,
                onTap: () => pushPage(context, const MyClassesScreen()),
              ),
              AppRow(
                icon: CupertinoIcons.lock_shield,
                title: 'Password & security',
                subtitle: 'Devices, password, delete account',
                chevron: true,
                onTap: () => pushPage(context, const SecurityScreen()),
              ),
            ] else
              // A real account's type is fixed at sign-up.
              AppRow(
                icon: CupertinoIcons.arrow_right_arrow_left,
                title: 'Switch to teacher view',
                chevron: true,
                onTap: () => _switchRole(context),
              ),
            AppRow(
              icon: CupertinoIcons.square_arrow_right,
              title: 'Sign out',
              destructive: true,
              onTap: () => _signOut(context),
            ),
          ],
        ),
      ],
    );
  }
}

class _EditProfileForm extends StatefulWidget {
  const _EditProfileForm();

  @override
  State<_EditProfileForm> createState() => _EditProfileFormState();
}

class _EditProfileFormState extends State<_EditProfileForm> {
  late final TextEditingController _name;
  late final TextEditingController _email;
  late final TextEditingController _affiliation;
  late final TextEditingController _institution;
  bool _tried = false;

  @override
  void initState() {
    super.initState();
    final p = AppScope.read(context).profile;
    _name = TextEditingController(text: p.name);
    _email = TextEditingController(text: p.email);
    _affiliation = TextEditingController(text: p.affiliation);
    _institution = TextEditingController(text: p.institution);
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _affiliation.dispose();
    _institution.dispose();
    super.dispose();
  }

  String? get _nameError =>
      _tried && _name.text.trim().isEmpty ? 'Enter your name.' : null;

  String? get _emailError {
    if (!_tried) return null;
    final e = _email.text.trim();
    if (e.isEmpty) return 'Enter your email address.';
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e)) {
      return 'Enter a valid email, like name@school.edu.';
    }
    return null;
  }

  void _save() {
    setState(() => _tried = true);
    if (_nameError != null || _emailError != null) return;
    AppScope.read(context).updateProfile(
      (p) => p.copyWith(
        name: _name.text.trim(),
        email: _email.text.trim(),
        affiliation: _affiliation.text.trim(),
        institution: _institution.text.trim(),
      ),
    );
    Navigator.of(context).pop();
    AppToast.show(context, 'Profile updated');
  }

  @override
  Widget build(BuildContext context) {
    void refresh(String _) => setState(() {});
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppTextField(
            label: 'Name',
            controller: _name,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            onChanged: refresh,
            errorText: _nameError,
          ),
          const SizedBox(height: AppSpacing.md),
          AppTextField(
            label: 'Email',
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            onChanged: refresh,
            errorText: _emailError,
          ),
          const SizedBox(height: AppSpacing.md),
          AppTextField(
            label: 'Programme or year',
            placeholder: 'Undergraduate · Year 2',
            controller: _affiliation,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: AppSpacing.md),
          AppTextField(
            label: 'Institution',
            placeholder: 'University or school',
            controller: _institution,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: AppSpacing.lg),
          AppButton(label: 'Save changes', onPressed: _save),
        ],
      ),
    );
  }
}

// ═════════════════════════════ Attempt history ═════════════════════════════

enum _HistoryFilter { all, practice, tests }

class AttemptHistoryScreen extends StatefulWidget {
  const AttemptHistoryScreen({super.key});

  @override
  State<AttemptHistoryScreen> createState() => _AttemptHistoryScreenState();
}

class _AttemptHistoryScreenState extends State<AttemptHistoryScreen> {
  _HistoryFilter _filter = _HistoryFilter.all;

  Widget _row(BuildContext context, QuizAttempt a) {
    final isTest = a.kind == AttemptKind.test;
    final dur = a.durationSeconds > 0
        ? ' · ${_fmtDuration(a.durationSeconds)}'
        : '';
    return AppRow(
      icon: isTest
          ? CupertinoIcons.doc_text_fill
          : CupertinoIcons.pencil_circle_fill,
      iconColor: isTest ? AppColors.info : AppColors.primary,
      title: a.title,
      subtitle: '${_fmtDate(a.date)} · ${_plural(a.total, 'question')}$dur',
      trailing: AppPill('${a.percent}%', tone: _toneForPercent(a.percent)),
      chevron: true,
      onTap: () => pushPage(context, AttemptResultsScreen(attempt: a)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = AppScope.of(context).attempts;
    final practice = all.where((a) => a.kind == AttemptKind.practice).toList();
    final tests = all.where((a) => a.kind == AttemptKind.test).toList();

    final showPractice = _filter != _HistoryFilter.tests;
    final showTests = _filter != _HistoryFilter.practice;
    final visible = [if (showPractice) ...practice, if (showTests) ...tests];

    return AppPage(
      title: 'History',
      children: [
        AppSegmented<_HistoryFilter>(
          options: const {
            _HistoryFilter.all: 'All',
            _HistoryFilter.practice: 'Practice',
            _HistoryFilter.tests: 'Tests',
          },
          value: _filter,
          onChanged: (f) => setState(() => _filter = f),
        ),
        const SizedBox(height: AppSpacing.lg),
        if (visible.isEmpty)
          AppEmptyState(
            icon: CupertinoIcons.clock,
            title: all.isEmpty
                ? 'No attempts yet'
                : _filter == _HistoryFilter.tests
                ? 'No tests yet'
                : 'No practice sets yet',
            message: _filter == _HistoryFilter.tests || all.isEmpty
                ? 'Take a timed mock test and your results will appear here.'
                : 'Finish a practice set and it will appear here.',
            actionLabel: 'Take a mock test',
            onAction: () => pushFullScreen(context, const CreateTestScreen()),
          )
        else ...[
          if (showPractice && practice.isNotEmpty)
            AppSection(
              header: 'Practice',
              children: [for (final a in practice) _row(context, a)],
            ),
          if (showTests && tests.isNotEmpty)
            AppSection(
              header: 'Tests',
              children: [for (final a in tests) _row(context, a)],
            ),
        ],
      ],
    );
  }
}
