import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import 'package:studybuddy/core/navigation/tab_nav.dart';
import 'package:studybuddy/core/services/greeting.dart';
import 'package:studybuddy/core/services/library/material_ingest.dart';
import 'package:studybuddy/core/services/library/scan_camera.dart';
import 'package:studybuddy/core/services/permissions/device_permissions.dart';
import 'package:studybuddy/core/services/quiz/quiz_services.dart';
import 'package:studybuddy/core/services/quiz/quiz_source_file.dart';
import 'package:studybuddy/core/services/study_ai.dart';
import 'package:studybuddy/core/services/study_chat_ai.dart';
import 'package:studybuddy/core/services/voice_input.dart';
import 'package:studybuddy/core/widgets/app_loader.dart';
import 'package:studybuddy/screens/shared/permission_prompts.dart';
import 'package:studybuddy/screens/shared/photo_capture.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/core/widgets/common_widgets.dart';
import 'package:studybuddy/core/widgets/glass.dart';
import 'package:studybuddy/core/widgets/greeting_builder.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';
import 'package:studybuddy/core/widgets/progress_widgets.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/student/assigned_tests_screens.dart';
import 'package:studybuddy/screens/student/student_attempt_review.dart';
import 'package:studybuddy/screens/student/student_library_and_upload.dart';
import 'package:studybuddy/screens/student/student_solver_and_mcqs.dart';
import 'package:studybuddy/screens/student/student_tests_and_profile.dart';
import 'package:studybuddy/screens/student/study_calendar_screen.dart';
import 'package:studybuddy/screens/student/voice_chat_screen.dart';

// ───────────────────────────── Shared helpers ─────────────────────────────

/// Icon used for a library document of the given [kind].
IconData docKindIcon(DocKind kind) => switch (kind) {
  DocKind.pdf => CupertinoIcons.doc_richtext,
  DocKind.image => CupertinoIcons.photo,
  DocKind.note => CupertinoIcons.doc_text,
  DocKind.link => CupertinoIcons.link,
};

/// Leading tile of a library item: the picture itself for photos, scans and
/// screenshots (once its preview is ready), else the kind's icon.
class DocThumb extends StatelessWidget {
  final LibraryDoc doc;
  final double size;
  const DocThumb({super.key, required this.doc, this.size = 44});

  @override
  Widget build(BuildContext context) {
    final preview = AppScope.of(context).docPreview(doc);
    final radius = BorderRadius.circular(size * 0.28);
    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 200),
      child: preview == null
          ? AppIconBadge(
              key: const ValueKey('icon'),
              icon: docKindIcon(doc.kind),
              size: size,
            )
          : Container(
              key: const ValueKey('preview'),
              width: size,
              height: size,
              foregroundDecoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(color: AppColors.glassEdge, width: 0.5),
              ),
              child: ClipRRect(
                borderRadius: radius,
                child: Semantics(
                  image: true,
                  label: 'Picture of ${doc.title}',
                  child: Image.memory(
                    preview,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                  ),
                ),
              ),
            ),
    );
  }
}

String docKindLabel(DocKind kind) => switch (kind) {
  DocKind.pdf => 'PDF',
  DocKind.image => 'Scan',
  DocKind.note => 'Pasted notes',
  DocKind.link => 'Web link',
};

OverlayEntry? _actionToastEntry;
Timer? _actionToastTimer;

/// Top toast that can carry a tappable action (for example "View").
void showStudyActionToast(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  _actionToastTimer?.cancel();
  _actionToastEntry?.remove();
  final top = MediaQuery.of(context).padding.top + 8;
  late final OverlayEntry entry;
  void dismiss() {
    _actionToastTimer?.cancel();
    if (entry.mounted) entry.remove();
    if (identical(_actionToastEntry, entry)) _actionToastEntry = null;
  }

  entry = OverlayEntry(
    builder: (_) => Positioned(
      top: top,
      left: AppSpacing.standard,
      right: AppSpacing.standard,
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 360, minHeight: 44),
          padding: const EdgeInsets.only(left: 16, right: 4),
          decoration: BoxDecoration(
            color: AppColors.textPrimary.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(AppRadius.full),
            boxShadow: AppShadows.float,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                CupertinoIcons.checkmark_circle_fill,
                size: 18,
                color: AppColors.accentGreen,
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  message,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: CupertinoColors.white,
                    decoration: TextDecoration.none,
                    height: 1.3,
                  ),
                ),
              ),
              if (actionLabel != null)
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  minimumSize: const Size(44, 44),
                  onPressed: () {
                    dismiss();
                    onAction?.call();
                  },
                  child: Text(
                    actionLabel,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.accentGreen,
                      decoration: TextDecoration.none,
                    ),
                  ),
                )
              else
                const SizedBox(width: 12),
            ],
          ),
        ),
      ),
    ),
  );
  _actionToastEntry = entry;
  overlay.insert(entry);
  _actionToastTimer = Timer(const Duration(milliseconds: 3500), dismiss);
}

/// Adds [cards] to the flashcard deck, skipping fronts that already exist.
/// Returns the number of cards actually added.
int addStudyFlashcards(
  AppState state,
  List<StudyCard> cards, {
  required String source,
}) {
  final existing = state.flashcards.map((c) => c.front.toLowerCase()).toSet();
  var added = 0;
  for (final c in cards) {
    if (existing.add(c.front.toLowerCase())) {
      state.addFlashcard(c.front, c.back, source: source);
      added++;
    }
  }
  return added;
}

/// Notifications sheet shared by the student screens.
Future<void> showStudentNotificationsSheet(BuildContext context) {
  return showAppSheet<void>(
    context,
    title: 'Notifications',
    builder: (sheetContext) => Builder(
      builder: (c) {
        final state = AppScope.of(c);
        final items = state.notifications;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.standard,
            AppSpacing.sm,
            AppSpacing.standard,
            AppSpacing.xl,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (items.isEmpty)
                const AppEmptyState(
                  icon: CupertinoIcons.bell_slash,
                  title: 'You are all caught up',
                  message: 'Study reminders and updates will show up here.',
                )
              else ...[
                AppButton(
                  label: 'Mark all as read',
                  icon: CupertinoIcons.checkmark_circle,
                  style: AppButtonStyle.tinted,
                  height: 44,
                  onPressed: state.unreadCount == 0
                      ? null
                      : state.markAllNotificationsRead,
                ),
                const SizedBox(height: AppSpacing.standard),
                AppSection(
                  margin: EdgeInsets.zero,
                  children: [for (final n in items) _NotificationRow(n)],
                ),
              ],
            ],
          ),
        );
      },
    ),
  );
}

class _NotificationRow extends StatelessWidget {
  final AppNotification n;
  const _NotificationRow(this.n);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.standard,
        vertical: AppSpacing.md,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppIconBadge(
            icon: n.read ? CupertinoIcons.bell : CupertinoIcons.bell_fill,
            color: n.read ? AppColors.textSecondary : AppColors.primary,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        n.title,
                        style: AppTypography.body.copyWith(
                          fontSize: 15,
                          fontWeight: n.read
                              ? FontWeight.w400
                              : FontWeight.w600,
                        ),
                      ),
                    ),
                    if (!n.read)
                      Container(
                        width: 8,
                        height: 8,
                        margin: const EdgeInsets.only(left: 8),
                        decoration: const BoxDecoration(
                          color: AppColors.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  n.body,
                  style: AppTypography.bodySecondary.copyWith(fontSize: 13),
                ),
                const SizedBox(height: 4),
                Text(
                  StudyFormat.relativeTime(n.time),
                  style: AppTypography.caption.copyWith(
                    color: AppColors.textMuted,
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

// ───────────────────────────── Home ─────────────────────────────

class StudentHomeScreen extends StatelessWidget {
  const StudentHomeScreen({super.key});

  static const _weekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  static const _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  String _dateLine(DateTime now) =>
      '${_weekdays[now.weekday - 1]}, ${now.day} ${_months[now.month - 1]}';

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final now = DateTime.now();
    final attempts = state.attempts;
    final weekAgo = now.subtract(const Duration(days: 7));
    final weekCount = attempts.where((a) => a.date.isAfter(weekAgo)).length;
    final cards = state.flashcards;
    final due = state.dueFlashcardCount;

    LibraryDoc? latest;
    for (final d in state.docs) {
      if (latest == null || d.addedAt.isAfter(latest.addedAt)) latest = d;
    }

    final weak = state.topicAccuracy
        .where((e) => e.value < 80)
        .take(3)
        .toList();

    return AppPage(
      title: 'Hi, ${state.profile.firstName}',
      largeTitle: false,
      showNavigationBar: false,
      onRefresh: state.refreshAssignments,
      children: [
        GreetingBuilder(
          builder: (context, now) => _HomeHeader(
            eyebrow: greetingFor(now),
            name: state.profile.firstName,
            initials: state.profile.initials,
            image: state.avatarImage,
            date: _dateLine(now),
            unread: state.unreadCount,
            onProfile: () => TabNav.of(context).goTo(4),
            onBell: () => showStudentNotificationsSheet(context),
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
        const AssignedToYouSection(),
        const AppSectionTitle(
          'My progress',
          padding: EdgeInsets.only(bottom: AppSpacing.md),
        ),
        _StatsGrid(
          streak: state.streakDays,
          average: attempts.isEmpty ? null : state.averageScore,
          due: due,
          total: cards.length,
          weekCount: weekCount,
        ),
        const SizedBox(height: AppSpacing.xl),
        const AppSectionTitle(
          'Continue studying',
          padding: EdgeInsets.only(bottom: AppSpacing.md),
        ),
        _ContinueCard(doc: latest),
        const SizedBox(height: AppSpacing.xl),
        const AppSectionTitle(
          'Quick actions',
          padding: EdgeInsets.only(bottom: AppSpacing.md),
        ),
        const _QuickActions(),
        const SizedBox(height: AppSpacing.xl),
        // Has its own bottom gap; collapses when nothing is scheduled.
        const _TodayScheduleSection(),
        AppSectionTitle(
          'Recent activity',
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          actionLabel: attempts.isEmpty ? null : 'See all',
          onAction: () => pushPage(context, const AttemptHistoryScreen()),
        ),
        if (attempts.isEmpty)
          _InlineEmpty(
            icon: CupertinoIcons.chart_bar_alt_fill,
            title: 'No practice yet',
            message: 'Finish a practice set or test and your results will show up here.',
            actionLabel: 'Start practice',
            onAction: () => TabNav.of(context).goTo(3),
          )
        else
          AppSection(
            margin: const EdgeInsets.only(bottom: AppSpacing.xl),
            children: [
              for (final a in attempts.take(3)) _AttemptRow(attempt: a),
            ],
          ),
        const AppSectionTitle(
          'Weakest topics',
          padding: EdgeInsets.only(bottom: AppSpacing.md),
        ),
        if (state.topicAccuracy.isEmpty)
          const _InlineEmpty(
            icon: CupertinoIcons.scope,
            title: 'No topic data yet',
            message: 'Complete a practice set to see which topics need the most work.',
          )
        else if (weak.isEmpty)
          const _InlineEmpty(
            icon: CupertinoIcons.star_fill,
            title: 'No weak topics',
            message: 'Every topic you have practised is at 80% or higher. Keep it up.',
          )
        else
          AppSection(
            margin: EdgeInsets.zero,
            children: [
              for (final w in weak)
                _WeakTopicRow(topic: w.key, percent: w.value),
            ],
          ),
      ],
    );
  }
}

/// Opening block of the Home tab: who you are, the time of day, and the
/// notification bell. The avatar jumps to the Profile tab.
class _HomeHeader extends StatelessWidget {
  final String eyebrow;
  final String name;
  final String initials;
  final ImageProvider? image;
  final String date;
  final int unread;
  final VoidCallback onProfile;
  final VoidCallback onBell;

  const _HomeHeader({
    required this.eyebrow,
    required this.name,
    required this.initials,
    required this.image,
    required this.date,
    required this.unread,
    required this.onProfile,
    required this.onBell,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.standard),
      child: Row(
        children: [
          Semantics(
            button: true,
            label: 'Open profile',
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onProfile,
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.45),
                    width: 1.5,
                  ),
                ),
                child: AppAvatar(initials, size: 48, image: image),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  eyebrow.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption.copyWith(
                    color: AppColors.primaryDark,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.largeTitle.copyWith(
                    fontSize: 28,
                    height: 1.1,
                    letterSpacing: -0.8,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  date,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.footnote.copyWith(
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          GlassSurface(
            radius: 22,
            shadow: false,
            child: SizedBox(
              width: 44,
              height: 44,
              child: AppNavIconButton(
                icon: unread > 0
                    ? CupertinoIcons.bell_fill
                    : CupertinoIcons.bell,
                semanticLabel: unread > 0
                    ? 'Notifications, $unread unread'
                    : 'Notifications',
                badge: unread,
                onPressed: onBell,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatsGrid extends StatelessWidget {
  final int streak;
  final int? average;
  final int due;
  final int total;
  final int weekCount;

  const _StatsGrid({
    required this.streak,
    required this.average,
    required this.due,
    required this.total,
    required this.weekCount,
  });

  static const _weeklyGoal = 5;

  @override
  Widget build(BuildContext context) {
    Widget row(Widget a, Widget b) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: a),
          const SizedBox(width: AppSpacing.md),
          Expanded(child: b),
        ],
      ),
    );
    final mastered = total == 0 ? 0.0 : (total - due) / total;
    return Column(
      children: [
        row(
          ProgressCard(
            value: '$streak',
            label: 'Day streak',
            icon: CupertinoIcons.flame_fill,
            color: AppColors.warning,
            visual: FlameGlyph(lit: streak > 0),
            footer: WeekDots(filled: streak, color: AppColors.warning),
          ),
          ProgressCard(
            value: average == null ? '—' : '$average%',
            label: 'Average score',
            icon: CupertinoIcons.chart_bar_fill,
            color: AppColors.primary,
            footer: SegmentedBar(
              progress: (average ?? 0) / 100,
              from: AppColors.primary,
              to: AppColors.accentGreen,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        row(
          ProgressCard(
            onTap: () => pushPage(context, const FlashcardsDeckScreen()),
            value: '$due/$total',
            label: 'Flashcards due',
            icon: CupertinoIcons.rectangle_stack_fill,
            color: AppColors.info,
            visual: ProgressRing(
              progress: mastered,
              label: '${(mastered * 100).round()}%',
              color: AppColors.info,
              size: 56,
            ),
          ),
          ProgressCard(
            value: '$weekCount',
            label: 'Sets this week',
            icon: CupertinoIcons.checkmark_circle_fill,
            color: AppColors.primary,
            visual: ProgressRing(
              progress: weekCount / _weeklyGoal,
              label: '$weekCount/$_weeklyGoal',
              color: AppColors.primary,
              size: 56,
            ),
          ),
        ),
      ],
    );
  }
}

class _ContinueCard extends StatelessWidget {
  final LibraryDoc? doc;
  const _ContinueCard({required this.doc});

  @override
  Widget build(BuildContext context) {
    final d = doc;
    if (d == null) {
      return _InlineEmpty(
        icon: CupertinoIcons.book,
        title: 'Your library is empty',
        message: 'Add notes, a PDF or a photo and chat with them here.',
        actionLabel: 'Add material',
        onAction: () => pushPage(context, const UploadMaterialScreen()),
      );
    }
    final state = AppScope.of(context);
    final messages = state.chatFor(d.id).length;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DocThumb(doc: d, size: 56),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      d.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.headline,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${d.subject} · ${StudyFormat.plural(d.pages, 'page')} · '
                      '${messages == 0 ? 'No chat yet' : StudyFormat.plural(messages, 'message')}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.bodySecondary.copyWith(fontSize: 13),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (d.topics.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final t in d.topics.take(3)) AppPill(t)],
            ),
          ],
          const SizedBox(height: AppSpacing.standard),
          AppButton(
            label: messages == 0 ? 'Start chatting' : 'Resume chat',
            icon: CupertinoIcons.chat_bubble_text_fill,
            height: 44,
            onPressed: () =>
                pushFullScreen(context, AiStudyChatScreen(docId: d.id)),
          ),
        ],
      ),
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions();

  @override
  Widget build(BuildContext context) {
    final items = <_ActionSpec>[
      _ActionSpec(
        'Calendar',
        CupertinoIcons.calendar,
        () => pushPage(context, const StudyCalendarScreen()),
      ),
      _ActionSpec(
        'Ask AI',
        CupertinoIcons.sparkles,
        () => pushFullScreen(context, const AiStudyChatScreen()),
      ),
      _ActionSpec(
        'Library',
        CupertinoIcons.book_fill,
        () => TabNav.of(context).goTo(1),
      ),
      _ActionSpec(
        'Solve',
        CupertinoIcons.function,
        () => TabNav.of(context).goTo(2),
      ),
      _ActionSpec(
        'Practice',
        CupertinoIcons.checkmark_circle_fill,
        () => TabNav.of(context).goTo(3),
      ),
      _ActionSpec(
        'Take a test',
        CupertinoIcons.doc_text_fill,
        () => pushFullScreen(context, const CreateTestScreen()),
      ),
    ];
    Widget row(List<_ActionSpec> r) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < r.length; i++) ...[
            if (i > 0) const SizedBox(width: AppSpacing.md),
            Expanded(child: _ActionTile(spec: r[i])),
          ],
        ],
      ),
    );
    return Column(
      children: [
        row(items.sublist(0, 3)),
        const SizedBox(height: AppSpacing.md),
        row(items.sublist(3)),
      ],
    );
  }
}

class _ActionSpec {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  const _ActionSpec(this.label, this.icon, this.onTap);
}

class _ActionTile extends StatelessWidget {
  final _ActionSpec spec;
  const _ActionTile({required this.spec});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: spec.label,
      child: AppTap(
        onTap: spec.onTap,
        child: GlassSurface(
          constraints: const BoxConstraints(minHeight: 88),
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              AppIconBadge(icon: spec.icon, size: 36),
              const SizedBox(height: AppSpacing.sm),
              Text(
                spec.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.bodySecondary.copyWith(
                  color: AppColors.textPrimary,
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

class _AttemptRow extends StatelessWidget {
  final QuizAttempt attempt;
  const _AttemptRow({required this.attempt});

  @override
  Widget build(BuildContext context) {
    final p = attempt.percent;
    final tone = p >= 80
        ? AppTone.success
        : p >= 50
        ? AppTone.warning
        : AppTone.danger;
    return AppRow(
      icon: attempt.kind == AttemptKind.test
          ? CupertinoIcons.doc_text_fill
          : CupertinoIcons.pencil_circle_fill,
      title: attempt.title,
      subtitle:
          '${attempt.kind == AttemptKind.test ? 'Test' : 'Practice'} · '
          '${attempt.correctCount}/${attempt.total} correct · '
          '${StudyFormat.relativeDay(attempt.date)}',
      trailing: AppPill('$p%', tone: tone),
      chevron: true,
      onTap: () => pushPage(context, AttemptResultsScreen(attempt: attempt)),
    );
  }
}

/// One row of the "Weakest topics" list: topic, accuracy, a progress bar and a
/// compact Practice button that opens a set for that topic.
class _WeakTopicRow extends StatelessWidget {
  final String topic;
  final int percent;
  const _WeakTopicRow({required this.topic, required this.percent});

  @override
  Widget build(BuildContext context) {
    final color = percent >= 50 ? AppColors.warning : AppColors.error;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.standard,
        vertical: AppSpacing.md,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        topic,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.headline,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          '$percent% correct',
                          maxLines: 1,
                          style: AppTypography.caption.copyWith(
                            color: color,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                AppProgressBar(value: percent / 100, color: color),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Semantics(
            label: 'Practice $topic',
            button: true,
            excludeSemantics: true,
            child: CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(44, 44),
              pressedOpacity: 0.7,
              onPressed: () => pushFullScreen(
                context,
                McqPracticeScreen(
                  title: 'Practice: $topic',
                  questions: StudyAi.questionsForTopic(topic),
                ),
              ),
              child: Container(
                height: 22,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.2),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      CupertinoIcons.play_fill,
                      size: 9,
                      color: AppColors.primaryDark,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Practice',
                      style: AppTypography.caption.copyWith(
                        color: AppColors.primaryDark,
                        fontWeight: FontWeight.w700,
                        fontSize: 11,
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

class _InlineEmpty extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _InlineEmpty({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: AppEmptyState(
          icon: icon,
          title: title,
          message: message,
          actionLabel: actionLabel,
          onAction: onAction,
        ),
      ),
    );
  }
}

class _TodayScheduleSection extends StatelessWidget {
  const _TodayScheduleSection();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final today = DateTime.now();
    final todayOccurrences = state.occurrencesForDay(today);

    if (todayOccurrences.isEmpty && state.sessions.isEmpty) {
      return const SizedBox.shrink();
    }

    final upcoming = todayOccurrences
        .where((o) => !o.isCompleted && !o.isSkipped)
        .toList();
    final completedCount = todayOccurrences.where((o) => o.isCompleted).length;

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionTitle(
            'Today\'s schedule',
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            actionLabel: 'Calendar',
            onAction: () => pushPage(context, const StudyCalendarScreen()),
          ),
          if (todayOccurrences.isEmpty)
            GlassSurface(
              padding: const EdgeInsets.all(AppSpacing.standard),
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.calendar_today,
                    size: 20,
                    color: AppColors.textSecondary,
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Text(
                      'No study sessions planned for today.',
                      style: AppTypography.bodySecondary.copyWith(fontSize: 13),
                    ),
                  ),
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    onPressed: () =>
                        pushPage(context, const StudyCalendarScreen()),
                    child: const Text(
                      'Plan',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else ...[
            AppSection(
              margin: EdgeInsets.zero,
              footer: completedCount > 0
                  ? '$completedCount of ${todayOccurrences.length} session${todayOccurrences.length == 1 ? '' : 's'} completed today'
                  : null,
              children: [
                for (final occ
                    in (upcoming.isNotEmpty
                        ? upcoming.take(2)
                        : todayOccurrences.take(2)))
                  AppRow(
                    icon: occ.isCompleted
                        ? CupertinoIcons.checkmark_circle_fill
                        : CupertinoIcons.clock_fill,
                    iconColor: occ.isCompleted
                        ? AppColors.primary
                        : AppColors.primaryDark,
                    title: '${occ.subject} • ${occ.time}',
                    subtitle: occ.session.title.isNotEmpty
                        ? occ.session.title
                        : '${occ.durationMinutes} min study block',
                    trailing: occ.isCompleted
                        ? AppPill('Done', tone: AppTone.success)
                        : AppPill(
                            '${occ.durationMinutes}m',
                            tone: AppTone.neutral,
                          ),
                    chevron: true,
                    onTap: () => pushPage(context, const StudyCalendarScreen()),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ───────────────────────────── Chat ─────────────────────────────

class AiStudyChatScreen extends StatefulWidget {
  final String? docId;
  const AiStudyChatScreen({super.key, this.docId});

  @override
  State<AiStudyChatScreen> createState() => _AiStudyChatScreenState();
}

class _AiStudyChatScreenState extends State<AiStudyChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();
  final ScrollController _scroll = ScrollController();

  /// Bumped when the chat is cleared or closed so a late answer is dropped.
  int _turn = 0;
  bool _typing = false;
  int _lastCount = -1;

  /// Files attached in this chat, newest last. They are read once and kept in
  /// memory for the session (not added to the library); every answer sees them.
  final List<LibraryDoc> _attached = [];

  /// The file in the composer, waiting to go out with the next message.
  _PendingFile? _pending;

  /// Voice input: on while the microphone is open. [_voiceSession] is bumped
  /// whenever a session ends early so its late words are ignored.
  bool _listening = false;
  int _voiceSession = 0;
  String _beforeVoice = '';

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onText);
  }

  @override
  void dispose() {
    _turn++;
    if (_listening) {
      _voiceSession++;
      VoiceInput.instance.cancel();
    }
    _controller.removeListener(_onText);
    _controller.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onText() {
    if (mounted) setState(() {});
  }

  AppState get _state => AppScope.read(context);
  LibraryDoc? get _doc => _state.docById(widget.docId);

  ChatMessage _msg(
    bool fromUser,
    String text, {
    AnswerSource? source,
    List<String> citations = const [],
  }) {
    return ChatMessage(
      id: _state.newId('m'),
      fromUser: fromUser,
      text: text,
      source: source,
      citations: citations,
      time: DateTime.now(),
    );
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  StudyChatAi get _brain =>
      StudyChatAi(QuizServicesScope.read(context).buildAiClient());

  /// Shows the typing indicator, then appends the reply from [build]. A real
  /// model can take a while; offline answers wait a beat so it feels natural.
  /// Returns the reply, or null when the chat moved on before it arrived.
  Future<ChatMessage?> _respond(
    Future<StudyChatResult> Function() build,
  ) async {
    final turn = ++_turn;
    setState(() => _typing = true);
    _scrollToEnd();
    StudyChatResult result;
    try {
      final done = await Future.wait<Object?>([
        build(),
        Future<void>.delayed(const Duration(milliseconds: 700)),
      ]);
      result = done.first as StudyChatResult;
    } catch (_) {
      result = const StudyChatResult(
        StudyAiReply('Something went wrong while answering. Please try again.'),
      );
    }
    if (!mounted || turn != _turn) return null;
    final r = result.reply;
    final reply = _msg(false, r.text, source: r.source, citations: r.citations);
    _state.addChatMessage(widget.docId, reply);
    setState(() => _typing = false);
    final err = result.error;
    if (err != null) {
      AppToast.show(
        context,
        '${err.message} Answered with the offline helper instead.',
        icon: CupertinoIcons.wifi_exclamationmark,
        iconColor: AppColors.warning,
      );
    }
    return reply;
  }

  void _send([String? preset]) {
    final pending = _pending;
    // Still reading the attachment: Send is disabled until it is ready.
    if (pending != null && pending.doc == null) return;
    final file = pending?.doc;
    var text = (preset ?? _controller.text).trim();
    if (text.isEmpty && file != null) {
      text = pending!.isImage
          ? 'Explain this photo and solve any questions in it.'
          : 'Explain what this file is about.';
    }
    if (text.isEmpty || _typing) return;
    _endVoice();
    _controller.clear();
    if (file != null) {
      _attached.add(file);
      if (_attached.length > 3) _attached.removeAt(0);
      setState(() => _pending = null);
    }
    // The file's name rides on the message ("Attached: …" draws as a chip).
    final shown = file == null
        ? text
        : '$chatAttachedPrefix${file.title}\n$text';
    _ask(shown);
  }

  /// Posts [question] as the student's message and answers it.
  Future<ChatMessage?> _ask(String question, {bool voice = false}) {
    final state = _state;
    state.addChatMessage(widget.docId, _msg(true, question));
    final brain = _brain;
    final history = List<ChatMessage>.of(state.chatFor(widget.docId));
    final attached = List<LibraryDoc>.of(_attached);
    return _respond(
      () => brain.answer(
        question: question,
        history: history,
        doc: state.docById(widget.docId),
        allDocs: state.docs,
        attached: attached,
        groundedOnly: state.settings.groundedAnswersOnly,
        voice: voice,
      ),
    );
  }

  /// Voice chat: each spoken question lands in this chat with its typed
  /// answer; the voice screen reads the answer aloud.
  Future<void> _openVoiceChat() async {
    if (_typing) return;
    _endVoice();
    _focus.unfocus();
    final allowed = await askForPermission(
      context,
      DevicePermission.microphone,
      announce: false,
      afterwards: 'tap voice chat again',
    );
    if (!allowed || !mounted) return;
    final aiOn = QuizServicesScope.read(context).aiAvailable;
    await pushFullScreen<void>(
      context,
      VoiceChatScreen(
        aiName: aiOn ? 'StudyBuddy AI' : 'Demo AI',
        suggestions: StudyAi.suggestedPrompts(_doc),
        ask: (question) async {
          if (!mounted || _typing) return null;
          return (await _ask(question, voice: true))?.text;
        },
      ),
      fullscreenDialog: true,
    );
  }

  void _answerGeneral(String question) {
    if (_typing) return;
    _state.addChatMessage(
      widget.docId,
      _msg(true, 'Answer from general knowledge'),
    );
    final brain = _brain;
    final history = List<ChatMessage>.of(_state.chatFor(widget.docId));
    _respond(() => brain.general(question: question, history: history));
  }

  // Last substantive AI answer (not "not found") and the question before it.
  (ChatMessage, String)? _lastAnswer(List<ChatMessage> messages) {
    for (var i = messages.length - 1; i >= 0; i--) {
      final m = messages[i];
      if (m.fromUser || m.source == null || m.source == AnswerSource.notFound) {
        continue;
      }
      var q = '';
      for (var j = i - 1; j >= 0; j--) {
        if (messages[j].fromUser) {
          q = messages[j].text;
          break;
        }
      }
      return (m, q);
    }
    return null;
  }

  void _quickSimplify(List<ChatMessage> messages) {
    final last = _lastAnswer(messages);
    if (last == null || _typing) return _needAnswerToast();
    final (m, q) = last;
    _state.addChatMessage(widget.docId, _msg(true, 'Explain that more simply'));
    final brain = _brain;
    _respond(
      () => brain.followUp(
        question: q,
        lastAnswer: m.text,
        simple: true,
        carry: StudyAiReply(m.text, source: m.source, citations: m.citations),
      ),
    );
  }

  void _quickExamples(List<ChatMessage> messages) {
    final last = _lastAnswer(messages);
    if (last == null || _typing) return _needAnswerToast();
    final (m, q) = last;
    final doc = _doc;
    _state.addChatMessage(widget.docId, _msg(true, 'Give me examples'));
    final brain = _brain;
    _respond(
      () => brain.followUp(
        question: q,
        lastAnswer: m.text,
        simple: false,
        doc: doc,
        carry: StudyAiReply(m.text, source: m.source, citations: m.citations),
      ),
    );
  }

  void _quickFlashcards(List<ChatMessage> messages) {
    final last = _lastAnswer(messages);
    if (last == null) return _needAnswerToast();
    final (m, q) = last;
    final doc = _doc;
    final proposals = StudyAi.flashcardsFrom(question: q, answer: m.text);
    final source = m.citations.isNotEmpty
        ? m.citations.first
        : (doc?.title ?? 'Study chat');
    final state = _state;
    final added = addStudyFlashcards(state, proposals, source: source);
    final msg = added == 0
        ? 'Those flashcards are already in your deck'
        : '${StudyFormat.plural(added, 'flashcard')} added';
    if (added > 0) {
      state.addChatMessage(
        widget.docId,
        _msg(
          false,
          'I saved ${StudyFormat.plural(added, 'flashcard')} from that answer. You can review them in Flashcards.',
        ),
      );
    }
    showStudyActionToast(
      context,
      msg,
      actionLabel: 'View',
      onAction: () => pushFullScreen(context, const FlashcardsDeckScreen()),
    );
  }

  void _quickMcqs(List<ChatMessage> messages) {
    final doc = _doc;
    String? subject = doc?.subject;
    if (subject == null) {
      for (final m in messages.reversed) {
        if (m.fromUser) {
          subject = StudyAi.guessSubject(m.text);
          if (subject != null) break;
        }
      }
    }
    final questions = StudyAi.questionsFor(
      subject: subject,
      topics: doc?.topics ?? const [],
    );
    pushFullScreen(
      context,
      McqPracticeScreen(
        title: doc == null
            ? 'Practice: ${subject ?? 'Mixed'}'
            : 'Practice: ${doc.title}',
        questions: questions,
      ),
    );
  }

  void _needAnswerToast() {
    AppToast.show(
      context,
      _typing
          ? 'Hold on, I am still answering'
          : 'Ask a question first, then I can work with the answer',
      icon: CupertinoIcons.info_circle_fill,
      iconColor: AppColors.info,
    );
  }

  // ───────── Menus ─────────

  Future<void> _menu() async {
    final doc = _doc;
    final actions = [if (doc != null) 'Document info', 'Clear chat'];
    final i = await showAppActionSheet(
      context,
      title: 'Study chat',
      actions: actions,
      destructive: {actions.length - 1},
    );
    if (i == null || !mounted) return;
    if (actions[i] == 'Document info' && doc != null) {
      _showDocInfo(doc);
    } else {
      final ok = await showAppConfirm(
        context,
        title: 'Clear this chat?',
        message: 'All messages in this conversation will be deleted.',
        confirmLabel: 'Clear chat',
        destructive: true,
      );
      if (!ok || !mounted) return;
      _turn++;
      _endVoice();
      _attached.clear();
      setState(() {
        _typing = false;
        _pending = null;
      });
      _state.clearChat(widget.docId);
    }
  }

  void _showDocInfo(LibraryDoc doc) {
    showAppSheet<void>(
      context,
      title: 'Document info',
      builder: (_) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.standard,
          AppSpacing.sm,
          AppSpacing.standard,
          AppSpacing.xl,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(doc.title, style: AppTypography.title3),
            const SizedBox(height: AppSpacing.md),
            AppSection(
              margin: const EdgeInsets.only(bottom: AppSpacing.standard),
              children: [
                AppRow(title: 'Subject', value: doc.subject),
                AppRow(title: 'Type', value: docKindLabel(doc.kind)),
                AppRow(
                  title: 'Length',
                  value: StudyFormat.plural(doc.pages, 'page'),
                ),
                AppRow(
                  title: 'Added',
                  value: StudyFormat.relativeDay(doc.addedAt),
                ),
              ],
            ),
            if (doc.summary.isNotEmpty) ...[
              Text('Summary', style: AppTypography.headline),
              const SizedBox(height: 4),
              Text(doc.summary, style: AppTypography.bodySecondary),
              const SizedBox(height: AppSpacing.standard),
            ],
            if (doc.topics.isNotEmpty) ...[
              Text('Topics', style: AppTypography.headline),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final t in doc.topics) AppPill(t, tone: AppTone.success),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _showCitation(String label) {
    final file = _attachedFor(label);
    final doc = file ?? _doc ?? _docFromCitation(label);
    final excerpt = file == null
        ? StudyAi.excerptFor(doc, label)
        : '“${file.content.length > 600 ? '${file.content.substring(0, 600).trimRight()}…' : file.content.trim()}”';
    showAppSheet<void>(
      context,
      title: 'Source',
      builder: (sheetContext) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.standard,
          AppSpacing.sm,
          AppSpacing.standard,
          AppSpacing.xl,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  CupertinoIcons.book_fill,
                  size: 18,
                  color: AppColors.primary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: Text(label, style: AppTypography.headline)),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpacing.standard),
              decoration: BoxDecoration(
                color: AppColors.citationBg,
                borderRadius: BorderRadius.circular(AppRadius.card),
                border: Border.all(color: AppColors.citationBorder),
              ),
              child: Text(
                excerpt,
                style: AppTypography.body.copyWith(fontStyle: FontStyle.italic),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              file != null
                  ? 'The text read from the file you attached to this chat.'
                  : 'Demo preview built from your document summary. The original page is not opened.',
              style: AppTypography.caption,
            ),
            const SizedBox(height: AppSpacing.standard),
            AppButton(
              label: 'Copy citation',
              icon: CupertinoIcons.doc_on_doc,
              style: AppButtonStyle.outline,
              height: 44,
              onPressed: () {
                Clipboard.setData(ClipboardData(text: label));
                Navigator.of(sheetContext).pop();
                AppToast.show(context, 'Citation copied');
              },
            ),
          ],
        ),
      ),
    );
  }

  LibraryDoc? _docFromCitation(String label) {
    for (final d in _state.docs) {
      if (label.startsWith(d.title)) return d;
    }
    return null;
  }

  /// The attached file a citation points to (attachments are cited by name).
  LibraryDoc? _attachedFor(String label) {
    for (final d in _attached.reversed) {
      if (d.title == label) return d;
    }
    return null;
  }

  // ───────── Attachments (file, photo, camera) ─────────

  static const _photoNeedsAi =
      'Reading photos needs AI, which needs a StudyBuddy account.';

  void _toastError(String message) => AppToast.show(
    context,
    message,
    icon: CupertinoIcons.exclamationmark_circle_fill,
    iconColor: AppColors.error,
  );

  Future<void> _attach() async {
    final i = await showAppActionSheet(
      context,
      title: 'Attach to chat',
      message:
          'Ask about a PDF or a photo of your notes or homework. It is read for '
          'this chat only and not added to your library.',
      actions: const ['Choose a file', 'Choose a photo'],
    );
    if (i == null || !mounted) return;
    final services = QuizServicesScope.read(context);
    if (i == 0) {
      final picked = await services.picker.pick(maxFiles: 1);
      if (picked.isEmpty || !mounted) return;
      await _read(picked.first);
      return;
    }
    await _photo(ScanSource.gallery);
  }

  Future<void> _photo(ScanSource source) async {
    final services = QuizServicesScope.read(context);
    // Photos are read with a vision model, so there is no point taking one.
    if (!services.aiReady) {
      _toastError(_photoNeedsAi);
      return;
    }
    final shot = await captureEditedPhoto(
      context,
      camera: services.camera,
      source: source,
      title: source == ScanSource.camera ? 'Scan for chat' : 'Photo for chat',
      confirmLabel: 'Attach photo',
      fileName: source == ScanSource.camera ? 'Scan.jpg' : 'Photo.jpg',
      afterwards: 'try again',
    );
    if (shot == null || !mounted) return;
    await _read(shot);
  }

  /// Checks [picked] against the plan's upload limits and reads its text (PDF
  /// text layer, or the vision model for pictures) into the composer.
  Future<void> _read(PickedQuizFile picked) async {
    final services = QuizServicesScope.read(context);
    final sub = _state.subscription;
    final batch = await QuizFileValidator.validateBatch(const [], [
      picked,
    ], limits: UploadLimits.fromPlanLimits(sub.plan, sub.limits));
    if (!mounted) return;
    if (batch.accepted.isEmpty) {
      _toastError(batch.rejected.first.reason);
      return;
    }
    final chosen = batch.accepted.first;
    final isImage = chosen.kind == QuizFileKind.image;
    if (isImage && !services.aiReady) {
      _toastError(_photoNeedsAi);
      return;
    }
    final pending = _PendingFile(chosen.name, isImage: isImage);
    setState(() => _pending = pending);
    try {
      final file = await shrinkForAi(chosen);
      final m = await MaterialIngestor(services).fromFile(file);
      if (!mounted || _pending != pending) return;
      final doc = LibraryDoc(
        id: _state.newId('att'),
        title: m.title,
        subject: m.subject ?? 'General',
        pages: m.pages,
        kind: m.kind,
        addedAt: DateTime.now(),
        content: MaterialIngestor.forStorage(m.text),
      );
      setState(() => _pending = pending.ready(doc));
      _focus.requestFocus();
    } catch (e) {
      if (!mounted || _pending != pending) return;
      setState(() => _pending = null);
      _toastError(
        e is MaterialException
            ? e.message
            : 'That file could not be read. Please try another one.',
      );
    }
  }

  // ───────── Voice input ─────────

  /// Ends a voice session early (sending, clearing, leaving) and ignores any
  /// words that still arrive from it.
  void _endVoice() {
    if (!_listening) return;
    _voiceSession++;
    VoiceInput.instance.cancel();
    setState(() => _listening = false);
  }

  Future<void> _toggleVoice() async {
    final voice = VoiceInput.instance;
    if (_listening) {
      // Keeps what was heard; onDone turns the button back.
      await voice.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    final allowed = await askForPermission(
      context,
      DevicePermission.microphone,
      announce: false,
      afterwards: 'tap the microphone again',
    );
    if (!allowed || !mounted) return;

    final session = ++_voiceSession;
    _beforeVoice = _controller.text.trimRight();
    final result = await voice.start(
      onWords: (words, _) {
        if (!mounted || session != _voiceSession) return;
        final text = _beforeVoice.isEmpty
            ? words
            : (words.isEmpty ? _beforeVoice : '$_beforeVoice $words');
        _controller.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
      },
      onDone: () {
        if (mounted && session == _voiceSession) {
          setState(() => _listening = false);
        }
      },
    );
    if (!mounted || session != _voiceSession) return;
    switch (result) {
      case VoiceStart.listening:
        setState(() => _listening = voice.isListening);
      case VoiceStart.denied:
        await showPermissionBlocked(
          context,
          title: 'Microphone is off',
          reason:
              'StudyBuddy needs the microphone and speech recognition to turn '
              'your voice into a question.',
          afterwards: 'tap the microphone again',
        );
      case VoiceStart.unavailable:
        _toastError(
          kIsWeb
              ? 'Voice input isn’t supported in this browser. Try Chrome, Edge or Safari, or type your question.'
              : 'Voice input isn’t available on this device. Type your question instead.',
        );
    }
  }

  // ───────── Build ─────────

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final doc = state.docById(widget.docId);
    final messages = state.chatFor(widget.docId);

    if (widget.docId != null && doc == null) {
      return const AppFlowPage(
        title: 'Study chat',
        child: SingleChildScrollView(
          child: AppEmptyState(
            icon: CupertinoIcons.doc_text_search,
            title: 'Document not found',
            message: 'This document is no longer in your library.',
          ),
        ),
      );
    }

    if (messages.length != _lastCount) {
      _lastCount = messages.length;
      _scrollToEnd();
    }

    final hasAnswer = _lastAnswer(messages) != null;
    final grounded = state.settings.groundedAnswersOnly;
    final pending = _pending;
    final canSend =
        !_typing &&
        (pending == null
            ? _controller.text.trim().isNotEmpty
            : pending.doc != null);
    final aiOn = QuizServicesScope.of(context).aiAvailable;
    final aiName = aiOn ? 'StudyBuddy AI' : 'Demo AI';

    return AppFlowPage(
      titleWidget: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Study chat',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.headline.copyWith(fontSize: 16, height: 1.2),
          ),
          Text(
            doc?.title ?? 'General',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.caption.copyWith(height: 1.2),
          ),
        ],
      ),
      trailing: AppNavIconButton(
        icon: CupertinoIcons.ellipsis_circle,
        semanticLabel: 'More options',
        onPressed: _menu,
      ),
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasAnswer)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: SizedBox(
                height: 36,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      AppChip(
                        label: 'Explain simpler',
                        icon: CupertinoIcons.lightbulb,
                        onTap: () => _quickSimplify(messages),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      AppChip(
                        label: 'Give examples',
                        icon: CupertinoIcons.list_bullet,
                        onTap: () => _quickExamples(messages),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      AppChip(
                        label: 'Make flashcards',
                        icon: CupertinoIcons.rectangle_stack,
                        onTap: () => _quickFlashcards(messages),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      AppChip(
                        label: 'Generate MCQs',
                        icon: CupertinoIcons.checkmark_square,
                        onTap: () => _quickMcqs(messages),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (pending != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: _PendingChip(
                file: pending,
                onRemove: () => setState(() => _pending = null),
              ),
            ),
          _Composer(
            controller: _controller,
            focusNode: _focus,
            canSend: canSend,
            listening: _listening,
            onSend: _send,
            onAttach: _attach,
            onCamera: () => _photo(ScanSource.camera),
            onMic: _toggleVoice,
            // An empty box offers a spoken conversation instead of Send.
            voiceChat:
                pending == null &&
                !_listening &&
                _controller.text.trim().isEmpty,
            onVoiceChat: _typing ? null : _openVoiceChat,
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.standard,
              vertical: AppSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: AppColors.glass,
              border: Border(
                bottom: BorderSide(color: AppColors.glassEdge, width: 0.5),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  doc == null
                      ? CupertinoIcons.sparkles
                      : CupertinoIcons.checkmark_seal_fill,
                  size: 14,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    doc == null
                        ? 'General chat · $aiName uses your library when it matches'
                        : grounded
                        ? 'Grounded answers on · answering from this document'
                        : 'Grounded answers off · may use general knowledge',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.caption,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: messages.isEmpty && !_typing
                ? _EmptyChat(doc: doc, aiOn: aiOn, onPrompt: _send)
                : LayoutBuilder(
                    builder: (context, c) => ListView.builder(
                      controller: _scroll,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.standard,
                        AppSpacing.standard,
                        AppSpacing.standard,
                        AppSpacing.standard,
                      ),
                      itemCount: messages.length + (_typing ? 1 : 0),
                      itemBuilder: (context, i) {
                        if (i == messages.length) {
                          return _TypingBubble(aiName: aiName);
                        }
                        final m = messages[i];
                        String? question;
                        if (!m.fromUser && m.source == AnswerSource.notFound) {
                          for (var j = i - 1; j >= 0; j--) {
                            if (messages[j].fromUser) {
                              question = messages[j].text;
                              break;
                            }
                          }
                        }
                        return Padding(
                          padding: const EdgeInsets.only(bottom: AppSpacing.md),
                          child: _Bubble(
                            message: m,
                            aiName: aiName,
                            maxWidth: c.maxWidth - AppSpacing.standard * 2,
                            onCitation: _showCitation,
                            onGeneral: question == null
                                ? null
                                : () => _answerGeneral(question!),
                            onCopy: () {
                              Clipboard.setData(ClipboardData(text: m.text));
                              AppToast.show(context, 'Message copied');
                            },
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _EmptyChat extends StatelessWidget {
  final LibraryDoc? doc;
  final ValueChanged<String> onPrompt;
  final bool aiOn;
  const _EmptyChat({
    required this.doc,
    required this.aiOn,
    required this.onPrompt,
  });

  @override
  Widget build(BuildContext context) {
    final prompts = StudyAi.suggestedPrompts(doc);
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: AppSpacing.md),
          const AppIconBadge(icon: CupertinoIcons.sparkles, size: 48),
          const SizedBox(height: AppSpacing.md),
          Text(
            doc == null ? 'Ask me anything' : 'Ask about your notes',
            style: AppTypography.title2,
          ),
          const SizedBox(height: 4),
          Text(
            doc == null
                ? (aiOn
                      ? 'Ask a question. I answer from your library when it matches, and from what I know otherwise.'
                      : 'Demo AI answers from a small built-in knowledge base and your library.')
                : 'Answers come from “${doc!.title}” with page references you can tap.',
            style: AppTypography.bodySecondary,
          ),
          const SizedBox(height: AppSpacing.xl),
          Text(
            'Try asking',
            style: AppTypography.caption.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final p in prompts)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: AppTap(
                onTap: () => onPrompt(p),
                child: GlassSurface(
                  width: double.infinity,
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.standard,
                    vertical: AppSpacing.md,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          p,
                          style: AppTypography.body.copyWith(fontSize: 15),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      const Icon(
                        CupertinoIcons.arrow_up_circle_fill,
                        size: 22,
                        color: AppColors.primary,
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

class _Bubble extends StatelessWidget {
  final ChatMessage message;
  final double maxWidth;
  final ValueChanged<String> onCitation;
  final VoidCallback? onGeneral;
  final VoidCallback onCopy;

  final String aiName;

  const _Bubble({
    required this.aiName,
    required this.message,
    required this.maxWidth,
    required this.onCitation,
    required this.onGeneral,
    required this.onCopy,
  });

  /// The user's words, with an "Attached: `name`" first line drawn as a chip.
  Widget _userText(String text) {
    final style = AppTypography.body.copyWith(color: CupertinoColors.white);
    if (!text.startsWith(chatAttachedPrefix)) return Text(text, style: style);
    final nl = text.indexOf('\n');
    final name = text.substring(
      chatAttachedPrefix.length,
      nl < 0 ? text.length : nl,
    );
    final rest = nl < 0 ? '' : text.substring(nl + 1).trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          label: 'Attachment $name',
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: CupertinoColors.white.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  CupertinoIcons.paperclip,
                  size: 14,
                  color: CupertinoColors.white,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.caption.copyWith(
                      color: CupertinoColors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (rest.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(rest, style: style),
        ],
      ],
    );
  }

  SourceBadgeType _badge(AnswerSource s) => switch (s) {
    AnswerSource.notes => SourceBadgeType.fromUploadedNotes,
    AnswerSource.general => SourceBadgeType.generalAiKnowledge,
    AnswerSource.notFound => SourceBadgeType.notFoundInNotes,
  };

  @override
  Widget build(BuildContext context) {
    final m = message;
    if (m.fromUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: GestureDetector(
          onLongPress: onCopy,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth * 0.82),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFF22B358), AppColors.primary],
                ),
                boxShadow: AppShadows.primaryGlow,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(18),
                  topRight: Radius.circular(18),
                  bottomLeft: Radius.circular(18),
                  bottomRight: Radius.circular(4),
                ),
              ),
              child: _userText(m.text),
            ),
          ),
        ),
      );
    }
    final bubbleMax = maxWidth * 0.92;
    return Align(
      alignment: Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: onCopy,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: bubbleMax),
          child: GlassSurface(
            padding: const EdgeInsets.all(14),
            blur: 14,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(4),
              bottomRight: Radius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (m.source != null) ...[
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: AppSourceBadge(type: _badge(m.source!)),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
                Text(m.text, style: AppTypography.body),
                if (m.citations.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.md),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final c in m.citations)
                        _CitationChip(
                          label: c,
                          maxWidth: bubbleMax - 28,
                          onTap: () => onCitation(c),
                        ),
                    ],
                  ),
                ],
                if (onGeneral != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  AppButton(
                    label: 'Answer from general knowledge',
                    icon: CupertinoIcons.globe,
                    style: AppButtonStyle.tinted,
                    height: 40,
                    onPressed: onGeneral,
                  ),
                ],
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        aiName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.caption.copyWith(
                          color: AppColors.textMuted,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    _CopyButton(text: m.text),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Round copy icon under an answer; shows a tick for a moment after a tap.
class _CopyButton extends StatefulWidget {
  final String text;
  const _CopyButton({required this.text});

  @override
  State<_CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<_CopyButton> {
  Timer? _reset;
  bool _copied = false;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (!mounted) return;
    setState(() => _copied = true);
    _reset?.cancel();
    _reset = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final color = _copied ? AppColors.citationText : AppColors.textSecondary;
    return Semantics(
      button: true,
      label: _copied ? 'Copied' : 'Copy message',
      excludeSemantics: true,
      child: AppTap(
        onTap: _copy,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _copied ? AppColors.primaryLight : AppColors.inkFaint,
            shape: BoxShape.circle,
          ),
          child: Icon(
            _copied ? CupertinoIcons.checkmark_alt : CupertinoIcons.doc_on_doc,
            size: 16,
            color: color,
          ),
        ),
      ),
    );
  }
}

class _CitationChip extends StatelessWidget {
  final String label;
  final double maxWidth;
  final VoidCallback onTap;

  const _CitationChip({
    required this.label,
    required this.maxWidth,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Citation $label',
      child: AppTap(
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(maxWidth: maxWidth, minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: AppColors.citationBg,
            borderRadius: BorderRadius.circular(AppRadius.full),
            border: Border.all(color: AppColors.citationBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                CupertinoIcons.book,
                size: 13,
                color: AppColors.citationText,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption.copyWith(
                    color: AppColors.citationText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                CupertinoIcons.arrow_up_right,
                size: 11,
                color: AppColors.citationText.withValues(alpha: 0.7),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TypingBubble extends StatelessWidget {
  final String aiName;
  const _TypingBubble({required this.aiName});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        label: '$aiName is typing',
        child: GlassSurface(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          radius: 18,
          blur: 14,
          child: const _TypingDots(),
        ),
      ),
    );
  }
}

class _TypingDots extends StatefulWidget {
  const _TypingDots();

  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < 3; i++)
            Container(
              width: 7,
              height: 7,
              margin: EdgeInsets.only(right: i < 2 ? 5 : 0),
              decoration: BoxDecoration(
                color: AppColors.textMuted.withValues(
                  alpha:
                      0.35 +
                      0.65 *
                          (((_c.value * 3) - i).clamp(0.0, 1.0)) *
                          (1 - ((_c.value * 3) - i - 1).clamp(0.0, 1.0)),
                ),
                shape: BoxShape.circle,
              ),
            ),
        ],
      ),
    );
  }
}

/// Marks a user message that carried an attachment: "Attached: `name`" on the
/// first line, the question below. [_Bubble] draws that line as a file chip.
const chatAttachedPrefix = 'Attached: ';

/// A file in the composer: being read ([doc] null) or ready to send.
class _PendingFile {
  final String name;
  final bool isImage;
  final LibraryDoc? doc;
  const _PendingFile(this.name, {required this.isImage, this.doc});

  _PendingFile ready(LibraryDoc doc) =>
      _PendingFile(name, isImage: isImage, doc: doc);
}

class _PendingChip extends StatelessWidget {
  final _PendingFile file;
  final VoidCallback onRemove;
  const _PendingChip({required this.file, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final doc = file.doc;
    final status = doc == null
        ? (file.isImage ? 'Reading the photo…' : 'Reading the file…')
        : '${StudyFormat.plural(doc.pages, 'page')} read · ask anything about it';
    return Semantics(
      container: true,
      label: doc == null
          ? 'Reading ${file.name}'
          : 'Attached ${file.name}, ready to send',
      child: GlassSurface(
        width: double.infinity,
        radius: AppRadius.card,
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              alignment: Alignment.center,
              child: doc == null
                  ? const AppSpinner(size: 18)
                  : Icon(
                      file.isImage
                          ? CupertinoIcons.photo
                          : CupertinoIcons.doc_text,
                      size: 18,
                      color: AppColors.primary,
                    ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.footnote.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.caption,
                  ),
                ],
              ),
            ),
            Semantics(
              container: true,
              button: true,
              label: 'Remove attachment',
              child: CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(44, 44),
                onPressed: onRemove,
                child: Icon(
                  CupertinoIcons.xmark_circle_fill,
                  size: 22,
                  color: AppColors.textMuted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool canSend;
  final bool listening;
  final VoidCallback onSend;
  final VoidCallback onAttach;
  final VoidCallback onCamera;
  final VoidCallback onMic;

  /// Shows the voice chat button in place of Send.
  final bool voiceChat;
  final VoidCallback? onVoiceChat;

  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.canSend,
    required this.listening,
    required this.onSend,
    required this.onAttach,
    required this.onCamera,
    required this.onMic,
    this.voiceChat = false,
    this.onVoiceChat,
  });

  Widget _icon(IconData icon, String label, VoidCallback onTap) {
    return Semantics(
      button: true,
      label: label,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: const Size(36, 44),
        onPressed: onTap,
        child: Icon(icon, size: 22, color: AppColors.textSecondary),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        // While dictating the field gets the whole row, so the words being
        // heard have room instead of wrapping in a narrow box.
        if (!listening) ...[
          _icon(CupertinoIcons.paperclip, 'Attach a file', onAttach),
          _icon(CupertinoIcons.camera, 'Scan with camera', onCamera),
          const SizedBox(width: 2),
        ],
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: CupertinoTextField(
              controller: controller,
              focusNode: focusNode,
              placeholder: listening ? 'Listening…' : 'Ask a question',
              minLines: 1,
              maxLines: 5,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              style: AppTypography.body.copyWith(fontSize: 16),
              placeholderStyle: AppTypography.body.copyWith(
                fontSize: 16,
                color: listening
                    ? AppColors.error
                    : AppColors.textSecondary.withValues(alpha: 0.85),
              ),
              cursorColor: AppColors.primary,
              prefix: listening
                  ? const Padding(
                      padding: EdgeInsets.only(left: 14),
                      child: _RecDot(),
                    )
                  : null,
              padding: EdgeInsets.fromLTRB(listening ? 8 : 14, 10, 14, 10),
              suffix: Semantics(
                container: true,
                button: true,
                label: listening ? 'Stop voice input' : 'Voice input',
                child: CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(36, 36),
                  onPressed: onMic,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 150),
                    child: Icon(
                      listening
                          ? CupertinoIcons.stop_circle_fill
                          : CupertinoIcons.mic,
                      key: ValueKey(listening),
                      size: listening ? 24 : 20,
                      color: listening
                          ? AppColors.error
                          : AppColors.textSecondary,
                    ),
                  ),
                ),
              ),
              decoration: BoxDecoration(
                color: AppColors.glass,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: listening
                      ? AppColors.error.withValues(alpha: 0.6)
                      : AppColors.glassEdge,
                ),
              ),
            ),
          ),
        ),
        if (voiceChat)
          Semantics(
            button: true,
            enabled: onVoiceChat != null,
            label: 'Start voice chat',
            excludeSemantics: true,
            child: CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(44, 44),
              onPressed: onVoiceChat,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: onVoiceChat != null
                      ? AppColors.textPrimary
                      : AppColors.surfaceContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  CupertinoIcons.waveform,
                  size: 18,
                  color: onVoiceChat != null
                      ? AppColors.surface
                      : AppColors.textMuted,
                ),
              ),
            ),
          )
        else
          Semantics(
            button: true,
            enabled: canSend,
            label: 'Send message',
            child: CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(44, 44),
              onPressed: canSend ? onSend : null,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: canSend
                      ? AppColors.primary
                      : AppColors.surfaceContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  CupertinoIcons.arrow_up,
                  size: 18,
                  color: canSend ? CupertinoColors.white : AppColors.textMuted,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Small red dot that says "recording" inside the composer.
class _RecDot extends StatelessWidget {
  const _RecDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(
        color: AppColors.error,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: AppColors.error.withValues(alpha: 0.35),
            blurRadius: 0,
            spreadRadius: 3,
          ),
        ],
      ),
    );
  }
}
