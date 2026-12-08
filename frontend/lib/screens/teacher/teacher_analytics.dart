import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../core/navigation/tab_nav.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/glass.dart';
import '../../core/widgets/ios_widgets.dart';
import '../../core/widgets/topic_icon.dart';
import '../../models/models.dart';
import 'teacher_lessons.dart' show CreateLessonPlanScreen;

/// Mastery below this percentage flags a topic as weak.
const int kWeakTopicPercent = 60;

/// Papers at or above this percentage count as passes.
const int kPassPercent = 50;

class TopicStat {
  final String topic;
  final int correct;
  final int attempts;

  const TopicStat(this.topic, this.correct, this.attempts);

  int get percent => attempts == 0 ? 0 : (correct * 100 / attempts).round();
  bool get weak => percent < kWeakTopicPercent;
}

class StudentStat {
  final String name;
  final double average;
  final int papers;

  const StudentStat(this.name, this.average, this.papers);

  int get percent => average.round();
}

/// Everything the Reports screen shows, computed from exams and submissions.
class ReportData {
  final int papers;
  final int examCount;
  final int average;
  final int passRate;

  /// Counts for 0–39, 40–59, 60–79 and 80–100.
  final List<int> buckets;
  final List<TopicStat> topics; // weakest first
  final List<StudentStat> students; // best first

  const ReportData({
    required this.papers,
    required this.examCount,
    required this.average,
    required this.passRate,
    required this.buckets,
    required this.topics,
    required this.students,
  });

  bool get isEmpty => papers == 0;

  StudentStat? get top => students.isEmpty ? null : students.first;

  factory ReportData.compute(Iterable<Exam> exams) {
    var papers = 0;
    var examCount = 0;
    var percentSum = 0.0;
    var passed = 0;
    final buckets = [0, 0, 0, 0];
    final right = <String, int>{};
    final total = <String, int>{};
    final sums = <String, double>{};
    final counts = <String, int>{};

    for (final e in exams) {
      if (e.submissions.isEmpty) continue;
      examCount++;
      final marks = e.totalMarks;
      for (final s in e.submissions) {
        final score = s.score(e.questions);
        final pct = marks == 0 ? 0.0 : score * 100 / marks;
        papers++;
        percentSum += pct;
        if (score * 100 >= kPassPercent * marks) passed++;
        final b = score * 100 < 40 * marks
            ? 0
            : score * 100 < 60 * marks
            ? 1
            : score * 100 < 80 * marks
            ? 2
            : 3;
        buckets[b]++;
        sums[s.studentName] = (sums[s.studentName] ?? 0) + pct;
        counts[s.studentName] = (counts[s.studentName] ?? 0) + 1;
        for (var i = 0; i < e.questions.length; i++) {
          final t = e.questions[i].topic;
          total[t] = (total[t] ?? 0) + 1;
          if (s.isCorrect(i, e.questions[i])) right[t] = (right[t] ?? 0) + 1;
        }
      }
    }

    final topics =
        [for (final t in total.keys) TopicStat(t, right[t] ?? 0, total[t]!)]
          ..sort((a, b) {
            final c = a.percent.compareTo(b.percent);
            return c != 0 ? c : a.topic.compareTo(b.topic);
          });

    final students =
        [
          for (final n in sums.keys)
            StudentStat(n, sums[n]! / counts[n]!, counts[n]!),
        ]..sort((a, b) {
          final c = b.average.compareTo(a.average);
          return c != 0 ? c : a.name.compareTo(b.name);
        });

    return ReportData(
      papers: papers,
      examCount: examCount,
      average: papers == 0 ? 0 : (percentSum / papers).round(),
      passRate: papers == 0 ? 0 : (passed * 100 / papers).round(),
      buckets: buckets,
      topics: topics,
      students: students,
    );
  }
}

class TeacherAnalyticsReportsScreen extends StatefulWidget {
  const TeacherAnalyticsReportsScreen({super.key});

  @override
  State<TeacherAnalyticsReportsScreen> createState() =>
      _TeacherAnalyticsReportsScreenState();
}

class _TeacherAnalyticsReportsScreenState
    extends State<TeacherAnalyticsReportsScreen> {
  String? _classId;
  String? _examId;

  static const _bucketLabels = ['0–39', '40–59', '60–79', '80–100'];

  String _classLabel(ClassRoom c) => '${c.name} · ${c.section}';

  List<Exam> _examsInClass(AppState state) => [
    for (final e in state.exams)
      if (e.submissions.isNotEmpty &&
          (_classId == null || e.classId == _classId))
        e,
  ];

  List<Exam> _scope(AppState state) {
    final inClass = _examsInClass(state);
    if (_examId == null) return inClass;
    return [
      for (final e in inClass)
        if (e.id == _examId) e,
    ];
  }

  String _scopeLabel(AppState state) {
    final cls = state.classById(_classId);
    final exam = state.examById(_examId);
    return '${cls == null ? 'All classes' : _classLabel(cls)} · '
        '${exam == null ? 'All exams' : exam.title}';
  }

  String? _remedialClassId(List<Exam> scope) {
    if (_classId != null) return _classId;
    final ids = {for (final e in scope) e.classId};
    return ids.length == 1 ? ids.first : null;
  }

  String _reportText(AppState state, ReportData d, List<Exam> scope) {
    final b = StringBuffer()
      ..writeln('StudyBuddy report')
      ..writeln('Scope: ${_scopeLabel(state)}')
      ..writeln()
      ..writeln('Class average: ${d.average}%')
      ..writeln('Pass rate ($kPassPercent%+): ${d.passRate}%')
      ..writeln(
        'Papers graded: ${d.papers} across ${d.examCount} '
        '${d.examCount == 1 ? 'exam' : 'exams'}',
      );
    final top = d.top;
    if (top != null) b.writeln('Top performer: ${top.name} (${top.percent}%)');
    b
      ..writeln()
      ..writeln('Score distribution');
    for (var i = 0; i < 4; i++) {
      b.writeln('${_bucketLabels[i]}%: ${d.buckets[i]}');
    }
    b
      ..writeln()
      ..writeln('Topic mastery');
    for (final t in d.topics) {
      b.writeln(
        '${t.topic}: ${t.percent}% (${t.correct}/${t.attempts})'
        '${t.weak ? ' - weak' : ''}',
      );
    }
    final low = d.students.where((s) => s.percent < kWeakTopicPercent).toList()
      ..sort((a, b) => a.average.compareTo(b.average));
    b
      ..writeln()
      ..writeln('Needs attention');
    if (low.isEmpty) {
      b.writeln('Nobody is below $kWeakTopicPercent%.');
    } else {
      for (final s in low.take(5)) {
        b.writeln('${s.name}: ${s.percent}%');
      }
    }
    return b.toString().trimRight();
  }

  Future<void> _export(AppState state, ReportData d, List<Exam> scope) async {
    await Clipboard.setData(ClipboardData(text: _reportText(state, d, scope)));
    if (mounted) AppToast.show(context, 'Report copied to clipboard');
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final scope = _scope(state);
    final data = ReportData.compute(scope);
    final examChoices = _examsInClass(state);
    final anyGraded = state.exams.any((e) => e.submissions.isNotEmpty);

    // Which class does each student belong to (matched by name).
    final classOf = <String, String>{};
    for (final c in state.classes) {
      for (final s in c.students) {
        classOf.putIfAbsent(s.name, () => _classLabel(c));
      }
    }

    return AppPage(
      title: 'Reports',
      showBackButton: false,
      trailing: AppNavIconButton(
        icon: CupertinoIcons.share,
        semanticLabel: 'Copy report to clipboard',
        onPressed: data.isEmpty ? null : () => _export(state, data, scope),
      ),
      children: [
        if (anyGraded) ...[
          _FilterRow(
            label: 'Class',
            labels: [
              'All classes',
              for (final c in state.classes) _classLabel(c),
            ],
            selected: _classId == null
                ? 0
                : state.classes.indexWhere((c) => c.id == _classId) + 1,
            onSelect: (i) => setState(() {
              _classId = i == 0 ? null : state.classes[i - 1].id;
              _examId = null;
            }),
          ),
          const SizedBox(height: AppSpacing.md),
          _FilterRow(
            label: 'Exam',
            labels: ['All exams', for (final e in examChoices) e.title],
            selected: _examId == null
                ? 0
                : examChoices.indexWhere((e) => e.id == _examId) + 1,
            onSelect: (i) =>
                setState(() => _examId = i == 0 ? null : examChoices[i - 1].id),
          ),
          const SizedBox(height: AppSpacing.xl),
        ],
        if (data.isEmpty)
          AppEmptyState(
            icon: CupertinoIcons.chart_bar_alt_fill,
            title: anyGraded ? 'No graded papers here' : 'No graded exams yet',
            message: anyGraded
                ? 'This class has no scanned papers yet. Try another class or scan papers from the Exams tab.'
                : 'Once you scan and grade an exam, class averages, topic mastery and weak spots show up here.',
            actionLabel: 'Go to Exams',
            onAction: () => TabNav.of(context).goTo(3),
          )
        else ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _StatTile(
                  icon: CupertinoIcons.chart_bar_fill,
                  value: '${data.average}%',
                  label: 'Class average',
                  detail: 'across ${data.papers} papers',
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: _StatTile(
                  icon: CupertinoIcons.checkmark_seal_fill,
                  value: '${data.passRate}%',
                  label: 'Pass rate',
                  detail: 'scored $kPassPercent% or more',
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _StatTile(
                  icon: CupertinoIcons.doc_checkmark_fill,
                  value: '${data.papers}',
                  label: 'Papers graded',
                  detail:
                      'in ${data.examCount} ${data.examCount == 1 ? 'exam' : 'exams'}',
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: _StatTile(
                  icon: CupertinoIcons.star_fill,
                  value: '${data.top?.percent ?? 0}%',
                  label: 'Top performer',
                  detail: data.top?.name ?? '—',
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
          const AppSectionTitle('Score distribution'),
          _DistributionCard(counts: data.buckets, labels: _bucketLabels),
          const SizedBox(height: AppSpacing.xl),
          const AppSectionTitle('Topic mastery'),
          for (final t in data.topics)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: _TopicCard(
                stat: t,
                onRemedial: () => pushPage(
                  context,
                  CreateLessonPlanScreen(
                    initialTopic: t.topic,
                    classId: _remedialClassId(scope),
                  ),
                ),
              ),
            ),
          const SizedBox(height: AppSpacing.md),
          AppSection(
            header: 'Leaderboard',
            children: [
              for (var i = 0; i < data.students.length && i < 5; i++)
                _studentRow(data.students[i], i + 1, classOf),
            ],
          ),
          Builder(
            builder: (context) {
              final low =
                  data.students
                      .where((s) => s.percent < kWeakTopicPercent)
                      .toList()
                    ..sort((a, b) => a.average.compareTo(b.average));
              if (low.isEmpty) {
                return AppSection(
                  header: 'Needs attention',
                  footer: 'Nobody is below $kWeakTopicPercent% in this view.',
                  children: const [
                    AppRow(
                      icon: CupertinoIcons.checkmark_circle,
                      title: 'Everyone is on track',
                    ),
                  ],
                );
              }
              return AppSection(
                header: 'Needs attention',
                footer: 'Students averaging below $kWeakTopicPercent%.',
                children: [
                  for (final s in low.take(5))
                    _studentRow(s, null, classOf, danger: true),
                ],
              );
            },
          ),
          Text(
            'Computed on this device from ${data.papers} graded '
            '${data.papers == 1 ? 'paper' : 'papers'}.',
            style: AppTypography.caption,
          ),
        ],
      ],
    );
  }

  Widget _studentRow(
    StudentStat s,
    int? rank,
    Map<String, String> classOf, {
    bool danger = false,
  }) {
    final cls = classOf[s.name];
    return AppRow(
      leading: rank == null
          ? AppAvatar(_initials(s.name), size: 32, color: AppColors.error)
          : Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: rank == 1
                    ? AppColors.primaryLight
                    : AppColors.surfaceContainerLow,
                shape: BoxShape.circle,
              ),
              child: Text(
                '$rank',
                style: AppTypography.headline.copyWith(
                  fontSize: 14,
                  color: rank == 1
                      ? AppColors.primaryDark
                      : AppColors.textSecondary,
                ),
              ),
            ),
      title: s.name,
      subtitle: [
        ?cls,
        '${s.papers} ${s.papers == 1 ? 'paper' : 'papers'}',
      ].join(' · '),
      subtitleLines: 1,
      value: '${s.percent}%',
    );
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
    if (parts.isEmpty) return '?';
    final l = parts.toList();
    if (l.length == 1) return l.first[0].toUpperCase();
    return (l.first[0] + l.last[0]).toUpperCase();
  }
}

class _FilterRow extends StatelessWidget {
  final String label;
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelect;

  const _FilterRow({
    required this.label,
    required this.labels,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            label.toUpperCase(),
            style: AppTypography.caption.copyWith(
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < labels.length; i++) ...[
                if (i > 0) const SizedBox(width: AppSpacing.sm),
                AppChip(
                  label: labels[i],
                  selected: selected == i,
                  onTap: () => onSelect(i),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  final IconData icon;
  final String value;
  final String label;
  final String detail;

  const _StatTile({
    required this.icon,
    required this.value,
    required this.label,
    required this.detail,
  });

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: AppColors.primary),
          const SizedBox(height: AppSpacing.sm),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: AppTypography.title1),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.bodySecondary.copyWith(
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
          Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.caption,
          ),
        ],
      ),
    );
  }
}

class _DistributionCard extends StatelessWidget {
  final List<int> counts;
  final List<String> labels;

  static const _colors = [
    AppColors.error,
    AppColors.warning,
    AppColors.accentGreen,
    AppColors.primary,
  ];

  const _DistributionCard({required this.counts, required this.labels});

  @override
  Widget build(BuildContext context) {
    final maxCount = counts.fold<int>(1, (m, c) => c > m ? c : m);
    const chartHeight = 110.0;
    return GlassSurface(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < counts.length; i++)
            Expanded(
              child: Semantics(
                label: '${labels[i]} percent: ${counts[i]} students',
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${counts[i]}', style: AppTypography.headline),
                    const SizedBox(height: 4),
                    SizedBox(
                      height: chartHeight,
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          width: 36,
                          height: counts[i] == 0
                              ? 3
                              : 6 + (chartHeight - 6) * counts[i] / maxCount,
                          decoration: BoxDecoration(
                            color: counts[i] == 0
                                ? AppColors.surfaceContainer
                                : _colors[i],
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(labels[i], maxLines: 1, style: AppTypography.caption),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TopicCard extends StatelessWidget {
  final TopicStat stat;
  final VoidCallback onRemedial;

  const _TopicCard({required this.stat, required this.onRemedial});

  @override
  Widget build(BuildContext context) {
    final color = stat.weak
        ? AppColors.error
        : stat.percent < 75
        ? AppColors.warning
        : AppColors.primary;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.standard),
      decoration: BoxDecoration(
        color: AppColors.glass,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(
          color: stat.weak
              ? AppColors.error.withValues(alpha: 0.35)
              : AppColors.glassEdge,
          width: 0.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              TopicIcon(stat.topic),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  stat.topic,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.headline,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                '${stat.percent}%',
                style: AppTypography.headline.copyWith(color: color),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          AppProgressBar(value: stat.percent / 100, color: color),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${stat.correct} of ${stat.attempts} answers correct',
                  style: AppTypography.caption,
                ),
              ),
              if (stat.weak) const AppPill('Weak topic', tone: AppTone.danger),
            ],
          ),
          if (stat.weak) ...[
            const SizedBox(height: AppSpacing.md),
            AppButton(
              label: 'Create remedial lesson',
              icon: CupertinoIcons.book,
              style: AppButtonStyle.tinted,
              height: 44,
              onPressed: onRemedial,
            ),
          ],
        ],
      ),
    );
  }
}
