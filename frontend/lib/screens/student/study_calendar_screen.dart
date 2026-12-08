import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/subject_colors.dart';
import '../../core/widgets/glass.dart';
import '../../core/widgets/ios_widgets.dart';
import '../../core/widgets/progress_widgets.dart';
import '../../models/models.dart';
import 'subjects_screen.dart';

enum CalendarViewMode { day, week, month, progress }

/// Full-featured study calendar and scheduler.
/// Supports Day, Week, and Month views, recurring study sessions, subject-colored
/// cards, reminders, completion tracking, and analytics.
class StudyCalendarScreen extends StatefulWidget {
  final CalendarViewMode initialMode;
  final DateTime? initialDate;

  const StudyCalendarScreen({
    super.key,
    this.initialMode = CalendarViewMode.week,
    this.initialDate,
  });

  @override
  State<StudyCalendarScreen> createState() => _StudyCalendarScreenState();
}

class _StudyCalendarScreenState extends State<StudyCalendarScreen> {
  late CalendarViewMode _viewMode = widget.initialMode;
  late DateTime _selectedDate = widget.initialDate ?? DateTime.now();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);

    return CupertinoPageScaffold(
      backgroundColor: AppColors.background,
      child: Stack(
        children: [
          const Positioned.fill(child: AppBackdrop(child: SizedBox.expand())),
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                _buildHeader(context),
                _buildViewSelector(),
                _buildDateNavigator(),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    child: _buildCurrentView(state),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ───────────── Navigation & Header ─────────────

  Widget _buildHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        AppSpacing.sm,
        AppSpacing.standard,
        AppSpacing.sm,
      ),
      child: Row(
        children: [
          const GlassBackButton(),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Study Calendar',
                  style: AppTypography.title2.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  'Schedule & track sessions',
                  style: AppTypography.caption.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: () => _openSessionEditor(context),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: AppColors.primary,
                borderRadius: BorderRadius.circular(AppRadius.full),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.35),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    CupertinoIcons.plus,
                    size: 16,
                    color: CupertinoColors.white,
                  ),
                  SizedBox(width: 4),
                  Text(
                    'Schedule',
                    style: TextStyle(
                      color: CupertinoColors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildViewSelector() {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.standard,
        vertical: AppSpacing.xs,
      ),
      child: GlassSurface(
        borderRadius: BorderRadius.circular(AppRadius.input),
        padding: const EdgeInsets.all(3),
        child: Row(
          children: [
            _viewTab(
              CalendarViewMode.day,
              'Day',
              CupertinoIcons.calendar_today,
            ),
            _viewTab(
              CalendarViewMode.week,
              'Week',
              CupertinoIcons.square_grid_2x2,
            ),
            _viewTab(CalendarViewMode.month, 'Month', CupertinoIcons.calendar),
            _viewTab(
              CalendarViewMode.progress,
              'Progress',
              CupertinoIcons.chart_bar_alt_fill,
            ),
          ],
        ),
      ),
    );
  }

  Widget _viewTab(CalendarViewMode mode, String label, IconData icon) {
    final selected = _viewMode == mode;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _viewMode = mode),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: selected ? AppColors.surface : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.input - 2),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: AppColors.inkSoft,
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          // Scales down instead of overflowing on narrow phones / large text.
          child: Semantics(
            button: true,
            selected: selected,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      icon,
                      size: 14,
                      color: selected
                          ? AppColors.primary
                          : AppColors.textSecondary,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: selected
                            ? AppColors.textPrimary
                            : AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDateNavigator() {
    if (_viewMode == CalendarViewMode.progress) {
      return const SizedBox(height: 6);
    }

    final isToday = _isSameDay(_selectedDate, DateTime.now());
    String label;
    switch (_viewMode) {
      case CalendarViewMode.day:
        label = _formatDayTitle(_selectedDate);
        break;
      case CalendarViewMode.week:
        final start = _weekStart(_selectedDate);
        final end = DateTime(start.year, start.month, start.day + 6);
        label =
            '${_monthName(start.month)} ${start.day} – ${_monthName(end.month)} ${end.day}, ${end.year}';
        break;
      case CalendarViewMode.month:
        label = '${_fullMonthName(_selectedDate.month)} ${_selectedDate.year}';
        break;
      case CalendarViewMode.progress:
        label = '';
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        AppSpacing.xs,
        AppSpacing.standard,
        AppSpacing.sm,
      ),
      child: Row(
        children: [
          CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: () => _navigateDate(-1),
            child: Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: AppColors.surface.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(AppRadius.full),
                border: Border.all(color: AppColors.border, width: 0.8),
              ),
              child: const Icon(CupertinoIcons.chevron_left, size: 16),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: AppTypography.headline.copyWith(
                fontWeight: FontWeight.w600,
                fontSize: 15,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: () => _navigateDate(1),
            child: Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: AppColors.surface.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(AppRadius.full),
                border: Border.all(color: AppColors.border, width: 0.8),
              ),
              child: const Icon(CupertinoIcons.chevron_right, size: 16),
            ),
          ),
          if (!isToday) ...[
            const SizedBox(width: AppSpacing.sm),
            GestureDetector(
              onTap: () => setState(() => _selectedDate = DateTime.now()),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppRadius.full),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.3),
                  ),
                ),
                child: Text(
                  'Today',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primary,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _navigateDate(int delta) {
    setState(() {
      switch (_viewMode) {
        // Calendar arithmetic, not Duration, so DST changes can't skip a day.
        case CalendarViewMode.day:
          _selectedDate = DateTime(
            _selectedDate.year,
            _selectedDate.month,
            _selectedDate.day + delta,
          );
          break;
        case CalendarViewMode.week:
          _selectedDate = DateTime(
            _selectedDate.year,
            _selectedDate.month,
            _selectedDate.day + delta * 7,
          );
          break;
        case CalendarViewMode.month:
          var m = _selectedDate.month + delta;
          var y = _selectedDate.year;
          if (m > 12) {
            m = 1;
            y++;
          } else if (m < 1) {
            m = 12;
            y--;
          }
          final maxDay = DateTime(y, m + 1, 0).day;
          _selectedDate = DateTime(y, m, math.min(_selectedDate.day, maxDay));
          break;
        case CalendarViewMode.progress:
          break;
      }
    });
  }

  // ───────────── View Builders ─────────────

  Widget _buildCurrentView(AppState state) {
    switch (_viewMode) {
      case CalendarViewMode.day:
        return _DayView(
          date: _selectedDate,
          state: state,
          onTapOccurrence: (occ) => _openOccurrenceSheet(context, occ),
          onTapEmptySlot: (date, hour) =>
              _openSessionEditor(context, date: date, hour: hour),
        );
      case CalendarViewMode.week:
        return _WeekView(
          date: _selectedDate,
          state: state,
          onSelectDate: (d) => setState(() => _selectedDate = d),
          onTapOccurrence: (occ) => _openOccurrenceSheet(context, occ),
          onAddSession: () => _openSessionEditor(context, date: _selectedDate),
        );
      case CalendarViewMode.month:
        return _MonthView(
          date: _selectedDate,
          state: state,
          onSelectDate: (d) => setState(() => _selectedDate = d),
          onTapOccurrence: (occ) => _openOccurrenceSheet(context, occ),
          onAddSession: () => _openSessionEditor(context, date: _selectedDate),
        );
      case CalendarViewMode.progress:
        return _CalendarProgressView(state: state, date: _selectedDate);
    }
  }

  // ───────────── Action Sheets ─────────────

  void _openSessionEditor(BuildContext context, {DateTime? date, int? hour}) {
    showAppSheet<void>(
      context,
      title: 'Schedule Study Session',
      builder: (_) => _SessionEditorSheet(
        initialDate: date ?? _selectedDate,
        initialHour: hour,
      ),
    );
  }

  void _openOccurrenceSheet(BuildContext context, SessionOccurrence occ) {
    showAppSheet<void>(
      context,
      title: occ.subject,
      builder: (_) => _OccurrenceActionSheet(occurrence: occ),
    );
  }

  // ───────────── Date Helpers ─────────────

  static DateTime _weekStart(DateTime d) {
    return DateTime(d.year, d.month, d.day - (d.weekday - 1));
  }

  static bool _isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  static String _monthName(int m) {
    const names = [
      '',
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return names[m];
  }

  static String _fullMonthName(int m) {
    const names = [
      '',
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
    return names[m];
  }

  static String _formatDayTitle(DateTime d) {
    const days = [
      '',
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    return '${days[d.weekday]}, ${_monthName(d.month)} ${d.day}';
  }
}

// ───────────────────────────── Day View ─────────────────────────────

class _DayView extends StatelessWidget {
  final DateTime date;
  final AppState state;
  final ValueChanged<SessionOccurrence> onTapOccurrence;
  final void Function(DateTime date, int hour) onTapEmptySlot;

  const _DayView({
    required this.date,
    required this.state,
    required this.onTapOccurrence,
    required this.onTapEmptySlot,
  });

  @override
  Widget build(BuildContext context) {
    final occurrences = state.occurrencesForDay(date);

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        AppSpacing.xs,
        AppSpacing.standard,
        AppSpacing.xxl,
      ),
      children: [
        if (occurrences.isEmpty)
          _buildEmptyDayState(context)
        else
          for (final occ in occurrences)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: _SessionCard(
                occurrence: occ,
                knownSubjects: state.studySubjects,
                onTap: () => onTapOccurrence(occ),
              ),
            ),
        const SizedBox(height: AppSpacing.lg),
        _buildHourlySlots(context, occurrences),
      ],
    );
  }

  Widget _buildEmptyDayState(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
      child: GlassSurface(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(
                CupertinoIcons.calendar_badge_plus,
                size: 28,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'No study sessions scheduled',
              style: AppTypography.headline.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Stay consistent by scheduling time for your subjects.',
              textAlign: TextAlign.center,
              style: AppTypography.bodySecondary,
            ),
            const SizedBox(height: AppSpacing.standard),
            AppButton(
              label: 'Schedule a session',
              icon: CupertinoIcons.plus,
              onPressed: () => onTapEmptySlot(date, 10),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHourlySlots(
    BuildContext context,
    List<SessionOccurrence> occurrences,
  ) {
    // 08:00 to 21:00 time blocks
    const startHour = 8;
    const endHour = 21;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm, left: 4),
          child: Text(
            'Timeline',
            style: AppTypography.headline.copyWith(
              fontSize: 14,
              color: AppColors.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        GlassSurface(
          borderRadius: BorderRadius.circular(AppRadius.card),
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: Column(
            children: [
              for (var hour = startHour; hour <= endHour; hour++)
                _buildTimelineRow(context, hour, occurrences),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTimelineRow(
    BuildContext context,
    int hour,
    List<SessionOccurrence> occurrences,
  ) {
    final hourStr = '${hour.toString().padLeft(2, '0')}:00';
    final matching = occurrences.where((o) {
      final occHour = int.tryParse(o.time.split(':').first) ?? -1;
      return occHour == hour;
    }).toList();

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (matching.isEmpty) {
          onTapEmptySlot(date, hour);
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.standard,
          vertical: 10,
        ),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: AppColors.divider.withValues(alpha: 0.5),
              width: 0.5,
            ),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 50,
              child: Text(
                hourStr,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: matching.isNotEmpty
                  ? Column(
                      children: [
                        for (final occ in matching)
                          GestureDetector(
                            onTap: () => onTapOccurrence(occ),
                            child: _TimelineSessionPill(
                              occurrence: occ,
                              knownSubjects: state.studySubjects,
                            ),
                          ),
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: Container(
                            height: 1,
                            color: AppColors.divider.withValues(alpha: 0.4),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(
                          CupertinoIcons.plus_circle,
                          size: 14,
                          color: AppColors.textSecondary.withValues(alpha: 0.4),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────── Week View ─────────────────────────────

class _WeekView extends StatelessWidget {
  final DateTime date;
  final AppState state;
  final ValueChanged<DateTime> onSelectDate;
  final ValueChanged<SessionOccurrence> onTapOccurrence;
  final VoidCallback onAddSession;

  const _WeekView({
    required this.date,
    required this.state,
    required this.onSelectDate,
    required this.onTapOccurrence,
    required this.onAddSession,
  });

  @override
  Widget build(BuildContext context) {
    final weekStart = _StudyCalendarScreenState._weekStart(date);
    final weekEnd = DateTime(
      weekStart.year,
      weekStart.month,
      weekStart.day + 6,
      23,
      59,
    );
    final weekOccurrences = state.occurrencesForRange(weekStart, weekEnd);
    final selectedOccurrences = state.occurrencesForDay(date);

    // Weekly metrics
    final completedCount = weekOccurrences.where((o) => o.isCompleted).length;
    final totalWeekMinutes = weekOccurrences.fold<int>(
      0,
      (s, o) => s + o.durationMinutes,
    );
    final completedMinutes = weekOccurrences
        .where((o) => o.isCompleted)
        .fold<int>(0, (s, o) => s + o.durationMinutes);

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        AppSpacing.xs,
        AppSpacing.standard,
        AppSpacing.xxl,
      ),
      children: [
        _buildWeekStrip(context, weekStart, weekOccurrences),
        const SizedBox(height: AppSpacing.standard),
        _buildWeekSummaryCard(
          totalSessions: weekOccurrences.length,
          completedSessions: completedCount,
          totalMinutes: totalWeekMinutes,
          completedMinutes: completedMinutes,
        ),
        const SizedBox(height: AppSpacing.standard),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                '${_StudyCalendarScreenState._monthName(date.month)} ${date.day} Agenda',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.headline.copyWith(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ),
            CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: onAddSession,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(CupertinoIcons.plus, size: 14, color: AppColors.primary),
                  const SizedBox(width: 2),
                  Text(
                    'Add session',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        if (selectedOccurrences.isEmpty)
          _buildDayEmptyAgenda(context)
        else
          for (final occ in selectedOccurrences)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: _SessionCard(
                occurrence: occ,
                knownSubjects: state.studySubjects,
                onTap: () => onTapOccurrence(occ),
              ),
            ),
      ],
    );
  }

  Widget _buildWeekStrip(
    BuildContext context,
    DateTime weekStart,
    List<SessionOccurrence> weekOccurrences,
  ) {
    const dayNames = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    final now = DateTime.now();

    return GlassSurface(
      borderRadius: BorderRadius.circular(AppRadius.card),
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          for (var i = 0; i < 7; i++) ...[
            Builder(
              builder: (context) {
                final day = DateTime(
                  weekStart.year,
                  weekStart.month,
                  weekStart.day + i,
                );
                final isSelected = _StudyCalendarScreenState._isSameDay(
                  day,
                  date,
                );
                final isToday = _StudyCalendarScreenState._isSameDay(day, now);
                final dayOccurrences = weekOccurrences
                    .where((o) => o.isSameDay(day))
                    .toList();

                return Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onSelectDate(day),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppColors.primary
                            : isToday
                            ? AppColors.primary.withValues(alpha: 0.12)
                            : CupertinoColors.transparent,
                        borderRadius: BorderRadius.circular(AppRadius.input),
                        border: isToday && !isSelected
                            ? Border.all(
                                color: AppColors.primary.withValues(alpha: 0.4),
                              )
                            : null,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            dayNames[i],
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: isSelected
                                  ? CupertinoColors.white
                                  : AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${day.day}',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: isSelected || isToday
                                  ? FontWeight.bold
                                  : FontWeight.w500,
                              color: isSelected
                                  ? CupertinoColors.white
                                  : isToday
                                  ? AppColors.primary
                                  : AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 5),
                          _buildDayDots(dayOccurrences, isSelected),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDayDots(
    List<SessionOccurrence> dayOccurrences,
    bool isSelected,
  ) {
    if (dayOccurrences.isEmpty) {
      return const SizedBox(height: 6);
    }
    return SizedBox(
      height: 6,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (final occ in dayOccurrences.take(3)) ...[
            Container(
              width: 5,
              height: 5,
              margin: const EdgeInsets.symmetric(horizontal: 1),
              decoration: BoxDecoration(
                color: isSelected
                    ? CupertinoColors.white.withValues(alpha: 0.85)
                    : SubjectColor.forSubject(
                        occ.subject,
                        state.studySubjects,
                      ).primary,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWeekSummaryCard({
    required int totalSessions,
    required int completedSessions,
    required int totalMinutes,
    required int completedMinutes,
  }) {
    final pct = totalSessions > 0 ? (completedSessions / totalSessions) : 0.0;
    final hrs = (completedMinutes / 60).toStringAsFixed(1);

    return GlassSurface(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Row(
        children: [
          ProgressRing(
            progress: pct,
            size: 54,
            color: AppColors.primary,
            label: '${(pct * 100).round()}%',
          ),
          const SizedBox(width: AppSpacing.standard),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Week Completion',
                  style: AppTypography.headline.copyWith(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$completedSessions of $totalSessions sessions completed ($hrs hrs studied)',
                  style: AppTypography.bodySecondary.copyWith(fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDayEmptyAgenda(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      child: GlassSurface(
        padding: const EdgeInsets.all(AppSpacing.standard),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.surface,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.border),
              ),
              child: Icon(
                CupertinoIcons.moon_stars,
                size: 20,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'No sessions on this day',
                    style: AppTypography.headline.copyWith(fontSize: 14),
                  ),
                  Text(
                    'Tap "+ Add session" above to plan study time.',
                    style: AppTypography.bodySecondary.copyWith(fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────── Month View ─────────────────────────────

class _MonthView extends StatelessWidget {
  final DateTime date;
  final AppState state;
  final ValueChanged<DateTime> onSelectDate;
  final ValueChanged<SessionOccurrence> onTapOccurrence;
  final VoidCallback onAddSession;

  const _MonthView({
    required this.date,
    required this.state,
    required this.onSelectDate,
    required this.onTapOccurrence,
    required this.onAddSession,
  });

  @override
  Widget build(BuildContext context) {
    final firstOfMonth = DateTime(date.year, date.month, 1);
    final lastOfMonth = DateTime(date.year, date.month + 1, 0);

    // Range including days outside month to fill grid
    final gridStart = DateTime(
      firstOfMonth.year,
      firstOfMonth.month,
      1 - (firstOfMonth.weekday - 1),
    );
    final gridEnd = DateTime(
      lastOfMonth.year,
      lastOfMonth.month,
      lastOfMonth.day + (7 - lastOfMonth.weekday),
    );

    final monthOccurrences = state.occurrencesForRange(gridStart, gridEnd);
    final selectedOccurrences = state.occurrencesForDay(date);

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        AppSpacing.xs,
        AppSpacing.standard,
        AppSpacing.xxl,
      ),
      children: [
        _buildMonthGrid(context, firstOfMonth, lastOfMonth, monthOccurrences),
        const SizedBox(height: AppSpacing.standard),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                '${_StudyCalendarScreenState._monthName(date.month)} ${date.day} Agenda',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.headline.copyWith(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ),
            CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: onAddSession,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(CupertinoIcons.plus, size: 14, color: AppColors.primary),
                  const SizedBox(width: 2),
                  Text(
                    'Add session',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        if (selectedOccurrences.isEmpty)
          _buildMonthEmptyAgenda()
        else
          for (final occ in selectedOccurrences)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: _SessionCard(
                occurrence: occ,
                knownSubjects: state.studySubjects,
                onTap: () => onTapOccurrence(occ),
              ),
            ),
      ],
    );
  }

  Widget _buildMonthGrid(
    BuildContext context,
    DateTime firstOfMonth,
    DateTime lastOfMonth,
    List<SessionOccurrence> monthOccurrences,
  ) {
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final now = DateTime.now();

    // 1st of month weekday (1=Mon ... 7=Sun)
    final leadingBlanks = firstOfMonth.weekday - 1;
    final totalDaysInMonth = lastOfMonth.day;
    final totalCells = ((leadingBlanks + totalDaysInMonth + 6) ~/ 7) * 7;

    return GlassSurface(
      borderRadius: BorderRadius.circular(AppRadius.card),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              for (final w in weekdays)
                Expanded(
                  child: Center(
                    child: Text(
                      w,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Container(height: 1, color: AppColors.divider),
          const SizedBox(height: AppSpacing.sm),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: totalCells,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
              childAspectRatio: 0.95,
            ),
            itemBuilder: (context, idx) {
              final dayOffset = idx - leadingBlanks;
              final cellDate = DateTime(
                firstOfMonth.year,
                firstOfMonth.month,
                1 + dayOffset,
              );
              final isCurrentMonth = cellDate.month == date.month;
              final isSelected = _StudyCalendarScreenState._isSameDay(
                cellDate,
                date,
              );
              final isToday = _StudyCalendarScreenState._isSameDay(
                cellDate,
                now,
              );

              final dayOccurrences = monthOccurrences
                  .where((o) => o.isSameDay(cellDate))
                  .toList();

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelectDate(cellDate),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? AppColors.primary
                        : isToday
                        ? AppColors.primary.withValues(alpha: 0.12)
                        : CupertinoColors.transparent,
                    borderRadius: BorderRadius.circular(AppRadius.input),
                    border: isToday && !isSelected
                        ? Border.all(
                            color: AppColors.primary.withValues(alpha: 0.4),
                          )
                        : null,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '${cellDate.day}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: isSelected || isToday
                              ? FontWeight.bold
                              : FontWeight.normal,
                          color: isSelected
                              ? CupertinoColors.white
                              : isCurrentMonth
                              ? (isToday
                                    ? AppColors.primary
                                    : AppColors.textPrimary)
                              : AppColors.textSecondary.withValues(alpha: 0.4),
                        ),
                      ),
                      const SizedBox(height: 3),
                      if (dayOccurrences.isNotEmpty)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (final occ in dayOccurrences.take(3)) ...[
                              Container(
                                width: 4.5,
                                height: 4.5,
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 0.8,
                                ),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? CupertinoColors.white
                                      : SubjectColor.forSubject(
                                          occ.subject,
                                          state.studySubjects,
                                        ).primary,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ],
                          ],
                        )
                      else
                        const SizedBox(height: 4.5),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildMonthEmptyAgenda() {
    return GlassSurface(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Center(
        child: Text(
          'No study sessions scheduled for this day.',
          style: AppTypography.bodySecondary,
        ),
      ),
    );
  }
}

// ───────────────────────────── Progress & Statistics View ─────────────────────────────

class _CalendarProgressView extends StatelessWidget {
  final AppState state;
  final DateTime date;

  const _CalendarProgressView({required this.state, required this.date});

  @override
  Widget build(BuildContext context) {
    // 30-day window
    final rangeStart = DateTime(
      date.year,
      date.month,
      date.day,
    ).subtract(const Duration(days: 30));
    final rangeEnd = DateTime(date.year, date.month, date.day, 23, 59, 59);

    final occurrences = state.occurrencesForRange(rangeStart, rangeEnd);
    final completed = occurrences.where((o) => o.isCompleted).toList();
    final skipped = occurrences.where((o) => o.isSkipped).toList();
    final missed = occurrences.where((o) => o.isMissed).toList();

    final totalMinutes = completed.fold<int>(
      0,
      (s, o) => s + o.durationMinutes,
    );
    final totalHours = (totalMinutes / 60).toStringAsFixed(1);
    final completionRate = occurrences.isNotEmpty
        ? (completed.length / occurrences.length)
        : 0.0;

    // Subject breakdown
    final subjectMinutes = <String, int>{};
    final subjectCompletedCount = <String, int>{};
    for (final occ in completed) {
      subjectMinutes[occ.subject] =
          (subjectMinutes[occ.subject] ?? 0) + occ.durationMinutes;
      subjectCompletedCount[occ.subject] =
          (subjectCompletedCount[occ.subject] ?? 0) + 1;
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        AppSpacing.xs,
        AppSpacing.standard,
        AppSpacing.xxl,
      ),
      children: [
        GlassSurface(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ProgressRing(
                    progress: completionRate,
                    size: 72,
                    color: AppColors.primary,
                    label: '${(completionRate * 100).round()}%',
                  ),
                  const SizedBox(width: AppSpacing.lg),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '30-Day Completion Rate',
                          style: AppTypography.headline.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${completed.length} completed • ${skipped.length} skipped • ${missed.length} missed',
                          style: AppTypography.bodySecondary.copyWith(
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(AppRadius.full),
                          ),
                          child: Text(
                            '$totalHours hours studied total',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
              Container(height: 1, color: AppColors.divider),
              const SizedBox(height: AppSpacing.md),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _statItem('Scheduled', '${occurrences.length}'),
                  _statItem(
                    'Completed',
                    '${completed.length}',
                    color: AppColors.primary,
                  ),
                  _statItem(
                    'Skipped',
                    '${skipped.length}',
                    color: AppColors.textSecondary,
                  ),
                  _statItem(
                    'Missed',
                    '${missed.length}',
                    color: AppColors.error,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        Text(
          'Subject-Wise Study Progress',
          style: AppTypography.headline.copyWith(
            fontWeight: FontWeight.bold,
            fontSize: 16,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        if (subjectMinutes.isEmpty)
          GlassSurface(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Center(
              child: Text(
                'Complete scheduled study sessions to track progress by subject.',
                style: AppTypography.bodySecondary,
                textAlign: TextAlign.center,
              ),
            ),
          )
        else
          for (final entry in subjectMinutes.entries) ...[
            Builder(
              builder: (context) {
                final subj = entry.key;
                final mins = entry.value;
                final count = subjectCompletedCount[subj] ?? 0;
                final color = SubjectColor.forSubject(
                  subj,
                  state.studySubjects,
                );
                final ratio = totalMinutes > 0 ? (mins / totalMinutes) : 0.0;

                return Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: GlassSurface(
                    padding: const EdgeInsets.all(AppSpacing.standard),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                color: color.primary,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Text(
                                subj,
                                style: AppTypography.headline.copyWith(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Text(
                              '${(mins / 60).toStringAsFixed(1)} hrs',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: color.primary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(AppRadius.full),
                          child: Container(
                            height: 6,
                            color: AppColors.border,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: FractionallySizedBox(
                                widthFactor: ratio.clamp(0.02, 1.0),
                                child: Container(color: color.primary),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '$count completed session${count == 1 ? '' : 's'} (${(ratio * 100).round()}% of total study time)',
                          style: AppTypography.caption.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
      ],
    );
  }

  Widget _statItem(String label, String value, {Color? color}) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: color ?? AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              maxLines: 1,
              style: AppTypography.caption.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Cards & Timeline Components ─────────────────────────────

class _SessionCard extends StatelessWidget {
  final SessionOccurrence occurrence;
  final List<String> knownSubjects;
  final VoidCallback onTap;

  const _SessionCard({
    required this.occurrence,
    required this.knownSubjects,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = SubjectColor.forSubject(occurrence.subject, knownSubjects);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: Border.all(color: color.border, width: 1.2),
          boxShadow: [
            BoxShadow(
              color: color.primary.withValues(alpha: 0.08),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.card - 1),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(height: 4, color: color.primary),
              Padding(
                padding: const EdgeInsets.all(AppSpacing.standard),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: color.fill,
                                borderRadius: BorderRadius.circular(
                                  AppRadius.full,
                                ),
                                border: Border.all(color: color.border),
                              ),
                              child: Text(
                                occurrence.subject,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: color.primary,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        _buildStatusBadge(occurrence.status),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      occurrence.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.headline.copyWith(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    if (occurrence.notes.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        occurrence.notes,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.bodySecondary.copyWith(
                          fontSize: 13,
                        ),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.md),
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Icon(
                                CupertinoIcons.clock,
                                size: 14,
                                color: AppColors.textSecondary,
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  '${occurrence.time} • ${occurrence.durationMinutes} min',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                              if (occurrence.session.repeat !=
                                  RepeatRule.none) ...[
                                const SizedBox(width: AppSpacing.sm),
                                Icon(
                                  CupertinoIcons.repeat,
                                  size: 13,
                                  color: AppColors.primary,
                                ),
                                const SizedBox(width: 2),
                                Flexible(
                                  child: Text(
                                    occurrence.session.repeat.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      color: AppColors.primary,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        const Icon(CupertinoIcons.ellipsis, size: 16),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusBadge(OccurrenceStatus status) {
    Color bg;
    Color text;
    String label;
    IconData icon;

    switch (status) {
      case OccurrenceStatus.completed:
        bg = AppColors.primary.withValues(alpha: 0.15);
        text = AppColors.primary;
        label = 'Completed';
        icon = CupertinoIcons.checkmark_circle_fill;
        break;
      case OccurrenceStatus.skipped:
        bg = AppColors.textSecondary.withValues(alpha: 0.15);
        text = AppColors.textSecondary;
        label = 'Skipped';
        icon = CupertinoIcons.arrow_right_circle_fill;
        break;
      case OccurrenceStatus.missed:
        bg = AppColors.error.withValues(alpha: 0.12);
        text = AppColors.error;
        label = 'Missed';
        icon = CupertinoIcons.exclamationmark_circle_fill;
        break;
      case OccurrenceStatus.inProgress:
        bg = const Color(0xFFF59E0B).withValues(alpha: 0.15);
        text = const Color(0xFFD97706);
        label = 'In Progress';
        icon = CupertinoIcons.play_circle_fill;
        break;
      case OccurrenceStatus.upcoming:
        bg = AppColors.border;
        text = AppColors.textSecondary;
        label = 'Upcoming';
        icon = CupertinoIcons.time;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.full),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: text),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: text,
            ),
          ),
        ],
      ),
    );
  }
}

class _TimelineSessionPill extends StatelessWidget {
  final SessionOccurrence occurrence;
  final List<String> knownSubjects;

  const _TimelineSessionPill({
    required this.occurrence,
    required this.knownSubjects,
  });

  @override
  Widget build(BuildContext context) {
    final color = SubjectColor.forSubject(occurrence.subject, knownSubjects);

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: color.fill,
        borderRadius: BorderRadius.circular(AppRadius.input),
        border: Border.all(color: color.border),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: color.primary,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  occurrence.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                Text(
                  '${occurrence.subject} • ${occurrence.durationMinutes} min',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (occurrence.isCompleted)
            Icon(
              CupertinoIcons.checkmark_circle_fill,
              size: 16,
              color: color.primary,
            ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Occurrence Action Sheet ─────────────────────────────

class _OccurrenceActionSheet extends StatefulWidget {
  final SessionOccurrence occurrence;

  const _OccurrenceActionSheet({required this.occurrence});

  @override
  State<_OccurrenceActionSheet> createState() => _OccurrenceActionSheetState();
}

class _OccurrenceActionSheetState extends State<_OccurrenceActionSheet> {
  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final occ = widget.occurrence;
    final color = SubjectColor.forSubject(occ.subject, state.studySubjects);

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
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: color.fill,
                  borderRadius: BorderRadius.circular(AppRadius.input),
                  border: Border.all(color: color.border),
                ),
                child: Icon(
                  CupertinoIcons.book_fill,
                  size: 22,
                  color: color.primary,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      occ.title,
                      style: AppTypography.title3.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      '${occ.subject} • ${occ.date} at ${occ.time}',
                      style: AppTypography.bodySecondary.copyWith(fontSize: 13),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (occ.notes.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.all(AppSpacing.standard),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.input),
                border: Border.all(color: AppColors.border),
              ),
              child: Text(
                occ.notes,
                style: AppTypography.body.copyWith(fontSize: 14),
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          Text(
            'Session Status',
            style: AppTypography.caption.copyWith(
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppSection(
            margin: EdgeInsets.zero,
            children: [
              AppRow(
                icon: CupertinoIcons.checkmark_circle_fill,
                iconColor: AppColors.primary,
                title: 'Mark as Completed',
                subtitle: occ.isCompleted
                    ? 'Currently marked completed'
                    : 'Counts toward study stats',
                trailing: occ.isCompleted
                    ? const Icon(CupertinoIcons.check_mark, size: 16)
                    : null,
                onTap: () {
                  state.setOccurrenceStatus(
                    occ.session.id,
                    occ.originalDate,
                    OccurrenceStatus.completed,
                  );
                  Navigator.of(context).pop();
                  AppToast.show(
                    context,
                    'Marked ${occ.subject} session completed!',
                  );
                },
              ),
              AppRow(
                icon: CupertinoIcons.arrow_right_circle_fill,
                iconColor: AppColors.textSecondary,
                title: 'Skip This Session',
                subtitle: occ.isSkipped
                    ? 'Currently skipped'
                    : 'Skip without counting as missed',
                trailing: occ.isSkipped
                    ? const Icon(CupertinoIcons.check_mark, size: 16)
                    : null,
                onTap: () {
                  state.setOccurrenceStatus(
                    occ.session.id,
                    occ.originalDate,
                    OccurrenceStatus.skipped,
                  );
                  Navigator.of(context).pop();
                  AppToast.show(context, 'Session skipped');
                },
              ),
              if (occ.isCompleted || occ.isSkipped)
                AppRow(
                  icon: CupertinoIcons.arrow_counterclockwise,
                  title: 'Reset Status',
                  subtitle: 'Return to upcoming/active state',
                  onTap: () {
                    final next = Map<String, SessionOverride>.from(
                      occ.session.overrides,
                    );
                    final existing = next[occ.originalDate];
                    if (existing != null) {
                      next[occ.originalDate] = SessionOverride(
                        status: null,
                        date: existing.date,
                        time: existing.time,
                        durationMinutes: existing.durationMinutes,
                        cancelled: existing.cancelled,
                      );
                    }
                    state.updateSession(occ.session.copyWith(overrides: next));
                    Navigator.of(context).pop();
                  },
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Text(
            'Actions',
            style: AppTypography.caption.copyWith(
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppSection(
            margin: EdgeInsets.zero,
            children: [
              AppRow(
                icon: CupertinoIcons.calendar_badge_plus,
                title: 'Reschedule Session',
                subtitle: 'Pick a new day or time for this occurrence',
                chevron: true,
                onTap: () => _showRescheduleDialog(context, state, occ),
              ),
              AppRow(
                icon: CupertinoIcons.slider_horizontal_3,
                title: 'Edit Full Series',
                subtitle: 'Change repeat rule, reminder, duration',
                chevron: true,
                onTap: () {
                  // This sheet is closing, so open the editor from the
                  // navigator's own context, which outlives it.
                  final nav = Navigator.of(context);
                  nav.pop();
                  showAppSheet<void>(
                    nav.context,
                    title: 'Edit Session Series',
                    builder: (_) =>
                        _SessionEditorSheet(editingSession: occ.session),
                  );
                },
              ),
              if (occ.session.repeat != RepeatRule.none)
                AppRow(
                  icon: CupertinoIcons.clear_circled,
                  iconColor: AppColors.error,
                  title: 'Delete This Occurrence Only',
                  onTap: () async {
                    final confirm = await showAppConfirm(
                      context,
                      title: 'Delete occurrence?',
                      message:
                          'This will cancel the session on ${occ.date} while keeping future recurring sessions.',
                      confirmLabel: 'Delete',
                      destructive: true,
                    );
                    if (confirm && context.mounted) {
                      state.cancelOccurrence(occ.session.id, occ.originalDate);
                      Navigator.of(context).pop();
                      AppToast.show(context, 'Occurrence deleted');
                    }
                  },
                ),
              AppRow(
                icon: CupertinoIcons.trash,
                iconColor: AppColors.error,
                title: 'Delete Entire Series',
                onTap: () async {
                  final confirm = await showAppConfirm(
                    context,
                    title: 'Delete study session?',
                    message: 'This will remove the session and all its scheduled recurrences.',
                    confirmLabel: 'Delete All',
                    destructive: true,
                  );
                  if (confirm && context.mounted) {
                    state.deleteSession(occ.session.id);
                    Navigator.of(context).pop();
                    AppToast.show(context, 'Study session deleted');
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _showRescheduleDialog(
    BuildContext context,
    AppState state,
    SessionOccurrence occ,
  ) {
    var newDate = DateTime.tryParse(occ.date) ?? DateTime.now();
    var timeParts = occ.time.split(':').map(int.parse).toList();
    var newHour = timeParts.isNotEmpty ? timeParts[0] : 10;
    var newMinute = timeParts.length > 1 ? timeParts[1] : 0;

    showCupertinoModalPopup<void>(
      context: context,
      builder: (modalCtx) => Container(
        height: 320,
        padding: const EdgeInsets.only(top: 6),
        margin: EdgeInsets.only(
          bottom: MediaQuery.of(modalCtx).viewInsets.bottom,
        ),
        color: AppColors.sheetFill,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.standard,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      onPressed: () => Navigator.of(modalCtx).pop(),
                      child: const Text('Cancel'),
                    ),
                    const Text(
                      'Reschedule',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      onPressed: () {
                        final dateStr =
                            '${newDate.year.toString().padLeft(4, '0')}-${newDate.month.toString().padLeft(2, '0')}-${newDate.day.toString().padLeft(2, '0')}';
                        final timeStr =
                            '${newHour.toString().padLeft(2, '0')}:${newMinute.toString().padLeft(2, '0')}';
                        state.rescheduleOccurrence(
                          occ.session.id,
                          occ.originalDate,
                          dateStr,
                          timeStr,
                        );
                        Navigator.of(modalCtx).pop();
                        Navigator.of(context).pop();
                        AppToast.show(
                          context,
                          'Rescheduled to $dateStr at $timeStr',
                        );
                      },
                      child: const Text(
                        'Done',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: CupertinoDatePicker(
                  mode: CupertinoDatePickerMode.dateAndTime,
                  initialDateTime: DateTime(
                    newDate.year,
                    newDate.month,
                    newDate.day,
                    newHour,
                    newMinute,
                  ),
                  use24hFormat: true,
                  onDateTimeChanged: (dt) {
                    newDate = dt;
                    newHour = dt.hour;
                    newMinute = dt.minute;
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────────────────────── Session Editor Sheet ─────────────────────────────

class _SessionEditorSheet extends StatefulWidget {
  final StudySession? editingSession;
  final DateTime? initialDate;
  final int? initialHour;

  const _SessionEditorSheet({
    this.editingSession,
    this.initialDate,
    this.initialHour,
  });

  @override
  State<_SessionEditorSheet> createState() => _SessionEditorSheetState();
}

class _SessionEditorSheetState extends State<_SessionEditorSheet> {
  late String _subject;
  late final TextEditingController _titleCtrl;
  late final TextEditingController _notesCtrl;
  late DateTime _startDate;
  late int _hour;
  late int _minute;
  late int _durationMinutes;
  late RepeatRule _repeat;
  late Set<int> _weekdays;
  DateTime? _untilDate;
  int? _reminderMinutes;

  @override
  void initState() {
    super.initState();
    final edit = widget.editingSession;
    if (edit != null) {
      _subject = edit.subject;
      _titleCtrl = TextEditingController(text: edit.title);
      _notesCtrl = TextEditingController(text: edit.notes);
      _startDate = DateTime.tryParse(edit.startDate) ?? DateTime.now();
      final timeParts = edit.startTime.split(':').map(int.parse).toList();
      _hour = timeParts.isNotEmpty ? timeParts[0] : 10;
      _minute = timeParts.length > 1 ? timeParts[1] : 0;
      _durationMinutes = edit.durationMinutes;
      _repeat = edit.repeat;
      _weekdays = Set.from(edit.weekdays);
      _untilDate = edit.untilDate != null
          ? DateTime.tryParse(edit.untilDate!)
          : null;
      _reminderMinutes = edit.reminderMinutes;
    } else {
      _titleCtrl = TextEditingController();
      _notesCtrl = TextEditingController();
      _startDate = widget.initialDate ?? DateTime.now();
      _hour = widget.initialHour ?? 10;
      _minute = 0;
      _durationMinutes = 60;
      _repeat = RepeatRule.none;
      _weekdays = {_startDate.weekday};
      _reminderMinutes = 15;
      _subject = '';
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_subject.isEmpty) {
      final subjects = AppScope.of(context).studySubjects;
      if (subjects.isNotEmpty) {
        _subject = subjects.first;
      }
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final subjects = state.studySubjects;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        AppSpacing.xs,
        AppSpacing.standard,
        AppSpacing.xl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Select Subject',
            style: AppTypography.headline.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final subj in subjects) ...[
                Builder(
                  builder: (context) {
                    final isSel = _subject == subj;
                    final color = SubjectColor.forSubject(subj, subjects);
                    return GestureDetector(
                      onTap: () => setState(() => _subject = subj),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: isSel ? color.primary : color.fill,
                          borderRadius: BorderRadius.circular(AppRadius.full),
                          border: Border.all(color: color.border),
                        ),
                        child: Text(
                          subj,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: isSel
                                ? FontWeight.bold
                                : FontWeight.w500,
                            color: isSel
                                ? CupertinoColors.white
                                : color.primary,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
              GestureDetector(
                onTap: () async {
                  final added = await promptAddSubject(context);
                  if (added != null && mounted) {
                    setState(() => _subject = added);
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(AppRadius.full),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        CupertinoIcons.plus,
                        size: 13,
                        color: AppColors.textSecondary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'New subject',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          AppTextField(
            label: 'Session Topic (optional)',
            placeholder: 'e.g. Chapter 4 Thermodynamics',
            controller: _titleCtrl,
          ),
          const SizedBox(height: AppSpacing.md),
          AppTextField(
            label: 'Study Notes / Goals (optional)',
            placeholder: 'e.g. Solve 10 problems and review summary',
            controller: _notesCtrl,
            maxLines: 2,
          ),
          const SizedBox(height: AppSpacing.lg),
          Text(
            'Date & Time',
            style: AppTypography.headline.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppSection(
            margin: EdgeInsets.zero,
            children: [
              AppRow(
                icon: CupertinoIcons.calendar,
                title: 'Start Date',
                value:
                    '${_StudyCalendarScreenState._monthName(_startDate.month)} ${_startDate.day}, ${_startDate.year}',
                chevron: true,
                onTap: () => _pickDate(context),
              ),
              AppRow(
                icon: CupertinoIcons.clock,
                title: 'Start Time',
                value:
                    '${_hour.toString().padLeft(2, '0')}:${_minute.toString().padLeft(2, '0')}',
                chevron: true,
                onTap: () => _pickTime(context),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Text(
            'Duration',
            style: AppTypography.headline.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final d in [25, 45, 60, 90, 120]) ...[
                GestureDetector(
                  onTap: () => setState(() => _durationMinutes = d),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: _durationMinutes == d
                          ? AppColors.primary
                          : AppColors.surface,
                      borderRadius: BorderRadius.circular(AppRadius.full),
                      border: Border.all(
                        color: _durationMinutes == d
                            ? AppColors.primary
                            : AppColors.border,
                      ),
                    ),
                    child: Text(
                      d == 25 ? '25 min (Pomodoro)' : '$d min',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: _durationMinutes == d
                            ? FontWeight.bold
                            : FontWeight.w500,
                        color: _durationMinutes == d
                            ? CupertinoColors.white
                            : AppColors.textPrimary,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Text(
            'Repeat Schedule',
            style: AppTypography.headline.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppSection(
            margin: EdgeInsets.zero,
            children: [
              AppRow(
                icon: CupertinoIcons.repeat,
                title: 'Repeats',
                value:
                    _repeat.name[0].toUpperCase() + _repeat.name.substring(1),
                chevron: true,
                onTap: () => _pickRepeat(context),
              ),
              if (_repeat == RepeatRule.weekly)
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.standard),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'On days',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          for (var i = 1; i <= 7; i++) ...[_weekdayToggle(i)],
                        ],
                      ),
                    ],
                  ),
                ),
              if (_repeat != RepeatRule.none)
                AppRow(
                  icon: CupertinoIcons.calendar_today,
                  title: 'Repeat Until',
                  value: _untilDate == null
                      ? 'Forever'
                      : '${_StudyCalendarScreenState._monthName(_untilDate!.month)} ${_untilDate!.day}, ${_untilDate!.year}',
                  chevron: true,
                  onTap: () => _pickUntilDate(context),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Text(
            'Reminders & Notifications',
            style: AppTypography.headline.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppSection(
            margin: EdgeInsets.zero,
            children: [
              AppRow(
                icon: CupertinoIcons.bell_fill,
                title: 'Notification Reminder',
                value: _formatReminderLabel(_reminderMinutes),
                chevron: true,
                onTap: () => _pickReminder(context),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
          AppButton(
            label: widget.editingSession != null
                ? 'Save Changes'
                : 'Schedule Session',
            onPressed: _save,
          ),
        ],
      ),
    );
  }

  Widget _weekdayToggle(int day) {
    const labels = ['', 'M', 'T', 'W', 'T', 'F', 'S', 'S'];
    final sel = _weekdays.contains(day);

    return GestureDetector(
      onTap: () {
        setState(() {
          if (sel) {
            if (_weekdays.length > 1) _weekdays.remove(day);
          } else {
            _weekdays.add(day);
          }
        });
      },
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: sel ? AppColors.primary : AppColors.surface,
          shape: BoxShape.circle,
          border: Border.all(color: sel ? AppColors.primary : AppColors.border),
        ),
        child: Center(
          child: Text(
            labels[day],
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: sel ? CupertinoColors.white : AppColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }

  String _formatReminderLabel(int? mins) {
    if (mins == null) return 'None';
    if (mins == 0) return 'At start time';
    if (mins < 60) return '$mins minutes before';
    return '${mins ~/ 60} hour${mins >= 120 ? 's' : ''} before';
  }

  void _pickDate(BuildContext context) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (_) => Container(
        height: 280,
        color: AppColors.sheetFill,
        child: SafeArea(
          top: false,
          child: CupertinoDatePicker(
            mode: CupertinoDatePickerMode.date,
            initialDateTime: _startDate,
            onDateTimeChanged: (d) => setState(() => _startDate = d),
          ),
        ),
      ),
    );
  }

  void _pickTime(BuildContext context) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (_) => Container(
        height: 280,
        color: AppColors.sheetFill,
        child: SafeArea(
          top: false,
          child: CupertinoDatePicker(
            mode: CupertinoDatePickerMode.time,
            use24hFormat: true,
            initialDateTime: DateTime(2026, 1, 1, _hour, _minute),
            onDateTimeChanged: (t) => setState(() {
              _hour = t.hour;
              _minute = t.minute;
            }),
          ),
        ),
      ),
    );
  }

  void _pickUntilDate(BuildContext context) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (_) => Container(
        height: 300,
        color: AppColors.sheetFill,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.sm),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      onPressed: () {
                        setState(() => _untilDate = null);
                        Navigator.of(context).pop();
                      },
                      child: const Text('Clear (Forever)'),
                    ),
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text(
                        'Done',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: CupertinoDatePicker(
                  mode: CupertinoDatePickerMode.date,
                  initialDateTime:
                      _untilDate ?? _startDate.add(const Duration(days: 90)),
                  minimumDate: _startDate,
                  onDateTimeChanged: (d) => setState(() => _untilDate = d),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _pickRepeat(BuildContext context) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (_) => CupertinoActionSheet(
        title: const Text('Repeat Frequency'),
        actions: [
          for (final r in RepeatRule.values)
            CupertinoActionSheetAction(
              onPressed: () {
                setState(() => _repeat = r);
                Navigator.of(context).pop();
              },
              child: Text(r.name[0].toUpperCase() + r.name.substring(1)),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ),
    );
  }

  void _pickReminder(BuildContext context) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (_) => CupertinoActionSheet(
        title: const Text('Set Reminder Lead'),
        actions: [
          for (final (mins, label) in const [
            (null, 'No reminder'),
            (0, 'At session start time'),
            (5, '5 minutes before'),
            (10, '10 minutes before'),
            (15, '15 minutes before'),
            (30, '30 minutes before'),
            (60, '1 hour before'),
          ])
            CupertinoActionSheetAction(
              onPressed: () {
                setState(() => _reminderMinutes = mins);
                Navigator.of(context).pop();
              },
              child: Text(label),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ),
    );
  }

  void _save() {
    if (_subject.trim().isEmpty) {
      AppToast.show(context, 'Please select a subject first.');
      return;
    }

    final state = AppScope.read(context);
    final dateStr =
        '${_startDate.year.toString().padLeft(4, '0')}-${_startDate.month.toString().padLeft(2, '0')}-${_startDate.day.toString().padLeft(2, '0')}';
    final timeStr =
        '${_hour.toString().padLeft(2, '0')}:${_minute.toString().padLeft(2, '0')}';
    final untilStr = _untilDate != null
        ? '${_untilDate!.year.toString().padLeft(4, '0')}-${_untilDate!.month.toString().padLeft(2, '0')}-${_untilDate!.day.toString().padLeft(2, '0')}'
        : null;

    final edit = widget.editingSession;
    if (edit != null) {
      final updated = edit.copyWith(
        subject: _subject,
        title: _titleCtrl.text.trim(),
        notes: _notesCtrl.text.trim(),
        startDate: dateStr,
        startTime: timeStr,
        durationMinutes: _durationMinutes,
        repeat: _repeat,
        weekdays: _weekdays.toList()..sort(),
        untilDate: untilStr,
        clearUntilDate: untilStr == null,
        reminderMinutes: _reminderMinutes,
        clearReminder: _reminderMinutes == null,
      );
      state.updateSession(updated);
      Navigator.of(context).pop();
      AppToast.show(context, 'Study session updated');
    } else {
      final newSession = StudySession(
        id: state.newId('sch_'),
        subject: _subject,
        title: _titleCtrl.text.trim(),
        notes: _notesCtrl.text.trim(),
        startDate: dateStr,
        startTime: timeStr,
        durationMinutes: _durationMinutes,
        repeat: _repeat,
        weekdays: _weekdays.toList()..sort(),
        untilDate: untilStr,
        reminderMinutes: _reminderMinutes,
        createdAt: DateTime.now(),
      );
      state.addSession(newSession);
      Navigator.of(context).pop();
      AppToast.show(context, 'Scheduled $_subject session!');
    }
  }
}
