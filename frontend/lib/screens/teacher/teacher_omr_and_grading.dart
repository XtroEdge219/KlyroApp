import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:studybuddy/core/services/exam_sets.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/core/widgets/glass.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';
import 'package:studybuddy/models/models.dart';

// ───────────────────────────── Shared helpers ─────────────────────────────

String _classLabel(ClassRoom? c) =>
    c == null ? 'No class assigned' : '${c.name} · ${c.section}';

String _initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
  if (parts.isEmpty) return '?';
  final list = parts.toList();
  if (list.length == 1) return list.first[0].toUpperCase();
  return (list.first[0] + list.last[0]).toUpperCase();
}

AppPill _statusPill(ExamStatus s) => switch (s) {
  ExamStatus.draft => const AppPill('Draft'),
  ExamStatus.ready => const AppPill('Ready to print', tone: AppTone.info),
  ExamStatus.grading => const AppPill('Grading', tone: AppTone.warning),
  ExamStatus.published => const AppPill(
    'Published',
    tone: AppTone.success,
    icon: CupertinoIcons.checkmark_alt,
  ),
};

int _percentOf(int score, int total) =>
    total == 0 ? 0 : (score * 100 / total).round();

AppTone _bandTone(int percent) => percent >= 75
    ? AppTone.success
    : percent >= 50
    ? AppTone.warning
    : AppTone.danger;

Widget _emptyExam() => const AppPage(
  title: 'Sets & OMR',
  children: [
    AppEmptyState(
      icon: CupertinoIcons.doc_text_search,
      title: 'Exam not found',
      message: 'This exam may have been deleted. Go back and pick another.',
    ),
  ],
);

// ───────────────────────────── Sets & OMR studio ─────────────────────────────

class ExamBrandingSetsStudioScreen extends StatefulWidget {
  final String examId;
  const ExamBrandingSetsStudioScreen({super.key, required this.examId});

  @override
  State<ExamBrandingSetsStudioScreen> createState() =>
      _ExamBrandingSetsStudioScreenState();
}

class _ExamBrandingSetsStudioScreenState
    extends State<ExamBrandingSetsStudioScreen> {
  int _set = 0;
  bool _keyOpen = false;

  Future<void> _editBranding(Exam exam) async {
    final result = await showAppSheet<({String school, int minutes})>(
      context,
      title: 'Branding',
      doneLabel: 'Cancel',
      builder: (_) => _BrandingSheet(exam: exam),
    );
    if (result == null || !mounted) return;
    final state = AppScope.read(context);
    final latest = state.examById(exam.id);
    if (latest == null) return;
    state.updateExam(
      latest.copyWith(
        schoolName: result.school,
        durationMinutes: result.minutes,
      ),
    );
    AppToast.show(context, 'Branding updated');
  }

  Future<void> _print(Exam exam) async {
    final state = AppScope.read(context);
    final roster = state.classById(exam.classId)?.students.length ?? 0;
    final job = await showAppSheet<_PrintJob>(
      context,
      title: 'Print papers & OMR',
      doneLabel: 'Cancel',
      builder: (_) => _PrintSheet(
        students: roster > 0 ? roster : 30,
        fromRoster: roster > 0,
      ),
    );
    if (job == null || !mounted) return;
    final latest = state.examById(exam.id) ?? exam;
    final promote = latest.status == ExamStatus.draft;
    if (promote) state.updateExam(latest.copyWith(status: ExamStatus.ready));
    final perSet = (job.students / job.sets.length).ceil();
    final sets = job.sets.map((i) => ExamSets.setLetter(i)).join(', ');
    await showAppAlert(
      context,
      title: 'Print job prepared',
      message:
          '${job.students} students across ${job.sets.length} '
          '${job.sets.length == 1 ? 'set' : 'sets'} ($sets, about $perSet '
          'copies each)${job.includeKey ? ' plus an answer key' : ''}.\n\n'
          "Printing isn't connected in this demo build, so nothing was sent "
          'to a printer.',
    );
    if (!mounted) return;
    if (promote) AppToast.show(context, 'Exam marked as ready');
  }

  Future<void> _gradeScans(Exam exam) async {
    // There is no camera pipeline, so on a real account a "scan" would only
    // invent marks for real students. Say so instead of faking it.
    if (AppScope.read(context).isRemote) {
      await showAppAlert(
        context,
        title: 'Paper scanning is not available yet',
        message:
            'Marks for scanned answer sheets cannot be read automatically. '
            'Assign this exam online and it grades itself as students '
            'submit, or enter marks by hand from Results & grading.',
      );
      return;
    }
    if (exam.submissions.isNotEmpty) {
      final n = exam.submissions.length;
      final choice = await showAppActionSheet(
        context,
        title: '$n papers already scanned',
        message: 'Keep the existing results or scan the papers again?',
        actions: const ['Open grading', 'Rescan papers'],
        destructive: const {1},
      );
      if (!mounted || choice == null) return;
      if (choice == 0) {
        pushPage(context, ExamSubmissionsAiGradingScreen(examId: exam.id));
        return;
      }
    }
    pushPage(context, ScanPapersScreen(examId: exam.id));
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final exam = state.examById(widget.examId);
    if (exam == null) return _emptyExam();
    final layout = ExamSets.layout(exam, _set);
    final cls = state.classById(exam.classId);
    final wide = MediaQuery.of(context).size.width >= 380;

    final printBtn = AppButton(
      label: 'Print papers & OMR',
      icon: wide ? null : CupertinoIcons.printer,
      onPressed: () => _print(exam),
    );
    final gradeBtn = AppButton(
      label: 'Scan preview',
      style: AppButtonStyle.outline,
      height: wide ? 50 : 44,
      onPressed: () => _gradeScans(exam),
    );

    return AppPage(
      title: 'Sets & OMR',
      bottom: wide
          ? Row(
              children: [
                Expanded(flex: 5, child: printBtn),
                const SizedBox(width: AppSpacing.sm),
                Expanded(flex: 4, child: gradeBtn),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                printBtn,
                const SizedBox(height: AppSpacing.sm),
                gradeBtn,
              ],
            ),
      children: [
        _SummaryCard(exam: exam, classLabel: _classLabel(cls)),
        const SizedBox(height: AppSpacing.standard),
        AppSection(
          header: 'Branding',
          footer: 'Printed in the header of every paper.',
          children: [
            AppRow(
              icon: CupertinoIcons.building_2_fill,
              title: exam.schoolName,
              subtitle: '${exam.durationMinutes} minutes',
              chevron: true,
              onTap: () => _editBranding(exam),
            ),
          ],
        ),
        AppSegmented<int>(
          options: const {0: 'Set A', 1: 'Set B', 2: 'Set C'},
          value: _set,
          onChanged: (v) => setState(() => _set = v),
        ),
        const SizedBox(height: AppSpacing.sm),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            _set == 0
                ? 'Set A keeps the original question and option order.'
                : 'Set ${layout.letter} has its own question and option order '
                      'so neighbours cannot copy.',
            style: AppTypography.caption,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        _PaperPreview(exam: exam, layout: layout),
        const SizedBox(height: AppSpacing.xl),
        AppSection(
          children: [
            AppRow(
              icon: CupertinoIcons.checkmark_seal_fill,
              title: 'Answer key',
              subtitle: 'Set ${layout.letter} · ${layout.length} answers',
              trailing: Icon(
                _keyOpen
                    ? CupertinoIcons.chevron_up
                    : CupertinoIcons.chevron_down,
                size: 14,
                color: AppColors.textMuted,
              ),
              onTap: () => setState(() => _keyOpen = !_keyOpen),
            ),
            if (_keyOpen)
              Container(
                key: const ValueKey('answer-key-body'),
                width: double.infinity,
                color: AppColors.glass,
                padding: const EdgeInsets.all(AppSpacing.standard),
                child: Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    for (var i = 0; i < layout.length; i++)
                      Container(
                        key: ValueKey('key-${i + 1}'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.softMint,
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                          border: Border.all(
                            color: AppColors.citationBorder,
                            width: 0.5,
                          ),
                        ),
                        child: Text(
                          '${i + 1}  ${layout.answerKey[i]}',
                          style: AppTypography.caption.copyWith(
                            color: AppColors.primaryDark,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
        AppSectionTitle('Question paper'),
        _QuestionPaperList(layout: layout),
        const SizedBox(height: AppSpacing.sm),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final Exam exam;
  final String classLabel;
  const _SummaryCard({required this.exam, required this.classLabel});

  @override
  Widget build(BuildContext context) {
    Widget stat(String value, String label) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(
          vertical: AppSpacing.md,
          horizontal: AppSpacing.md,
        ),
        decoration: BoxDecoration(
          color: AppColors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(AppRadius.button),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(value, style: AppTypography.title3),
            ),
            Text(label, style: AppTypography.caption, maxLines: 1),
          ],
        ),
      ),
    );
    return GlassSurface(
      padding: const EdgeInsets.all(AppSpacing.standard),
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
                    Text(exam.title, style: AppTypography.title3),
                    const SizedBox(height: 2),
                    Text(classLabel, style: AppTypography.bodySecondary),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              _statusPill(exam.status),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              stat('${exam.questions.length}', 'Questions'),
              const SizedBox(width: AppSpacing.sm),
              stat('${exam.totalMarks}', 'Total marks'),
              const SizedBox(width: AppSpacing.sm),
              stat('${exam.durationMinutes} min', 'Duration'),
            ],
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Paper preview ─────────────────────────────

class _PaperPreview extends StatelessWidget {
  final Exam exam;
  final SetLayout layout;
  const _PaperPreview({required this.exam, required this.layout});

  @override
  Widget build(BuildContext context) {
    final label = AppTypography.caption.copyWith(
      fontWeight: FontWeight.w700,
      color: AppColors.textPrimary,
      letterSpacing: 0.3,
    );
    return Container(
      key: const ValueKey('paper-preview'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColors.border, width: 0.5),
        boxShadow: AppShadows.glass,
      ),
      child: CustomPaint(
        foregroundPainter: _DashedFramePainter(),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              exam.schoolName.toUpperCase(),
                              style: AppTypography.caption.copyWith(
                                letterSpacing: 0.6,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(exam.title, style: AppTypography.headline),
                            const SizedBox(height: 2),
                            Text(
                              '${exam.durationMinutes} min · ${exam.totalMarks} marks · '
                              '${exam.questions.length} questions',
                              style: AppTypography.caption,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Container(
                        key: const ValueKey('paper-set'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: AppColors.textPrimary,
                            width: 1.5,
                          ),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'Set ${layout.letter}',
                          style: AppTypography.headline,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  const AppHairline(),
                  const SizedBox(height: AppSpacing.md),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: AppColors.glass,
                          border: Border.all(
                            color: AppColors.glassBorder,
                            width: 1,
                          ),
                        ),
                        child: CustomPaint(
                          key: ValueKey('paper-qr-${layout.qrPayload}'),
                          size: const Size(76, 76),
                          painter: _QrPainter(
                            ExamSets.qrMatrix(layout.qrPayload),
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: AppPill(
                                'QR SYNC READY',
                                tone: AppTone.success,
                                icon: CupertinoIcons.qrcode,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Encodes ${layout.qrPayload}',
                              style: AppTypography.caption,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Links each scan to this exam and set.',
                              style: AppTypography.caption,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'Use a dark pen. Fill one bubble per question completely. '
                    'Do not fold or staple this sheet.',
                    style: AppTypography.caption,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text('STUDENT ID', style: label),
                  const SizedBox(height: 6),
                  const _StudentIdGrid(),
                  const SizedBox(height: AppSpacing.md),
                  Text('ANSWERS · ${layout.length} QUESTIONS', style: label),
                  const SizedBox(height: 6),
                  _OmrGrid(layout: layout),
                ],
              ),
            ),
            for (final a in const [
              Alignment.topLeft,
              Alignment.topRight,
              Alignment.bottomLeft,
              Alignment.bottomRight,
            ])
              Positioned.fill(
                child: Align(
                  alignment: a,
                  child: Padding(
                    padding: const EdgeInsets.all(5),
                    child: Container(
                      width: 8,
                      height: 8,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final String label;
  final double size;
  const _Bubble({super.key, required this.label, required this.size});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.textSecondary, width: 0.8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(1),
        child: FittedBox(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
              decoration: TextDecoration.none,
            ),
          ),
        ),
      ),
    );
  }
}

class _StudentIdGrid extends StatelessWidget {
  const _StudentIdGrid();

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('student-id-grid'),
      children: [
        for (var row = 0; row < 6; row++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                for (var d = 0; d < 10; d++)
                  Expanded(
                    child: Center(child: _Bubble(label: '$d', size: 16)),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _OmrGrid extends StatelessWidget {
  final SetLayout layout;
  const _OmrGrid({required this.layout});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final n = layout.length;
        final maxOpt = layout.questions.fold<int>(
          2,
          (m, q) => math.max(m, q.question.options.length),
        );
        const gap = 8.0;
        const numW = 20.0;
        const bubbleGap = 3.0;
        double cellW(int k) => (c.maxWidth - gap * (k - 1)) / k;
        double bubbleFor(int k) => math.min(
          20.0,
          (cellW(k) - numW - bubbleGap * (maxOpt - 1)) / maxOpt,
        );
        var cols = 1;
        for (final k in const [3, 2]) {
          if (bubbleFor(k) >= 14) {
            cols = k;
            break;
          }
        }
        cols = math.max(1, math.min(cols, n));
        final bubble = bubbleFor(cols).clamp(10.0, 20.0);
        final rows = (n / cols).ceil();

        Widget question(int i) {
          final q = layout.questions[i].question;
          return SizedBox(
            key: ValueKey('omr-q-${i + 1}'),
            height: 26,
            child: Row(
              children: [
                SizedBox(
                  width: numW,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${i + 1}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (var o = 0; o < q.options.length; o++)
                        _Bubble(
                          key: ValueKey('omr-q-${i + 1}-b$o'),
                          label: ExamSets.optionLetter(o),
                          size: bubble,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }

        return Row(
          key: ValueKey('omr-grid-$cols'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var col = 0; col < cols; col++) ...[
              if (col > 0) const SizedBox(width: gap),
              Expanded(
                child: Column(
                  children: [
                    for (var r = 0; r < rows; r++)
                      if (col * rows + r < n) question(col * rows + r),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _QuestionPaperList extends StatelessWidget {
  final SetLayout layout;
  const _QuestionPaperList({required this.layout});

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      child: Column(
        children: [
          for (var i = 0; i < layout.length; i++) ...[
            if (i > 0) const AppHairline(),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.standard),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${i + 1}. ${layout.questions[i].question.text}',
                    style: AppTypography.body.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  for (
                    var o = 0;
                    o < layout.questions[i].question.options.length;
                    o++
                  )
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 24,
                            child: Text(
                              ExamSets.optionLetter(o),
                              style: AppTypography.bodySecondary.copyWith(
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              layout.questions[i].question.options[o],
                              style: AppTypography.bodySecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (layout.questions[i].question.marks != 1)
                    Text(
                      '${layout.questions[i].question.marks} marks',
                      style: AppTypography.caption,
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _DashedFramePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.textMuted
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0.5, 0.5, size.width - 1, size.height - 1),
          const Radius.circular(6),
        ),
      );
    for (final m in path.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        canvas.drawPath(m.extractPath(d, math.min(d + 5, m.length)), paint);
        d += 9;
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _QrPainter extends CustomPainter {
  final List<List<bool>> matrix;
  _QrPainter(this.matrix);

  @override
  void paint(Canvas canvas, Size size) {
    final n = matrix.length;
    final cell = size.width / n;
    final paint = Paint()..color = AppColors.textPrimary;
    for (var r = 0; r < n; r++) {
      for (var c = 0; c < n; c++) {
        if (matrix[r][c]) {
          canvas.drawRect(
            Rect.fromLTWH(c * cell, r * cell, cell + 0.2, cell + 0.2),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter old) => old.matrix != matrix;
}

// ───────────────────────────── Sheets ─────────────────────────────

class _BrandingSheet extends StatefulWidget {
  final Exam exam;
  const _BrandingSheet({required this.exam});

  @override
  State<_BrandingSheet> createState() => _BrandingSheetState();
}

class _BrandingSheetState extends State<_BrandingSheet> {
  late final TextEditingController _school = TextEditingController(
    text: widget.exam.schoolName,
  );
  late int _minutes = widget.exam.durationMinutes;

  @override
  void dispose() {
    _school.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final valid = _school.text.trim().isNotEmpty;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        AppSpacing.md,
        AppSpacing.standard,
        AppSpacing.standard,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTextField(
            label: 'School name',
            placeholder: 'e.g. Northfield Academy',
            controller: _school,
            textCapitalization: TextCapitalization.words,
            errorText: valid
                ? null
                : 'Enter the school name for the paper header.',
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: AppSpacing.standard),
          AppSection(
            header: 'Duration',
            margin: const EdgeInsets.only(bottom: AppSpacing.standard),
            children: [
              AppRow(
                title: 'Exam length',
                trailing: AppStepper(
                  value: _minutes,
                  min: 5,
                  max: 300,
                  step: 5,
                  format: (v) => '$v min',
                  onChanged: (v) => setState(() => _minutes = v),
                ),
              ),
            ],
          ),
          AppButton(
            label: 'Save branding',
            onPressed: valid
                ? () =>
                      Navigator.of(context)
                          .pop((school: _school.text.trim(), minutes: _minutes))
                : null,
          ),
        ],
      ),
    );
  }
}

class _PrintJob {
  final int students;
  final List<int> sets;
  final bool includeKey;
  const _PrintJob(this.students, this.sets, this.includeKey);
}

class _PrintSheet extends StatefulWidget {
  final int students;
  final bool fromRoster;
  const _PrintSheet({required this.students, required this.fromRoster});

  @override
  State<_PrintSheet> createState() => _PrintSheetState();
}

class _PrintSheetState extends State<_PrintSheet> {
  late int _students = widget.students;
  final Set<int> _sets = {0, 1, 2};
  bool _includeKey = true;

  @override
  Widget build(BuildContext context) {
    final perSet = (_students / _sets.length).ceil();
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        AppSpacing.md,
        AppSpacing.standard,
        AppSpacing.standard,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSection(
            header: 'Print run',
            footer: widget.fromRoster
                ? 'Defaults to your class roster. About $perSet copies per set.'
                : 'About $perSet copies per set.',
            children: [
              AppRow(
                title: 'Students',
                trailing: AppStepper(
                  value: _students,
                  min: 1,
                  max: 500,
                  onChanged: (v) => setState(() => _students = v),
                ),
              ),
              AppSwitchRow(
                title: 'Include answer key',
                subtitle: 'One teacher copy per set',
                value: _includeKey,
                onChanged: (v) => setState(() => _includeKey = v),
              ),
            ],
          ),
          AppSection(
            header: 'Sets to print',
            footer: 'At least one set is required.',
            children: [
              for (var i = 0; i < 3; i++)
                AppSwitchRow(
                  title: 'Set ${ExamSets.setLetter(i)}',
                  subtitle: i == 0
                      ? 'Original question order'
                      : 'Shuffled questions and options',
                  value: _sets.contains(i),
                  onChanged: (v) => setState(() {
                    if (v) {
                      _sets.add(i);
                    } else if (_sets.length > 1) {
                      _sets.remove(i);
                    }
                  }),
                ),
            ],
          ),
          AppButton(
            label: 'Prepare print job',
            icon: CupertinoIcons.printer,
            onPressed: () => Navigator.of(context)
                .pop(_PrintJob(_students, _sets.toList()..sort(), _includeKey)),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Demo build: printing is simulated and nothing is sent to a printer.',
            style: AppTypography.caption,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

// ───────────────────── Scan preview (demo) ─────────────────────────────────────────────────

class ScanPapersScreen extends StatefulWidget {
  final String examId;
  const ScanPapersScreen({super.key, required this.examId});

  @override
  State<ScanPapersScreen> createState() => _ScanPapersScreenState();
}

class _ScanPapersScreenState extends State<ScanPapersScreen> {
  Timer? _timer;
  List<Submission> _subs = const [];
  bool _fromRoster = false;
  int _done = 0;

  @override
  void initState() {
    super.initState();
    final state = AppScope.read(context);
    final exam = state.examById(widget.examId);
    if (exam == null) return;
    final roster = [
      for (final s
          in state.classById(exam.classId)?.students ?? const <ClassStudent>[])
        s.name,
    ];
    _fromRoster = roster.isNotEmpty;
    _subs = ExamSets.simulateScan(exam, roster);
    final ms = (3000 ~/ math.max(1, _subs.length)).clamp(40, 140);
    _timer = Timer.periodic(Duration(milliseconds: ms), _tick);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _tick(Timer t) {
    if (!mounted) {
      t.cancel();
      return;
    }
    setState(() => _done++);
    if (_done >= _subs.length) {
      t.cancel();
      _finish();
    }
  }

  void _finish() {
    final state = AppScope.read(context);
    final exam = state.examById(widget.examId);
    // Never replace real results with generated ones.
    if (exam == null || state.isRemote || exam.onlineCount > 0) {
      Navigator.of(context).pop();
      return;
    }
    state.updateExam(
      exam.copyWith(status: ExamStatus.grading, submissions: _subs),
    );
    final flagged = _subs.where((s) => s.needsReview).length;
    state.addNotification(
      'Scan preview complete',
      '${_subs.length} sample papers generated for ${exam.title}'
          '${flagged > 0 ? ', $flagged need review.' : '.'}',
    );
    Navigator.of(context).pushReplacement(
      CupertinoPageRoute<void>(
        builder: (_) => ExamSubmissionsAiGradingScreen(examId: exam.id),
      ),
    );
  }

  void _cancel() {
    _timer?.cancel();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final exam = AppScope.of(context).examById(widget.examId);
    if (exam == null) {
      return const AppFlowPage(
        title: 'Scan papers',
        child: AppEmptyState(
          icon: CupertinoIcons.doc_text_search,
          title: 'Exam not found',
          message: 'This exam may have been deleted.',
        ),
      );
    }
    final total = _subs.length;
    final done = math.min(_done, total);
    final flagged = _subs.take(done).where((s) => s.flagged.isNotEmpty).length;
    final current = done == 0 ? null : _subs[done - 1];
    final recent = [for (var i = done - 1; i >= 0 && i >= done - 4; i--) i];

    return AppFlowPage(
      title: 'Scan papers',
      leading: AppNavTextButton(label: 'Cancel', onPressed: _cancel),
      child: ListView(
        padding: const EdgeInsets.all(AppSpacing.standard),
        children: [
          GlassSurface(
            padding: const EdgeInsets.all(AppSpacing.standard),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const AppIconBadge(
                      icon: CupertinoIcons.viewfinder,
                      size: 40,
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Reading answer sheets',
                            style: AppTypography.headline,
                          ),
                          Text(
                            exam.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.bodySecondary,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                const AppPill('Preview · sample data', tone: AppTone.warning),
                const SizedBox(height: AppSpacing.md),
                AppProgressBar(value: total == 0 ? 0 : done / total, height: 8),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  current == null
                      ? 'Preparing $total papers'
                      : 'Paper $done of $total · ${current.studentName}',
                  key: const ValueKey('scan-progress'),
                  style: AppTypography.bodySecondary,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: AppStat(
                  value: '$done',
                  label: 'Papers read',
                  icon: CupertinoIcons.doc_checkmark_fill,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: AppStat(
                  value: '$flagged',
                  label: 'Flagged for review',
                  icon: CupertinoIcons.exclamationmark_triangle_fill,
                  color: AppColors.warning,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
          if (recent.isNotEmpty)
            AppSection(
              header: 'Just scanned',
              children: [
                for (final i in recent)
                  AppRow(
                    leading: AppAvatar(
                      _initials(_subs[i].studentName),
                      size: 36,
                    ),
                    title: _subs[i].studentName,
                    subtitle:
                        'Set ${ExamSets.setLetter(ExamSets.setOfPaper(i))}',
                    trailing: _subs[i].flagged.isNotEmpty
                        ? AppPill(
                            '${_subs[i].flagged.length} flagged',
                            tone: AppTone.warning,
                          )
                        : const AppPill('Clean', tone: AppTone.success),
                  ),
              ],
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              _fromRoster
                  ? 'Preview only: no camera is used and no real papers are read. '
                        'Bubble readings are generated '
                        'for the students in your class roster, including a few '
                        'ambiguous marks for you to review.'
                  : 'Preview only: no camera is used and no real papers are read. '
                        'This class has no roster, so '
                        'sample student names are used. A few ambiguous marks are '
                        'included for you to review.',
              style: AppTypography.caption,
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Grading ─────────────────────────────

void _saveSubmission(AppState state, String examId, Submission updated) {
  final latest = state.examById(examId);
  if (latest == null) return;
  state.updateExam(
    latest.copyWith(
      submissions: [
        for (final s in latest.submissions) s.id == updated.id ? updated : s,
      ],
    ),
  );
}

class ExamSubmissionsAiGradingScreen extends StatefulWidget {
  final String examId;
  const ExamSubmissionsAiGradingScreen({super.key, required this.examId});

  @override
  State<ExamSubmissionsAiGradingScreen> createState() =>
      _ExamSubmissionsAiGradingScreenState();
}

class _ExamSubmissionsAiGradingScreenState
    extends State<ExamSubmissionsAiGradingScreen> {
  int _view = 0; // 0 papers, 1 question stats
  int _filter = 0; // 0 all, 1 needs review, 2 reviewed

  Future<void> _publish(Exam exam) async {
    final state = AppScope.read(context);
    final unreviewed = exam.submissions.where((s) => s.needsReview).length;
    final cls = state.classById(exam.classId);
    final n = exam.submissions.length;
    final target = cls == null ? '' : ' to ${_classLabel(cls)}';
    final ok = await showAppConfirm(
      context,
      title: 'Publish $n ${n == 1 ? 'result' : 'results'}$target?',
      message: unreviewed > 0
          ? '$unreviewed ${unreviewed == 1 ? 'paper has' : 'papers have'} '
                'flagged marks you have not reviewed. Students will see scores '
                'as they stand.'
          : 'Students will see their scores and question-by-question results.',
      confirmLabel: unreviewed > 0 ? 'Publish anyway' : 'Publish',
    );
    if (!ok || !mounted) return;
    final latest = state.examById(exam.id) ?? exam;
    state.updateExam(latest.copyWith(status: ExamStatus.published));
    state.addNotification(
      'Results published',
      '${exam.title}: $n ${n == 1 ? 'result' : 'results'} published'
          '${cls == null ? '.' : ' to ${_classLabel(cls)}.'}',
    );
    AppToast.show(context, 'Results published');
  }

  Future<void> _unpublish(Exam exam) async {
    final ok = await showAppConfirm(
      context,
      title: 'Unpublish results?',
      message:
          'Students will no longer see these results until you publish again.',
      confirmLabel: 'Unpublish',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final state = AppScope.read(context);
    final latest = state.examById(exam.id) ?? exam;
    state.updateExam(latest.copyWith(status: ExamStatus.grading));
    AppToast.show(
      context,
      'Results unpublished',
      icon: CupertinoIcons.eye_slash_fill,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final exam = state.examById(widget.examId);
    if (exam == null) {
      return const AppPage(
        title: 'Grading',
        children: [
          AppEmptyState(
            icon: CupertinoIcons.doc_text_search,
            title: 'Exam not found',
            message:
                'This exam may have been deleted. Go back and pick another.',
          ),
        ],
      );
    }
    final subs = exam.submissions;
    if (subs.isEmpty) {
      return AppPage(
        title: 'Grading',
        children: [
          AppEmptyState(
            icon: CupertinoIcons.viewfinder,
            title: 'No papers scanned yet',
            message:
                'Scan the answer sheets for ${exam.title} to start grading.',
            actionLabel: 'Scan papers',
            onAction: () => Navigator.of(context).pushReplacement(
              CupertinoPageRoute<void>(
                builder: (_) => ExamBrandingSetsStudioScreen(examId: exam.id),
              ),
            ),
          ),
        ],
      );
    }

    final total = exam.totalMarks;
    final percents = [
      for (final s in subs) _percentOf(s.score(exam.questions), total),
    ];
    final avg = (percents.reduce((a, b) => a + b) / percents.length).round();
    final high = percents.reduce(math.max);
    final low = percents.reduce(math.min);
    final needs = subs.where((s) => s.needsReview).length;
    final reviewedCount = subs.where((s) => s.reviewed).length;
    final published = exam.status == ExamStatus.published;
    final cls = state.classById(exam.classId);

    final visible = [
      for (var i = 0; i < subs.length; i++)
        if (_filter == 0 ||
            (_filter == 1 && subs[i].needsReview) ||
            (_filter == 2 && subs[i].reviewed))
          i,
    ];

    Widget papers() {
      if (visible.isEmpty) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
          child: Text(
            _filter == 1
                ? 'No papers need review. Nice work.'
                : 'No papers have been marked reviewed yet.',
            textAlign: TextAlign.center,
            style: AppTypography.bodySecondary,
          ),
        );
      }
      return AppSection(
        children: [
          for (final i in visible) _paperRow(exam, subs[i], percents[i]),
        ],
      );
    }

    return AppPage(
      title: 'Grading',
      bottom: published
          ? AppButton(
              label: 'Unpublish results',
              style: AppButtonStyle.outline,
              onPressed: () => _unpublish(exam),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (needs > 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                    child: Text(
                      '$needs ${needs == 1 ? 'paper still needs' : 'papers still need'} review',
                      style: AppTypography.caption.copyWith(
                        color: AppColors.amberBadgeText,
                      ),
                    ),
                  ),
                AppButton(
                  label: 'Publish results',
                  icon: CupertinoIcons.paperplane_fill,
                  onPressed: () => _publish(exam),
                ),
              ],
            ),
      children: [
        GlassSurface(
          padding: const EdgeInsets.all(AppSpacing.standard),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(exam.title, style: AppTypography.title3),
                    const SizedBox(height: 2),
                    Text(_classLabel(cls), style: AppTypography.bodySecondary),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              _statusPill(exam.status),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Expanded(
              child: AppStat(
                key: const ValueKey('stat-scanned'),
                value: '${subs.length}',
                label: 'Papers scanned',
                icon: CupertinoIcons.doc_checkmark_fill,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: AppStat(
                key: const ValueKey('stat-average'),
                value: '$avg%',
                label: 'Class average',
                icon: CupertinoIcons.chart_bar_alt_fill,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Expanded(
              child: AppStat(
                key: const ValueKey('stat-range'),
                value: '$high% / $low%',
                label: 'Highest / lowest',
                icon: CupertinoIcons.arrow_up_arrow_down,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: AppStat(
                key: const ValueKey('stat-review'),
                value: '$needs',
                label: 'Need review',
                icon: CupertinoIcons.exclamationmark_triangle_fill,
                color: needs > 0 ? AppColors.warning : AppColors.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),
        AppSegmented<int>(
          options: const {0: 'Papers', 1: 'Question stats'},
          value: _view,
          onChanged: (v) => setState(() => _view = v),
        ),
        const SizedBox(height: AppSpacing.md),
        if (_view == 0) ...[
          AppSegmented<int>(
            options: {0: 'All', 1: 'Needs review', 2: 'Reviewed'},
            value: _filter,
            onChanged: (v) => setState(() => _filter = v),
          ),
          const SizedBox(height: AppSpacing.md),
          papers(),
          if (reviewedCount > 0 && _filter == 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                '$reviewedCount reviewed by you',
                style: AppTypography.caption,
              ),
            ),
        ] else
          _questionStats(exam),
        const SizedBox(height: AppSpacing.sm),
      ],
    );
  }

  Widget _paperRow(Exam exam, Submission s, int pct) {
    final score = s.score(exam.questions);
    final extra = s.online
        ? ' · Online'
        : s.needsReview
        ? ' · ${s.flagged.length} flagged'
        : (s.flagged.isNotEmpty && s.reviewed ? ' · Reviewed' : '');
    return AppRow(
      key: ValueKey('paper-${s.id}'),
      leading: AppAvatar(_initials(s.studentName), size: 40),
      title: s.studentName,
      subtitle: '$score/${exam.totalMarks}$extra',
      subtitleLines: 1,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (s.needsReview) ...[
            const Icon(
              CupertinoIcons.exclamationmark_triangle_fill,
              size: 16,
              color: AppColors.warning,
            ),
            const SizedBox(width: 6),
          ],
          AppPill('$pct%', tone: _bandTone(pct)),
        ],
      ),
      chevron: true,
      onTap: () => pushPage(
        context,
        SubmissionDetailScreen(examId: exam.id, submissionId: s.id),
      ),
    );
  }

  Widget _questionStats(Exam exam) {
    final subs = exam.submissions;
    return AppSection(
      header: 'Per-question results',
      footer:
          'Percentage of papers (scanned or taken in the app) that answered each question correctly.',
      children: [
        for (var i = 0; i < exam.questions.length; i++) _statRow(exam, i, subs),
      ],
    );
  }

  Widget _statRow(Exam exam, int i, List<Submission> subs) {
    final q = exam.questions[i];
    final correct = subs.where((s) => s.isCorrect(i, q)).length;
    final pct = _percentOf(correct, subs.length);
    final tone = _bandTone(pct);
    final color = switch (tone) {
      AppTone.success => AppColors.primary,
      AppTone.warning => AppColors.warning,
      _ => AppColors.error,
    };
    return Container(
      key: ValueKey('qstat-${i + 1}'),
      color: AppColors.glass,
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Q${i + 1} · $pct% correct',
                  style: AppTypography.headline,
                ),
              ),
              if (pct < 50)
                const AppPill('Hard question', tone: AppTone.danger),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            q.text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.bodySecondary,
          ),
          const SizedBox(height: AppSpacing.sm),
          AppProgressBar(value: pct / 100, color: color),
          const SizedBox(height: 4),
          Text(
            '$correct of ${subs.length} correct · ${q.topic}',
            style: AppTypography.caption,
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Paper detail ─────────────────────────────

class SubmissionDetailScreen extends StatelessWidget {
  final String examId;
  final String submissionId;
  const SubmissionDetailScreen({
    super.key,
    required this.examId,
    required this.submissionId,
  });

  Future<void> _override(
    BuildContext context,
    Exam exam,
    Submission s,
    int i,
  ) async {
    final q = exam.questions[i];
    final marked = i < s.answers.length ? s.answers[i] : null;
    if (s.online) {
      await showAppAlert(
        context,
        title: 'Question ${i + 1}',
        message:
            'Answered: ${marked == null ? 'blank' : ExamSets.optionLetter(marked)}. '
            'Correct answer: ${ExamSets.optionLetter(q.correct)}.\n\n'
            'Tests taken in the app are marked by the server, so this result '
            'cannot be overridden.',
      );
      return;
    }
    final hasOverride = s.overrides.containsKey(i);
    final choice = await showAppActionSheet(
      context,
      title: 'Question ${i + 1}',
      message:
          'Scanned answer: ${marked == null ? 'blank' : ExamSets.optionLetter(marked)}. '
          'Correct answer: ${ExamSets.optionLetter(q.correct)}.',
      actions: [
        'Mark correct',
        'Mark incorrect',
        if (hasOverride) 'Reset to scanned answer',
      ],
    );
    if (choice == null || !context.mounted) return;
    final map = Map<int, bool>.from(s.overrides);
    switch (choice) {
      case 0:
        map[i] = true;
      case 1:
        map[i] = false;
      default:
        map.remove(i);
    }
    _saveSubmission(
      AppScope.read(context),
      exam.id,
      s.copyWith(overrides: map),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final exam = state.examById(examId);
    Submission? s;
    for (final x in exam?.submissions ?? const <Submission>[]) {
      if (x.id == submissionId) s = x;
    }
    if (exam == null || s == null) {
      return const AppPage(
        title: 'Paper',
        children: [
          AppEmptyState(
            icon: CupertinoIcons.doc_text_search,
            title: 'Paper not found',
            message: 'This scan is no longer available.',
          ),
        ],
      );
    }
    final sub = s;
    final published = exam.status == ExamStatus.published;
    final score = sub.score(exam.questions);
    final pct = _percentOf(score, exam.totalMarks);

    Widget? bottom;
    if (sub.flagged.isNotEmpty && !published) {
      bottom = sub.reviewed
          ? AppButton(
              label: 'Reopen for review',
              style: AppButtonStyle.outline,
              onPressed: () => _saveSubmission(
                state,
                exam.id,
                sub.copyWith(reviewed: false),
              ),
            )
          : AppButton(
              label: 'Mark reviewed',
              icon: CupertinoIcons.checkmark_alt,
              onPressed: () {
                _saveSubmission(state, exam.id, sub.copyWith(reviewed: true));
                AppToast.show(context, 'Marked as reviewed');
                Navigator.of(context).pop();
              },
            );
    }

    return AppPage(
      title: sub.studentName,
      bottom: bottom,
      children: [
        GlassSurface(
          padding: const EdgeInsets.all(AppSpacing.standard),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  AppAvatar(_initials(sub.studentName), size: 44),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$score/${exam.totalMarks}',
                          key: const ValueKey('detail-score'),
                          style: AppTypography.title1,
                        ),
                        Text(
                          exam.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.caption,
                        ),
                      ],
                    ),
                  ),
                  AppPill('$pct%', tone: _bandTone(pct)),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  if (sub.needsReview)
                    AppPill(
                      '${sub.flagged.length} flagged',
                      tone: AppTone.warning,
                      icon: CupertinoIcons.exclamationmark_triangle_fill,
                    )
                  else if (sub.flagged.isNotEmpty)
                    const AppPill(
                      'Reviewed',
                      tone: AppTone.success,
                      icon: CupertinoIcons.checkmark_alt,
                    )
                  else
                    const AppPill('No flagged marks'),
                  if (published) const AppPill('Read only', tone: AppTone.info),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Questions are listed in Set A order.',
                style: AppTypography.caption,
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.standard),
        for (var i = 0; i < exam.questions.length; i++)
          _QuestionCard(
            exam: exam,
            sub: sub,
            index: i,
            readOnly: published,
            onOverride: () => _override(context, exam, sub, i),
          ),
      ],
    );
  }
}

class _QuestionCard extends StatelessWidget {
  final Exam exam;
  final Submission sub;
  final int index;
  final bool readOnly;
  final VoidCallback onOverride;
  const _QuestionCard({
    required this.exam,
    required this.sub,
    required this.index,
    required this.readOnly,
    required this.onOverride,
  });

  @override
  Widget build(BuildContext context) {
    final q = exam.questions[index];
    final marked = sub.answers[index];
    final correct = sub.isCorrect(index, q);
    final override = sub.overrides[index];
    final flagged = sub.flagged.contains(index);
    final highlight = flagged && !sub.reviewed;

    Widget answerLine(String label, int? option, {bool good = false}) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 62,
              child: Text(label, style: AppTypography.caption),
            ),
            Expanded(
              child: Text(
                option == null
                    ? 'Blank'
                    : '${ExamSets.optionLetter(option)}  ${q.options[option]}',
                style: AppTypography.bodySecondary.copyWith(
                  color: good ? AppColors.primaryDark : AppColors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      key: ValueKey('q-card-$index'),
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.standard),
      decoration: BoxDecoration(
        color: highlight ? AppColors.amberBadgeBg : AppColors.glass,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(
          color: highlight ? AppColors.amberBadgeBorder : AppColors.glassEdge,
          width: highlight ? 1 : 0.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Question ${index + 1}',
                  style: AppTypography.headline,
                ),
              ),
              correct
                  ? AppPill(
                      'Correct',
                      key: ValueKey('q-state-$index'),
                      tone: AppTone.success,
                      icon: CupertinoIcons.checkmark_alt,
                    )
                  : AppPill(
                      'Incorrect',
                      key: ValueKey('q-state-$index'),
                      tone: AppTone.danger,
                      icon: CupertinoIcons.xmark,
                    ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            q.text,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.bodySecondary,
          ),
          const SizedBox(height: AppSpacing.sm),
          answerLine('Marked', marked),
          answerLine('Correct', q.correct, good: true),
          if (flagged)
            Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    CupertinoIcons.exclamationmark_triangle_fill,
                    size: 14,
                    color: AppColors.warning,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${ExamSets.scanNote(sub.id, index)}'
                      '${sub.reviewed ? ' (reviewed)' : ''}',
                      style: AppTypography.caption.copyWith(
                        color: AppColors.amberBadgeText,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (override != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                'Teacher override: counted ${override ? 'correct' : 'incorrect'}',
                style: AppTypography.caption.copyWith(
                  color: AppColors.primaryDark,
                ),
              ),
            ),
          if (!readOnly) ...[
            const SizedBox(height: 4),
            AppButton(
              key: ValueKey('override-$index'),
              label: override == null ? 'Override' : 'Change override',
              icon: CupertinoIcons.pencil,
              style: AppButtonStyle.tinted,
              expand: false,
              height: 44,
              onPressed: onOverride,
            ),
          ],
        ],
      ),
    );
  }
}
