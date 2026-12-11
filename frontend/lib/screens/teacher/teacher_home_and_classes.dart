import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../../core/navigation/tab_nav.dart';
import '../../core/services/api/api_client.dart';
import '../../core/services/classroom/class_roster.dart';
import '../../core/services/greeting.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_loader.dart';
import '../../core/widgets/glass.dart';
import '../../core/widgets/greeting_builder.dart';
import '../../core/widgets/ios_widgets.dart';
import '../../models/models.dart';
import '../shared/account_access_screens.dart';
import '../shared/feedback_screen.dart';
import '../shared/profile_photo.dart';
import '../shared/subscription_screens.dart';
import 'papers/question_bank_screen.dart';
import 'papers/question_papers_screen.dart';
import 'teacher_lesson_and_assessment.dart';
import 'teacher_lessons.dart';
import 'teacher_omr_and_grading.dart';

// ───────────────────────────── Shared helpers ─────────────────────────────

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String _ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'Just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

String _plural(int n, String one, [String? many]) =>
    '$n ${n == 1 ? one : (many ?? '${one}s')}';

String _initials(String name) {
  final parts = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '?';
  if (parts.length == 1) return parts.first[0].toUpperCase();
  return (parts.first[0] + parts.last[0]).toUpperCase();
}

/// Average of the papers graded in the class's exams (0 = nothing graded yet).
int _classAverage(AppState state, ClassRoom c) =>
    ClassRoster.paperAverage(state.exams, classId: c.id) ?? 0;

String _shortDate(DateTime d) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final l = d.toLocal();
  final now = DateTime.now();
  return '${l.day} ${months[l.month - 1]}'
      '${l.year == now.year ? '' : ' ${l.year}'}';
}

AppTone _bandTone(int avg) {
  if (avg <= 0) return AppTone.neutral;
  if (avg >= 80) return AppTone.success;
  if (avg >= 65) return AppTone.warning;
  return AppTone.danger;
}

/// Tone for a real mark; null = nothing graded (a genuine 0% is still red).
AppTone _markTone(int? percent) =>
    percent == null ? AppTone.neutral : _bandTone(percent < 1 ? 1 : percent);

Color _bandColor(int avg) {
  if (avg <= 0) return AppColors.textMuted;
  if (avg >= 80) return AppColors.primary;
  if (avg >= 65) return AppColors.warning;
  return AppColors.error;
}

String _bandLabel(int avg) {
  if (avg <= 0) return 'Not graded yet';
  if (avg >= 90) return 'Excelling';
  if (avg >= 80) return 'On track';
  if (avg >= 65) return 'Needs a nudge';
  return 'Needs support';
}

bool _meetsToday(String schedule) =>
    schedule.contains(_weekdays[DateTime.now().weekday - 1]);

String _classTitle(ClassRoom c) =>
    c.section.isEmpty ? c.name : '${c.name} · ${c.section}';

String _classSubtitle(ClassRoom c) {
  final parts = [
    if (c.room.isNotEmpty) c.room,
    if (c.schedule.isNotEmpty) c.schedule,
  ];
  return parts.isEmpty ? c.subject : parts.join(' · ');
}

(String, AppTone) _examStatus(ExamStatus s) => switch (s) {
  ExamStatus.draft => ('Draft', AppTone.neutral),
  ExamStatus.ready => ('Ready', AppTone.info),
  ExamStatus.grading => ('Grading', AppTone.warning),
  ExamStatus.published => ('Published', AppTone.success),
};

/// Two side-by-side buttons that stack on very narrow screens.
class _ActionPair extends StatelessWidget {
  final Widget first;
  final Widget second;
  const _ActionPair({required this.first, required this.second});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth < 300) {
          return Column(
            children: [
              first,
              const SizedBox(height: AppSpacing.sm),
              second,
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: first),
            const SizedBox(width: AppSpacing.md),
            Expanded(child: second),
          ],
        );
      },
    );
  }
}

/// Create-class sheet → toast → open the new class.
Future<void> _createClassFlow(BuildContext context) async {
  final state = AppScope.read(context);
  final created = await showAppSheet<ClassRoom>(
    context,
    title: 'New class',
    doneLabel: 'Cancel',
    builder: (_) => _CreateClassSheet(state: state),
  );
  if (created == null || !context.mounted) return;
  AppToast.show(context, '${_classTitle(created)} created');
  pushPage(context, ClassDetailScreen(classId: created.id));
}

Future<bool> _confirmDeleteClass(BuildContext context, ClassRoom c) {
  return showAppConfirm(
    context,
    title: 'Delete ${_classTitle(c)}?',
    message:
        'The class and its ${_plural(c.students.length, 'student')} will be '
        'removed from your roster. This cannot be undone.',
    confirmLabel: 'Delete',
    destructive: true,
  );
}

// ───────────────────────────── Home ─────────────────────────────

class TeacherHomeScreen extends StatelessWidget {
  const TeacherHomeScreen({super.key});

  Future<void> _showNotifications(BuildContext context, AppState state) {
    return showAppSheet<void>(
      context,
      title: 'Notifications',
      builder: (_) => ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final items = state.notifications;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: items.isEmpty
                    ? const SingleChildScrollView(
                        child: AppEmptyState(
                          icon: CupertinoIcons.bell_slash,
                          title: 'No notifications',
                          message: 'Scanned papers, grading results and reminders will show up here.',
                        ),
                      )
                    : ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.standard,
                          AppSpacing.md,
                          AppSpacing.standard,
                          AppSpacing.sm,
                        ),
                        children: [
                          AppSection(
                            margin: EdgeInsets.zero,
                            children: [
                              for (final n in items)
                                AppRow(
                                  leading: AppIconBadge(
                                    icon: n.read
                                        ? CupertinoIcons.bell
                                        : CupertinoIcons.bell_fill,
                                    color: n.read
                                        ? AppColors.textMuted
                                        : AppColors.primary,
                                  ),
                                  title: n.title,
                                  subtitle: n.body,
                                  subtitleLines: 3,
                                  trailing: Text(
                                    _ago(n.time),
                                    style: AppTypography.caption,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.standard,
                  AppSpacing.sm,
                  AppSpacing.standard,
                  AppSpacing.standard,
                ),
                child: AppButton(
                  label: 'Mark all as read',
                  style: AppButtonStyle.tinted,
                  icon: CupertinoIcons.checkmark_circle,
                  onPressed: state.unreadCount == 0
                      ? null
                      : state.markAllNotificationsRead,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final nav = TabNav.of(context);
    final classes = state.classes;
    final review = state.examsAwaitingReview;
    final unread = state.unreadCount;

    // Average of every graded paper in the teacher's classes.
    final classIds = {for (final c in classes) c.id};
    final overallAvg = ClassRoster.paperAverage(
      state.exams.where((e) => classIds.contains(e.classId)),
    );

    final ordered = [
      ...classes.where((c) => _meetsToday(c.schedule)),
      ...classes.where((c) => !_meetsToday(c.schedule)),
    ];

    return GreetingBuilder(
      builder: (context, now) => AppPage(
        title: greetingWithName(now, state.profile.firstName),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppNavIconButton(
              icon: CupertinoIcons.bell,
              badge: unread,
              semanticLabel: unread == 0
                  ? 'Notifications'
                  : 'Notifications, $unread unread',
              onPressed: () => _showNotifications(context, state),
            ),
            Semantics(
              button: true,
              label: 'Profile',
              child: CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(44, 44),
                onPressed: () =>
                    pushPage(context, const TeacherProfileScreen()),
                child: AppAvatar(
                  state.profile.initials,
                  size: 30,
                  image: state.avatarImage,
                ),
              ),
            ),
          ],
        ),
        children: [
          // Hero action card
          GlassSurface(
            padding: const EdgeInsets.all(AppSpacing.standard),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const AppIconBadge(icon: CupertinoIcons.sparkles, size: 36),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Text(
                        'What are you preparing next?',
                        style: AppTypography.title3,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  '${_plural(state.lessons.length, 'lesson plan')} and '
                  '${_plural(state.exams.length, 'exam')} so far. Demo AI drafts '
                  'them from your class and topic.',
                  style: AppTypography.bodySecondary,
                ),
                const SizedBox(height: AppSpacing.standard),
                _ActionPair(
                  first: AppButton(
                    label: 'New lesson',
                    icon: CupertinoIcons.book,
                    onPressed: () =>
                        pushPage(context, const CreateLessonPlanScreen()),
                  ),
                  second: AppButton(
                    label: 'Create exam',
                    icon: CupertinoIcons.doc_text,
                    style: AppButtonStyle.tinted,
                    onPressed: () => pushPage(
                      context,
                      const AssessmentGeneratorSetupScreen(),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.standard),

          // Stat tiles
          Row(
            children: [
              Expanded(
                child: AppTap(
                  onTap: () => nav.goTo(1),
                  child: AppStat(
                    value: '${classes.length}',
                    label: 'Classes',
                    icon: CupertinoIcons.rectangle_stack,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: AppTap(
                  onTap: () => nav.goTo(1),
                  child: AppStat(
                    value: '${state.totalStudents}',
                    label: 'Students',
                    icon: CupertinoIcons.person_2,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: AppTap(
                  onTap: () => nav.goTo(3),
                  child: AppStat(
                    value: '${review.length}',
                    label: 'Exams to review',
                    icon: CupertinoIcons.doc_checkmark,
                    color: review.isEmpty
                        ? AppColors.primary
                        : AppColors.warning,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: AppTap(
                  onTap: () => nav.goTo(4),
                  child: AppStat(
                    value: overallAvg == null ? '—' : '$overallAvg%',
                    label: 'Average score',
                    icon: CupertinoIcons.chart_bar,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),

          // Quick links
          const AppSectionTitle('Quick links'),
          Row(
            children: [
              Expanded(
                child: _QuickLink(
                  icon: CupertinoIcons.rectangle_stack,
                  label: 'Classes',
                  onTap: () => nav.goTo(1),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _QuickLink(
                  icon: CupertinoIcons.book,
                  label: 'Lessons',
                  onTap: () => nav.goTo(2),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _QuickLink(
                  icon: CupertinoIcons.doc_text,
                  label: 'Exams',
                  onTap: () => nav.goTo(3),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _QuickLink(
                  icon: CupertinoIcons.chart_bar_alt_fill,
                  label: 'Reports',
                  onTap: () => nav.goTo(4),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),

          // Awaiting review
          AppSectionTitle(
            'Awaiting review',
            actionLabel: review.isEmpty ? null : 'All exams',
            onAction: () => nav.goTo(3),
          ),
          if (review.isEmpty)
            GlassSurface(
              padding: const EdgeInsets.all(AppSpacing.standard),
              child: Row(
                children: [
                  const AppIconBadge(
                    icon: CupertinoIcons.checkmark_seal_fill,
                    size: 36,
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Text(
                      'All caught up. Scanned papers that need a second look will appear here.',
                      style: AppTypography.bodySecondary,
                    ),
                  ),
                ],
              ),
            )
          else
            AppSection(
              margin: EdgeInsets.zero,
              children: [
                for (final e in review)
                  AppRow(
                    icon: CupertinoIcons.doc_checkmark,
                    iconColor: AppColors.warning,
                    title: e.title,
                    subtitle:
                        '${e.submissions.where((s) => s.needsReview).length} of '
                        '${e.submissions.length} papers need review',
                    chevron: true,
                    onTap: () => pushFullScreen(
                      context,
                      ExamSubmissionsAiGradingScreen(examId: e.id),
                    ),
                  ),
              ],
            ),
          const SizedBox(height: AppSpacing.lg),

          // Question papers
          AppSectionTitle(
            'Question papers',
            actionLabel: 'New paper',
            onAction: () => createPaper(context),
          ),
          AppSection(
            margin: EdgeInsets.zero,
            children: [
              AppRow(
                icon: CupertinoIcons.doc_richtext,
                iconColor: AppColors.primary,
                title: 'Paper builder',
                subtitle: state.papers.isEmpty
                    ? 'MCQ, short and long questions · AI drafts · PDF'
                    : '${_plural(state.papers.length, 'paper')} · answer keys as PDF',
                chevron: true,
                onTap: () => pushPage(context, const QuestionPapersScreen()),
              ),
              AppRow(
                icon: CupertinoIcons.tray_full,
                iconColor: AppColors.info,
                title: 'Question bank',
                subtitle: state.bank.isEmpty
                    ? 'By subject, chapter and topic'
                    : '${_plural(state.bank.length, 'question')} saved',
                chevron: true,
                onTap: () => pushPage(context, const QuestionBankScreen()),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),

          // Classes
          AppSectionTitle(
            'Today’s classes',
            actionLabel: classes.isEmpty ? null : 'See all',
            onAction: () => nav.goTo(1),
          ),
          if (classes.isEmpty)
            AppEmptyState(
              icon: CupertinoIcons.rectangle_stack,
              title: 'No classes yet',
              message: 'Create your first class to see your timetable here.',
              actionLabel: 'Create class',
              onAction: () => _createClassFlow(context),
            )
          else
            AppSection(
              margin: EdgeInsets.zero,
              footer: 'Classes meeting today are listed first.',
              children: [
                for (final c in ordered)
                  AppRow(
                    icon: CupertinoIcons.book,
                    title: _classTitle(c),
                    subtitle: _classSubtitle(c),
                    trailing: _meetsToday(c.schedule)
                        ? const AppPill('Today', tone: AppTone.success)
                        : null,
                    chevron: true,
                    onTap: () =>
                        pushPage(context, ClassDetailScreen(classId: c.id)),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _QuickLink extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _QuickLink({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AppTap(
      onTap: onTap,
      child: GlassSurface(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIconBadge(icon: icon, size: 36),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: AppTypography.caption.copyWith(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────── Classes list ─────────────────────────────

class ClassesListScreen extends StatelessWidget {
  const ClassesListScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final classes = state.classes;

    return AppPage(
      title: 'Classes',
      trailing: AppNavIconButton(
        icon: CupertinoIcons.add,
        semanticLabel: 'New class',
        onPressed: () => _createClassFlow(context),
      ),
      children: [
        if (classes.isEmpty)
          AppEmptyState(
            icon: CupertinoIcons.rectangle_stack,
            title: 'No classes yet',
            message:
                'Create a class to build a roster, plan lessons and set exams.',
            actionLabel: 'Create class',
            onAction: () => _createClassFlow(context),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md, left: 4),
            child: Text(
              '${_plural(classes.length, 'class', 'classes')} · '
              '${_plural(state.totalStudents, 'student')}. '
              'Swipe left or press and hold to delete.',
              style: AppTypography.caption,
            ),
          ),
          for (final c in classes)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.card),
                child: Dismissible(
                  key: ValueKey('class-${c.id}'),
                  direction: DismissDirection.endToStart,
                  confirmDismiss: (_) => _confirmDeleteClass(context, c),
                  onDismissed: (_) {
                    state.removeClass(c.id);
                    AppToast.show(
                      context,
                      '${_classTitle(c)} deleted',
                      icon: CupertinoIcons.trash,
                      iconColor: AppColors.textMuted,
                    );
                  },
                  background: Container(
                    color: AppColors.error,
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: AppSpacing.xl),
                    child: const Icon(
                      CupertinoIcons.trash,
                      color: CupertinoColors.white,
                    ),
                  ),
                  child: GestureDetector(
                    onLongPress: () => _onLongPress(context, state, c),
                    child: _ClassCard(
                      classRoom: c,
                      onTap: () =>
                          pushPage(context, ClassDetailScreen(classId: c.id)),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }

  Future<void> _onLongPress(
    BuildContext context,
    AppState state,
    ClassRoom c,
  ) async {
    final choice = await showAppActionSheet(
      context,
      title: _classTitle(c),
      actions: const ['Open class', 'Delete class'],
      destructive: const {1},
    );
    if (!context.mounted || choice == null) return;
    if (choice == 0) {
      pushPage(context, ClassDetailScreen(classId: c.id));
    } else {
      final ok = await _confirmDeleteClass(context, c);
      if (ok && context.mounted) {
        state.removeClass(c.id);
        AppToast.show(
          context,
          '${_classTitle(c)} deleted',
          icon: CupertinoIcons.trash,
          iconColor: AppColors.textMuted,
        );
      }
    }
  }
}

class _ClassCard extends StatelessWidget {
  final ClassRoom classRoom;
  final VoidCallback onTap;
  const _ClassCard({required this.classRoom, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = classRoom;
    final avg = _classAverage(AppScope.of(context), c);
    return AppTap(
      onTap: onTap,
      child: GlassSurface(
        padding: const EdgeInsets.all(AppSpacing.standard),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const AppIconBadge(icon: CupertinoIcons.book, size: 36),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_classTitle(c), style: AppTypography.headline),
                      const SizedBox(height: 2),
                      Text(
                        _classSubtitle(c),
                        style: AppTypography.bodySecondary.copyWith(
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Icon(
                  CupertinoIcons.chevron_right,
                  size: 14,
                  color: AppColors.textMuted,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Icon(
                  CupertinoIcons.person_2,
                  size: 16,
                  color: AppColors.textSecondary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _plural(c.students.length, 'student'),
                    style: AppTypography.bodySecondary,
                  ),
                ),
                AppPill(
                  avg == 0 ? 'No grades yet' : 'Avg $avg%',
                  tone: _bandTone(avg),
                ),
              ],
            ),
            if (avg > 0) ...[
              const SizedBox(height: AppSpacing.sm),
              AppProgressBar(value: avg / 100, color: _bandColor(avg)),
            ],
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────── Create class sheet ─────────────────────────────

class _CreateClassSheet extends StatefulWidget {
  final AppState state;
  const _CreateClassSheet({required this.state});

  @override
  State<_CreateClassSheet> createState() => _CreateClassSheetState();
}

class _CreateClassSheetState extends State<_CreateClassSheet> {
  static const _subjects = [
    'Physics',
    'Mathematics',
    'Chemistry',
    'Biology',
    'English',
    'History',
    'Computer Science',
  ];

  final _name = TextEditingController();
  final _subject = TextEditingController();
  final _section = TextEditingController();
  final _room = TextEditingController();
  final _time = TextEditingController(text: '09:00');
  final Set<String> _days = {};

  String? _nameError;
  String? _subjectError;
  String? _daysError;
  String? _timeError;

  @override
  void dispose() {
    _name.dispose();
    _subject.dispose();
    _section.dispose();
    _room.dispose();
    _time.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    final subject = _subject.text.trim();
    final section = _section.text.trim();
    final room = _room.text.trim();
    final time = _time.text.trim();

    String? nameError;
    if (name.length < 2) {
      nameError = 'Enter a class name (at least 2 characters).';
    } else if (widget.state.classes.any(
      (c) =>
          c.name.toLowerCase() == name.toLowerCase() &&
          c.section.toLowerCase() == section.toLowerCase(),
    )) {
      nameError = 'You already have this class and section.';
    }
    final subjectError = subject.isEmpty ? 'Choose or enter a subject.' : null;
    final daysError = _days.isEmpty ? 'Pick at least one day.' : null;
    final timeMatch = RegExp(r'^([01]?\d|2[0-3]):([0-5]\d)$').firstMatch(time);
    final timeError = timeMatch == null
        ? 'Use 24-hour time, for example 09:00.'
        : null;

    setState(() {
      _nameError = nameError;
      _subjectError = subjectError;
      _daysError = daysError;
      _timeError = timeError;
    });
    if (nameError != null ||
        subjectError != null ||
        daysError != null ||
        timeError != null) {
      return;
    }

    final hh = timeMatch!.group(1)!.padLeft(2, '0');
    final days = _weekdays.where(_days.contains).join(' · ');
    final created = widget.state.addClass(
      name: name,
      subject: subject,
      section: section,
      room: room,
      schedule: '$days  $hh:${timeMatch.group(2)}',
    );
    Navigator.of(context).pop(created);
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        AppSpacing.md,
        AppSpacing.standard,
        AppSpacing.standard,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppTextField(
            label: 'Class name',
            placeholder: 'e.g. Physics 101',
            controller: _name,
            errorText: _nameError,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            onChanged: (_) {
              if (_nameError != null) setState(() => _nameError = null);
            },
          ),
          const SizedBox(height: AppSpacing.standard),
          AppTextField(
            label: 'Subject',
            placeholder: 'Pick one below or type your own',
            controller: _subject,
            errorText: _subjectError,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            onChanged: (_) => setState(() => _subjectError = null),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final s in _subjects)
                AppChip(
                  label: s,
                  selected: _subject.text.trim() == s,
                  onTap: () => setState(() {
                    _subject.text = s;
                    _subjectError = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.standard),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: AppTextField(
                  label: 'Section',
                  placeholder: 'Section A',
                  controller: _section,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: AppTextField(
                  label: 'Room',
                  placeholder: 'Room 204',
                  controller: _room,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.standard),
          Text(
            'Meets on',
            style: AppTypography.bodySecondary.copyWith(
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final d in _weekdays.take(6))
                AppChip(
                  label: d,
                  selected: _days.contains(d),
                  onTap: () => setState(() {
                    _days.contains(d) ? _days.remove(d) : _days.add(d);
                    _daysError = null;
                  }),
                ),
            ],
          ),
          if (_daysError != null) ...[
            const SizedBox(height: 6),
            Text(
              _daysError!,
              style: AppTypography.caption.copyWith(color: AppColors.error),
            ),
          ],
          const SizedBox(height: AppSpacing.standard),
          AppTextField(
            label: 'Start time',
            placeholder: '09:00',
            controller: _time,
            errorText: _timeError,
            keyboardType: TextInputType.datetime,
            textInputAction: TextInputAction.done,
            onChanged: (_) {
              if (_timeError != null) setState(() => _timeError = null);
            },
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: AppSpacing.xl),
          AppButton(
            label: 'Create class',
            icon: CupertinoIcons.add,
            onPressed: _submit,
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Class detail ─────────────────────────────

enum _RosterSort { name, grade }

class ClassDetailScreen extends StatefulWidget {
  final String classId;
  const ClassDetailScreen({super.key, required this.classId});

  @override
  State<ClassDetailScreen> createState() => _ClassDetailScreenState();
}

class _ClassDetailScreenState extends State<ClassDetailScreen> {
  _RosterSort _sort = _RosterSort.name;
  final _search = TextEditingController();
  String _query = '';
  bool _loadingMembers = false;
  String? _membersError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadMembers());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Server accounts: fetches the students who joined with the class code.
  Future<void> _loadMembers() async {
    if (!mounted) return;
    final state = AppScope.read(context);
    if (!state.isRemote || state.classById(widget.classId) == null) return;
    setState(() {
      _loadingMembers = true;
      _membersError = null;
    });
    try {
      await state.classMembers(widget.classId);
    } on ApiException catch (e) {
      if (mounted) setState(() => _membersError = e.message);
    } finally {
      if (mounted) setState(() => _loadingMembers = false);
    }
  }

  Future<void> _more(AppState state, ClassRoom c) async {
    // Enrolment by code needs a real account; offline classes only have a roster.
    final access = state.isRemote;
    final choice = await showAppActionSheet(
      context,
      title: _classTitle(c),
      actions: [
        'Add student',
        if (access) 'Class code & students',
        'Delete class',
      ],
      destructive: {access ? 2 : 1},
    );
    if (!mounted || choice == null) return;
    if (choice == 0) {
      await _addStudent(state, c);
    } else if (access && choice == 1) {
      await pushPage(context, ClassAccessScreen(classId: c.id));
      unawaited(_loadMembers());
    } else {
      final ok = await _confirmDeleteClass(context, c);
      if (!ok || !mounted) return;
      final nav = Navigator.of(context);
      final toastContext = nav.context;
      nav.pop();
      state.removeClass(c.id);
      if (toastContext.mounted) {
        AppToast.show(
          toastContext,
          '${_classTitle(c)} deleted',
          icon: CupertinoIcons.trash,
          iconColor: AppColors.textMuted,
        );
      }
    }
  }

  Future<void> _addStudent(AppState state, ClassRoom c) async {
    final name = await showAppSheet<String>(
      context,
      title: 'Add student',
      doneLabel: 'Cancel',
      builder: (_) => _AddStudentSheet(state: state, classRoom: c),
    );
    if (name != null && mounted) {
      AppToast.show(context, '$name added to ${c.name}');
    }
  }

  Widget _avatar(RosterEntry s, double size) {
    final m = s.member;
    if (m == null) return AppAvatar(_initials(s.name), size: size);
    return MemberAvatar(
      userId: m.id,
      name: m.name,
      initials: _initials(m.name),
      version: m.avatarUpdatedAt,
      size: size,
    );
  }

  /// One line under a roster name, built only from what is known.
  String _rosterLine(RosterEntry s, {required bool remote}) {
    final parts = [
      s.graded
          ? '${_plural(s.results.length, 'paper')} graded'
          : 'No marks yet',
      if (s.member != null)
        'joined ${_shortDate(s.member!.joinedAt)}'
      else if (remote)
        'paper only',
    ];
    return parts.join(' · ');
  }

  void _showStudent(ClassRoom c, RosterEntry s, List<RosterEntry> all) {
    final avg = s.average ?? 0;
    final graded = all.where((e) => e.graded).toList()
      ..sort((a, b) => b.average!.compareTo(a.average!));
    final rank = graded.indexWhere((e) => e.id == s.id) + 1;
    final classAvg = _classAverage(AppScope.read(context), c);
    final diff = avg - classAvg;
    final m = s.member;
    showAppSheet<void>(
      context,
      title: 'Student',
      builder: (_) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.standard,
          AppSpacing.md,
          AppSpacing.standard,
          AppSpacing.standard,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _avatar(s, 56),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.name, style: AppTypography.title2),
                      const SizedBox(height: 2),
                      Text(
                        m?.email ?? _classTitle(c),
                        style: AppTypography.bodySecondary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xl),
            AppSection(
              margin: EdgeInsets.zero,
              children: [
                AppRow(
                  icon: CupertinoIcons.chart_bar,
                  title: 'Average grade',
                  trailing: AppPill(
                    s.graded ? '$avg%' : 'Not graded',
                    tone: _markTone(s.average),
                  ),
                ),
                AppRow(
                  icon: CupertinoIcons.doc_checkmark,
                  title: 'Papers graded',
                  value: '${s.results.length}',
                ),
                AppRow(
                  icon: CupertinoIcons.star,
                  title: 'Class rank',
                  value: s.graded ? '$rank of ${graded.length}' : 'Unranked',
                ),
                AppRow(
                  icon: CupertinoIcons.flag,
                  title: 'Standing',
                  subtitle: !s.graded || classAvg == 0
                      ? null
                      : diff == 0
                      ? 'Exactly at the class average.'
                      : '${diff.abs()} points ${diff > 0 ? 'above' : 'below'} the class average.',
                  value: _bandLabel(s.graded && avg < 1 ? 1 : avg),
                ),
                AppRow(
                  icon: m == null
                      ? CupertinoIcons.person_crop_circle_badge_plus
                      : CupertinoIcons.person_crop_circle_badge_checkmark,
                  title: m == null ? 'Added by you' : 'Joined with code',
                  value: m == null ? null : _shortDate(m.joinedAt),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xl),
            AppSection(
              margin: EdgeInsets.zero,
              header: 'Results',
              footer: s.graded
                  ? null
                  : 'Marks appear here once a paper of theirs is graded '
                        'or they finish an assigned test.',
              children: s.graded
                  ? [
                      for (final r in s.results)
                        AppRow(
                          icon: r.online
                              ? CupertinoIcons.device_phone_portrait
                              : CupertinoIcons.doc_text_viewfinder,
                          iconColor: AppColors.textSecondary,
                          title: r.exam.title,
                          subtitle:
                              '${_shortDate(r.date)} · '
                              '${r.online ? 'In the app' : 'Scanned paper'}',
                          trailing: AppPill(
                            '${r.percent}%',
                            tone: _markTone(r.percent),
                          ),
                        ),
                    ]
                  : [
                      AppRow(
                        icon: CupertinoIcons.doc_text,
                        iconColor: AppColors.textMuted,
                        title: 'No graded papers yet',
                      ),
                    ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = state.classById(widget.classId);

    if (c == null) {
      return const AppPage(
        title: 'Class',
        previousPageTitle: 'Classes',
        children: [
          AppEmptyState(
            icon: CupertinoIcons.rectangle_stack,
            title: 'Class not found',
            message: 'This class has been deleted.',
          ),
        ],
      );
    }

    final avg = _classAverage(state, c);
    final exams = state.exams.where((e) => e.classId == c.id).toList();

    final remote = state.isRemote;
    final members = state.cachedMembers(c.id);
    final everyone = ClassRoster.build(c, exams, members: members);
    // Joined students are still loading: don't flash an empty class.
    final waiting = remote && members == null && _membersError == null;

    final q = _query.trim().toLowerCase();
    final roster =
        everyone
            .where((s) => q.isEmpty || s.name.toLowerCase().contains(q))
            .toList()
          ..sort((a, b) {
            if (_sort == _RosterSort.grade) {
              final byGrade = (b.average ?? -1).compareTo(a.average ?? -1);
              if (byGrade != 0) return byGrade;
            }
            return a.name.toLowerCase().compareTo(b.name.toLowerCase());
          });

    return AppPage(
      title: c.name,
      previousPageTitle: 'Classes',
      trailing: AppNavIconButton(
        icon: CupertinoIcons.ellipsis_circle,
        semanticLabel: 'More actions',
        onPressed: () => _more(state, c),
      ),
      children: [
        // Summary
        GlassSurface(
          padding: const EdgeInsets.all(AppSpacing.standard),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  AppPill(c.subject, tone: AppTone.info),
                  if (c.section.isNotEmpty) AppPill(c.section),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              _InfoLine(
                icon: CupertinoIcons.location,
                text: c.room.isEmpty ? 'No room set' : c.room,
              ),
              _InfoLine(
                icon: CupertinoIcons.clock,
                text: c.schedule.isEmpty ? 'No schedule set' : c.schedule,
              ),
              _InfoLine(
                icon: CupertinoIcons.person_2,
                text: waiting
                    ? 'Loading students…'
                    : _plural(everyone.length, 'student'),
              ),
              const SizedBox(height: AppSpacing.md),
              const AppHairline(),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Class average',
                      style: AppTypography.bodySecondary,
                    ),
                  ),
                  Text(
                    avg == 0 ? '—' : '$avg%',
                    style: AppTypography.title2.copyWith(
                      color: _bandColor(avg),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              AppProgressBar(
                value: avg / 100,
                height: 8,
                color: _bandColor(avg),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.standard),

        _ActionPair(
          first: AppButton(
            label: 'Plan lesson',
            icon: CupertinoIcons.book,
            onPressed: () =>
                pushPage(context, CreateLessonPlanScreen(classId: c.id)),
          ),
          second: AppButton(
            label: 'New exam',
            icon: CupertinoIcons.doc_text,
            style: AppButtonStyle.tinted,
            onPressed: () => pushPage(
              context,
              AssessmentGeneratorSetupScreen(classId: c.id),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xl),

        // Exams
        AppSection(
          header: 'Exams',
          children: exams.isEmpty
              ? [
                  AppRow(
                    icon: CupertinoIcons.doc_text,
                    iconColor: AppColors.textMuted,
                    title: 'No exams yet',
                    subtitle: 'Use New exam to draft one for this class.',
                  ),
                ]
              : [
                  for (final e in exams)
                    AppRow(
                      icon: CupertinoIcons.doc_text,
                      title: e.title,
                      subtitle:
                          '${_plural(e.questions.length, 'question')} · '
                          '${_plural(e.submissions.length, 'paper')}',
                      trailing: AppPill(
                        _examStatus(e.status).$1,
                        tone: _examStatus(e.status).$2,
                      ),
                      chevron: true,
                      onTap: () => e.submissions.isNotEmpty
                          ? pushFullScreen(
                              context,
                              ExamSubmissionsAiGradingScreen(examId: e.id),
                            )
                          : pushPage(
                              context,
                              AssessmentEditorScreen(examId: e.id),
                            ),
                    ),
                ],
        ),

        // Roster
        AppSectionTitle(
          waiting ? 'Students' : 'Students (${everyone.length})',
          actionLabel: 'Add student',
          onAction: () => _addStudent(state, c),
        ),
        if (_membersError != null)
          AppSection(
            children: [
              AppRow(
                icon: CupertinoIcons.wifi_slash,
                iconColor: AppColors.warning,
                title: 'Couldn’t load joined students',
                subtitle: _membersError,
                trailing: AppNavIconButton(
                  icon: CupertinoIcons.refresh,
                  semanticLabel: 'Try again',
                  onPressed: _loadMembers,
                ),
              ),
            ],
          ),
        if (waiting || (_loadingMembers && everyone.isEmpty))
          const Padding(
            padding: EdgeInsets.all(AppSpacing.xl),
            child: AppLoader(label: 'Loading students…'),
          )
        else if (everyone.isEmpty)
          AppEmptyState(
            icon: CupertinoIcons.person_add,
            title: 'No students yet',
            message: remote
                ? 'Share the class code from ⋯ › Class code & students, or add '
                      'names for scanned papers. Marks show up once papers are graded.'
                : 'Add students by name. Their marks show up once their papers '
                      'are graded.',
            actionLabel: 'Add a student',
            onAction: () => _addStudent(state, c),
          )
        else ...[
          AppTextField(
            controller: _search,
            placeholder: 'Search students',
            prefix: Icon(
              CupertinoIcons.search,
              size: 18,
              color: AppColors.textMuted,
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: AppSpacing.md),
          AppSegmented<_RosterSort>(
            options: const {
              _RosterSort.name: 'Name',
              _RosterSort.grade: 'Grade',
            },
            value: _sort,
            onChanged: (v) => setState(() => _sort = v),
          ),
          const SizedBox(height: AppSpacing.md),
          if (roster.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
              child: Center(
                child: Text(
                  'No students match “${_query.trim()}”.',
                  style: AppTypography.bodySecondary,
                  textAlign: TextAlign.center,
                ),
              ),
            )
          else
            AppSection(
              children: [
                for (final s in roster)
                  KeyedSubtree(
                    key: ValueKey('student-${s.id}'),
                    child: AppRow(
                      leading: _avatar(s, 40),
                      title: s.name,
                      subtitle: _rosterLine(s, remote: remote),
                      trailing: AppPill(
                        s.average == null ? 'No marks' : '${s.average}%',
                        tone: _markTone(s.average),
                      ),
                      chevron: true,
                      onTap: () => _showStudent(c, s, everyone),
                    ),
                  ),
              ],
            ),
        ],
      ],
    );
  }
}

class _InfoLine extends StatelessWidget {
  final IconData icon;
  final String text;
  const _InfoLine({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Icon(icon, size: 16, color: AppColors.textSecondary),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(text, style: AppTypography.body)),
        ],
      ),
    );
  }
}

class _AddStudentSheet extends StatefulWidget {
  final AppState state;
  final ClassRoom classRoom;
  const _AddStudentSheet({required this.state, required this.classRoom});

  @override
  State<_AddStudentSheet> createState() => _AddStudentSheetState();
}

class _AddStudentSheetState extends State<_AddStudentSheet> {
  final _name = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    final current = widget.state.classById(widget.classRoom.id);
    String? error;
    if (current == null) {
      error = 'This class no longer exists.';
    } else if (name.length < 2) {
      error = 'Enter the student’s full name.';
    } else if ([
      ...current.students.map((s) => s.name),
      ...?widget.state.cachedMembers(current.id)?.map((m) => m.name),
    ].any((n) => n.toLowerCase() == name.toLowerCase())) {
      error = '$name is already in this class.';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    widget.state.addStudentToClass(widget.classRoom.id, name);
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        AppSpacing.md,
        AppSpacing.standard,
        AppSpacing.standard,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppTextField(
            label: 'Full name',
            placeholder: 'e.g. Maya Patel',
            controller: _name,
            errorText: _error,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            helperText:
                'Joins ${_classTitle(widget.classRoom)}. Grades start empty until you grade an exam.',
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: AppSpacing.xl),
          AppButton(
            label: 'Add to class',
            icon: CupertinoIcons.person_add,
            onPressed: _submit,
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Profile ─────────────────────────────

class TeacherProfileScreen extends StatelessWidget {
  const TeacherProfileScreen({super.key});

  Future<void> _edit(BuildContext context, AppState state) async {
    final saved = await showAppSheet<bool>(
      context,
      title: 'Edit profile',
      doneLabel: 'Cancel',
      builder: (_) => _EditProfileSheet(state: state),
    );
    if (saved == true && context.mounted) {
      AppToast.show(context, 'Profile updated');
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final p = state.profile;
    final settings = state.settings;
    final meta = [
      if (p.affiliation.isNotEmpty) p.affiliation,
      if (p.institution.isNotEmpty) p.institution,
    ].join(' · ');

    return AppPage(
      title: 'Profile',
      children: [
        GlassSurface(
          padding: const EdgeInsets.all(AppSpacing.standard),
          margin: const EdgeInsets.only(bottom: AppSpacing.xl),
          child: Row(
            children: [
              const ProfileAvatar(size: 64),
              const SizedBox(width: AppSpacing.standard),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.name, style: AppTypography.title2),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(meta, style: AppTypography.bodySecondary),
                    ],
                    if (p.email.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        p.email,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.caption,
                      ),
                    ],
                    const SizedBox(height: AppSpacing.sm),
                    const AppPill('Teacher', tone: AppTone.success),
                  ],
                ),
              ),
            ],
          ),
        ),
        AppSection(
          header: 'Account',
          children: [
            AppRow(
              icon: CupertinoIcons.person_crop_circle,
              title: 'Edit profile',
              subtitle: 'Name, department and institution',
              chevron: true,
              onTap: () => _edit(context, state),
            ),
            AppRow(
              icon: CupertinoIcons.rectangle_stack,
              title: 'My classes',
              value:
                  '${state.classes.length} · ${state.totalStudents} students',
              chevron: true,
              onTap: () {
                Navigator.of(context).maybePop();
                TabNav.of(context).goTo(1);
              },
            ),
          ],
        ),
        const AppSection(header: 'Plan', children: [SubscriptionSettingsRow()]),
        AppSection(
          header: 'Preferences',
          children: [
            const AppearanceRow(),
            AppSwitchRow(
              icon: CupertinoIcons.bell,
              title: 'Notifications',
              subtitle: 'Scanned papers and grading results',
              value: settings.pushNotifications,
              onChanged: (v) =>
                  state.updateSettings((s) => s.copyWith(pushNotifications: v)),
            ),
            AppSwitchRow(
              icon: CupertinoIcons.hand_point_right,
              title: 'Haptic feedback',
              value: settings.haptics,
              onChanged: (v) =>
                  state.updateSettings((s) => s.copyWith(haptics: v)),
            ),
          ],
        ),
        const FeedbackSection(),
        AppSection(
          header: 'About',
          children: [
            AppRow(
              icon: CupertinoIcons.info,
              title: 'About StudyBuddy',
              value: 'Version 1.0',
              chevron: true,
              onTap: () => showAppAlert(
                context,
                title: 'StudyBuddy for teachers',
                message:
                    'Version 1.0. Lesson plans, exams and grading run on '
                    'demo data stored on this device. Demo AI features are '
                    'simulated and nothing is sent to a server.',
              ),
            ),
          ],
        ),
        AppSection(
          children: [
            if (state.isRemote)
              AppRow(
                icon: CupertinoIcons.lock_shield,
                title: 'Password & security',
                subtitle: 'Devices, password, delete account',
                chevron: true,
                onTap: () => pushPage(context, const SecurityScreen()),
              ),
            // A real account's type is fixed at sign-up.
            if (!state.isRemote)
              AppRow(
                icon: CupertinoIcons.arrow_right_arrow_left,
                title: 'Switch to student view',
                chevron: true,
                onTap: () async {
                  final ok = await showAppConfirm(
                    context,
                    title: 'Switch to student view?',
                    message: 'You will see the app as a student. You can switch back from the student profile.',
                    confirmLabel: 'Switch',
                  );
                  if (ok) state.switchRole(UserRole.student);
                },
              ),
            AppRow(
              icon: CupertinoIcons.square_arrow_right,
              title: 'Sign out',
              destructive: true,
              onTap: () async {
                final ok = await showAppConfirm(
                  context,
                  title: 'Sign out?',
                  message:
                      'You will need to sign in again to see your classes.',
                  confirmLabel: 'Sign out',
                  destructive: true,
                );
                if (ok) state.signOut();
              },
            ),
          ],
        ),
      ],
    );
  }
}

class _EditProfileSheet extends StatefulWidget {
  final AppState state;
  const _EditProfileSheet({required this.state});

  @override
  State<_EditProfileSheet> createState() => _EditProfileSheetState();
}

class _EditProfileSheetState extends State<_EditProfileSheet> {
  late final TextEditingController _name;
  late final TextEditingController _dept;
  late final TextEditingController _school;
  late final TextEditingController _email;
  String? _nameError;
  String? _emailError;

  @override
  void initState() {
    super.initState();
    final p = widget.state.profile;
    _name = TextEditingController(text: p.name);
    _dept = TextEditingController(text: p.affiliation);
    _school = TextEditingController(text: p.institution);
    _email = TextEditingController(text: p.email);
  }

  @override
  void dispose() {
    _name.dispose();
    _dept.dispose();
    _school.dispose();
    _email.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final email = _email.text.trim();
    final nameError = name.isEmpty ? 'Your name can’t be empty.' : null;
    final emailError = !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)
        ? 'Enter a valid email address.'
        : null;
    if (nameError != null || emailError != null) {
      setState(() {
        _nameError = nameError;
        _emailError = emailError;
      });
      return;
    }
    widget.state.updateProfile(
      (p) => p.copyWith(
        name: name,
        email: email,
        affiliation: _dept.text.trim(),
        institution: _school.text.trim(),
      ),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        AppSpacing.md,
        AppSpacing.standard,
        AppSpacing.standard,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppTextField(
            label: 'Full name',
            controller: _name,
            errorText: _nameError,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            onChanged: (_) {
              if (_nameError != null) setState(() => _nameError = null);
            },
          ),
          const SizedBox(height: AppSpacing.standard),
          AppTextField(
            label: 'Department',
            placeholder: 'e.g. Physics Dept',
            controller: _dept,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: AppSpacing.standard),
          AppTextField(
            label: 'Institution',
            placeholder: 'e.g. Northfield Academy',
            controller: _school,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: AppSpacing.standard),
          AppTextField(
            label: 'Email',
            controller: _email,
            errorText: _emailError,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.done,
            onChanged: (_) {
              if (_emailError != null) setState(() => _emailError = null);
            },
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: AppSpacing.xl),
          AppButton(label: 'Save changes', onPressed: _save),
        ],
      ),
    );
  }
}
