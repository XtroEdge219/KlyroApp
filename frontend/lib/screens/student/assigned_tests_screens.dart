import 'package:flutter/cupertino.dart';

import '../../core/services/api/api_client.dart';
import '../../core/services/classroom/assignments.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_loader.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/ios_widgets.dart';
import '../../models/models.dart';
import 'student_attempt_review.dart';
import 'student_tests_and_profile.dart';

// Tests a teacher handed to the student's classes: the list, taking one with
// the mock-test engine, and the result (graded by the server).

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _day(DateTime d) => '${d.day} ${_months[d.month - 1]}';

String _time(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  return '$h:$m ${d.hour < 12 ? 'AM' : 'PM'}';
}

/// "Due in 3 hours", "Due tomorrow", "Overdue" … for an open assignment.
String dueLabel(Assignment a, DateTime now) {
  final due = a.dueAt;
  if (due == null) return 'No deadline';
  final left = due.difference(now);
  if (left.isNegative) return 'Past due';
  if (left < const Duration(hours: 1)) {
    final m = left.inMinutes < 1 ? 1 : left.inMinutes;
    return 'Due in $m min';
  }
  if (left < const Duration(hours: 24)) return 'Due in ${left.inHours} h';
  final today = DateTime(now.year, now.month, now.day);
  final days = DateTime(due.year, due.month, due.day).difference(today).inDays;
  return days == 1 ? 'Due tomorrow' : 'Due ${_day(due)}';
}

String _plural(int n, String one) => '$n ${n == 1 ? one : '${one}s'}';

/// Runs [work] behind a blocking spinner and returns its result, or null when
/// it failed (after telling the student why).
Future<T?> _withSpinner<T>(
  BuildContext context,
  String label,
  Future<T> Function() work,
) async {
  final nav = Navigator.of(context, rootNavigator: true);
  showCupertinoDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: Center(child: AppLoader(label: label)),
    ),
  );
  T? result;
  ApiException? failure;
  try {
    result = await work();
  } on ApiException catch (e) {
    failure = e;
  }
  nav.pop();
  if (failure == null) return result;
  if (context.mounted) {
    await showAppAlert(
      context,
      title: failure.code == 'assignment_closed'
          ? 'This test is closed'
          : 'Could not open the test',
      message: failure.network
          ? 'Check your connection and try again.'
          : failure.message,
    );
  }
  return null;
}

/// Opens [a]: its result when handed in, otherwise the instructions and test.
Future<void> openAssignment(BuildContext context, Assignment a) async {
  if (a.submitted) {
    await pushPage<void>(context, AssignedResultScreen(assignmentRef: a.ref));
    return;
  }
  if (a.closed) {
    AppToast.show(
      context,
      'This test closed on ${a.dueAt == null ? 'its deadline' : _day(a.dueAt!)}.',
      icon: CupertinoIcons.lock_fill,
      iconColor: AppColors.warning,
    );
    return;
  }
  final state = AppScope.read(context);
  final paper = await _withSpinner(
    context,
    'Opening test…',
    () => state.assignmentPaper(a.ref),
  );
  if (paper == null || !context.mounted) return;
  if (paper.questions.isEmpty) {
    await showAppAlert(
      context,
      title: 'No questions yet',
      message: 'Your teacher has not added questions to this test.',
    );
    return;
  }
  // Over the tab bar, like the mock test: an exam flow has no tabs.
  await pushFullScreen<void>(
    context,
    TestInstructionsScreen(config: TestConfig.assigned(paper)),
  );
  if (context.mounted) await state.refreshAssignments();
}

AppTone _toneFor(Assignment a, DateTime now) {
  if (a.submitted) return AppTone.success;
  if (a.closed) return AppTone.danger;
  return a.dueSoon(now) ? AppTone.warning : AppTone.info;
}

/// One assigned test as a list row.
class AssignmentRow extends StatelessWidget {
  final Assignment assignment;
  const AssignmentRow({super.key, required this.assignment});

  @override
  Widget build(BuildContext context) {
    final a = assignment;
    final now = DateTime.now();
    final who = [
      if (a.className.isNotEmpty) a.className,
      if (a.teacherName.isNotEmpty) a.teacherName,
    ].join(' · ');
    final label = a.submitted
        ? '${a.result!.percent}%'
        : a.closed
        ? 'Missed'
        : dueLabel(a, now);
    return AppRow(
      icon: a.submitted
          ? CupertinoIcons.checkmark_seal_fill
          : CupertinoIcons.doc_text_fill,
      iconColor: a.closed && !a.submitted
          ? AppColors.error
          : AppColors.primary,
      title: a.title,
      subtitle:
          '$who\n${_plural(a.questionCount, 'question')} · ${a.durationMinutes} min',
      subtitleLines: 2,
      trailing: AppPill(label, tone: _toneFor(a, now)),
      chevron: true,
      onTap: () => openAssignment(context, a),
    );
  }
}

// ───────────────────────────── The list ─────────────────────────────

class AssignedTestsScreen extends StatefulWidget {
  const AssignedTestsScreen({super.key});

  @override
  State<AssignedTestsScreen> createState() => _AssignedTestsScreenState();
}

class _AssignedTestsScreenState extends State<AssignedTestsScreen> {
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await AppScope.read(context).refreshAssignments();
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final all = AppScope.of(context).assignments;
    final todo = all.where((a) => a.pending).toList();
    final done = all.where((a) => a.submitted).toList();
    final missed = all.where((a) => !a.pending && !a.submitted).toList();

    return AppPage(
      title: 'Assigned tests',
      onRefresh: _load,
      children: [
        if (all.isEmpty && _loading)
          const Padding(
            padding: EdgeInsets.only(top: AppSpacing.xxl),
            child: AppLoader(label: 'Loading your tests…'),
          )
        else if (all.isEmpty)
          const AppEmptyState(
            icon: CupertinoIcons.doc_text,
            title: 'Nothing assigned',
            message:
                'When a teacher assigns a test to your class it shows up here '
                'and you get a notification. Join a class from Profile › My '
                'classes.',
          )
        else ...[
          if (todo.isNotEmpty)
            AppSection(
              header: 'To do',
              children: [for (final a in todo) AssignmentRow(assignment: a)],
            ),
          if (done.isNotEmpty)
            AppSection(
              header: 'Handed in',
              children: [for (final a in done) AssignmentRow(assignment: a)],
            ),
          if (missed.isNotEmpty)
            AppSection(
              header: 'Closed',
              footer: 'These closed before you handed them in.',
              children: [for (final a in missed) AssignmentRow(assignment: a)],
            ),
        ],
      ],
    );
  }
}

/// Home / Practice block: the next open tests, or nothing at all.
class AssignedToYouSection extends StatelessWidget {
  final int limit;
  const AssignedToYouSection({super.key, this.limit = 3});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final open = state.pendingAssignments;
    if (open.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionTitle(
            'Assigned to you',
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            actionLabel: state.assignments.length > limit ? 'See all' : null,
            onAction: () => pushPage(context, const AssignedTestsScreen()),
          ),
          AppSection(
            margin: EdgeInsets.zero,
            children: [
              for (final a in open.take(limit)) AssignmentRow(assignment: a),
            ],
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Result ─────────────────────────────

class AssignedResultScreen extends StatefulWidget {
  final String assignmentRef;

  /// Right after submitting: no back button, the test flow was replaced.
  final bool fresh;

  const AssignedResultScreen({
    super.key,
    required this.assignmentRef,
    this.fresh = false,
  });

  @override
  State<AssignedResultScreen> createState() => _AssignedResultScreenState();
}

class _AssignedResultScreenState extends State<AssignedResultScreen> {
  bool _opening = false;

  Assignment? _find(AppState s) {
    for (final a in s.assignments) {
      if (a.ref == widget.assignmentRef) return a;
    }
    return null;
  }

  Future<void> _review() async {
    if (_opening) return;
    setState(() => _opening = true);
    final state = AppScope.read(context);
    try {
      final paper = await state.assignmentPaper(widget.assignmentRef);
      if (!mounted) return;
      final answers = paper.answers ?? const <int?>[];
      final attempt = QuizAttempt(
        id: 'assigned-${widget.assignmentRef}',
        title: paper.assignment.title,
        kind: AttemptKind.test,
        date: paper.assignment.result?.submittedAt ?? DateTime.now(),
        questions: paper.questions,
        answers: [
          for (var i = 0; i < paper.questions.length; i++)
            i < answers.length ? answers[i] : null,
        ],
        durationSeconds: paper.assignment.result?.durationSeconds ?? 0,
        hideExplanations: true,
      );
      await pushPage<void>(context, AttemptResultsScreen(attempt: attempt));
    } on ApiException catch (e) {
      if (mounted) {
        await showAppAlert(
          context,
          title: 'Could not load the answers',
          message: e.network ? 'Check your connection and try again.' : e.message,
        );
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = _find(AppScope.of(context));
    final r = a?.result;
    if (a == null || r == null) {
      return AppFlowPage(
        title: 'Result',
        showBackButton: !widget.fresh,
        child: const AppLoader(label: 'Loading result…'),
      );
    }
    final mins = (r.durationSeconds / 60).ceil();
    final released = r.revealed;
    final due = a.dueAt;
    return AppFlowPage(
      title: 'Result',
      showBackButton: !widget.fresh,
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (released)
            AppButton(
              label: 'Review answers',
              icon: CupertinoIcons.list_bullet,
              loading: _opening,
              onPressed: _review,
            ),
          if (released) const SizedBox(height: AppSpacing.sm),
          AppButton(
            label: widget.fresh ? 'Done' : 'Back to tests',
            style: released ? AppButtonStyle.tinted : AppButtonStyle.filled,
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
      child: ListView(
        padding: const EdgeInsets.all(AppSpacing.standard),
        children: [
          AppCard(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              children: [
                Text(
                  a.title,
                  textAlign: TextAlign.center,
                  style: AppTypography.headline,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  [
                    if (a.className.isNotEmpty) a.className,
                    if (a.subject.isNotEmpty) a.subject,
                  ].join(' · '),
                  textAlign: TextAlign.center,
                  style: AppTypography.footnote,
                ),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  '${r.percent}%',
                  style: AppTypography.largeTitle.copyWith(
                    fontSize: 56,
                    height: 1,
                    color: r.percent >= 50
                        ? AppColors.primaryDark
                        : AppColors.errorText,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  '${r.score} of ${r.total} marks',
                  style: AppTypography.bodySecondary,
                ),
                const SizedBox(height: AppSpacing.md),
                AppProgressBar(value: r.percent / 100, height: 8),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          AppSection(
            margin: const EdgeInsets.only(bottom: AppSpacing.md),
            children: [
              AppRow(
                icon: CupertinoIcons.paperplane_fill,
                title: 'Handed in',
                value: '${_day(r.submittedAt)}, ${_time(r.submittedAt)}',
              ),
              AppRow(
                icon: CupertinoIcons.timer,
                title: 'Time taken',
                value: mins <= 1 ? 'Under a minute' : '$mins min',
              ),
              AppRow(
                icon: CupertinoIcons.person_2_fill,
                title: 'Marked by',
                value: a.teacherName.isEmpty ? 'Your teacher' : a.teacherName,
              ),
            ],
          ),
          if (!released)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
              child: Text(
                due == null
                    ? 'The answer key opens shortly.'
                    : 'The answer key opens after the deadline '
                          '(${_day(due)}, ${_time(due)}), so classmates '
                          'who have not finished cannot see it. Your teacher '
                          'can already see your result.',
                style: AppTypography.footnote,
              ),
            ),
        ],
      ),
    );
  }
}
