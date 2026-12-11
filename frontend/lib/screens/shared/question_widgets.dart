import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show SelectableText;
import 'package:flutter/services.dart';

import '../../core/services/papers/pdf_saver.dart';
import '../../core/services/papers/question_models.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/ios_widgets.dart';

/// Pieces shared by the student's question sets and the teacher's papers and
/// question bank: question cards, answer panels, type filters, PDF export.

AppTone questionDifficultyTone(int d) => switch (d) {
  1 => AppTone.success,
  3 => AppTone.danger,
  _ => AppTone.warning,
};

String marksLabel(num m) =>
    '${m is double ? formatMarks(m) : m} mark${m == 1 ? '' : 's'}';

/// "All 40 · MCQs 24 · Short 10 · Long 6" (only types that have questions).
class QuestionTypeFilter extends StatelessWidget {
  final List<QuestionItem> items;
  final QuestionType? value;
  final ValueChanged<QuestionType?> onChanged;

  const QuestionTypeFilter({
    super.key,
    required this.items,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final types = [
      for (final t in QuestionType.values)
        if (items.any((q) => q.type == t)) t,
    ];
    if (types.length < 2) return const SizedBox.shrink();
    // AppSegmented needs non-null keys: -1 stands for "All".
    return AppSegmented<int>(
      options: {
        -1: 'All ${items.length}',
        for (final t in types)
          t.index: '${t.shortLabel} ${ofType(items, t).length}',
      },
      value: value?.index ?? -1,
      onChanged: (v) => onChanged(v < 0 ? null : QuestionType.values[v]),
    );
  }
}

/// MCQ / Short / Long toggles; at least one stays on.
class QuestionTypePicker extends StatelessWidget {
  final Set<QuestionType> value;
  final ValueChanged<Set<QuestionType>> onChanged;

  const QuestionTypePicker({
    super.key,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        for (final t in QuestionType.values)
          Semantics(
            toggled: value.contains(t),
            child: AppChip(
              label: t.sectionTitle,
              icon: value.contains(t)
                  ? CupertinoIcons.checkmark_alt
                  : CupertinoIcons.add,
              selected: value.contains(t),
              onTap: () {
                final next = {...value};
                if (!next.remove(t)) next.add(t);
                if (next.isNotEmpty) onChanged(next);
              },
            ),
          ),
      ],
    );
  }
}

/// A labelled, tinted block of text: "Your answer", "AI answer", "Feedback".
class AnswerPanel extends StatelessWidget {
  final String label;
  final String text;
  final IconData icon;
  final AppTone tone;
  final Widget? trailing;

  const AnswerPanel({
    super.key,
    required this.label,
    required this.text,
    this.icon = CupertinoIcons.sparkles,
    this.tone = AppTone.info,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final (bg, fg, edge) = switch (tone) {
      AppTone.success => (
        AppColors.successBg,
        AppColors.citationText,
        AppColors.primary,
      ),
      AppTone.warning => (
        AppColors.warningBg,
        AppColors.amberBadgeText,
        AppColors.warning,
      ),
      AppTone.danger => (AppColors.errorBg, AppColors.errorText, AppColors.error),
      AppTone.info => (AppColors.infoBg, AppColors.blueBadgeText, AppColors.info),
      AppTone.neutral => (
        AppColors.surfaceContainerLow,
        AppColors.textSecondary,
        AppColors.border,
      ),
    };
    return Semantics(
      container: true,
      label: label,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.md,
          AppSpacing.md,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AppRadius.button),
          border: Border(left: BorderSide(color: edge, width: 3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 14, color: fg),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    label.toUpperCase(),
                    style: AppTypography.caption.copyWith(
                      color: fg,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 6),
            SelectableText(
              text.trim().isEmpty ? '—' : text.trim(),
              style: AppTypography.body.copyWith(
                color: AppColors.textPrimary,
                height: 1.45,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// How an MCQ option is drawn in a read-only card.
enum OptionMark { none, correct, wrongPick, pick }

/// One read-only question: number, type/marks/difficulty pills, text, MCQ
/// options (the right one ticked when [reveal]), then [children] (answers,
/// feedback, actions).
class QuestionView extends StatelessWidget {
  final int number;
  final QuestionItem q;

  /// Show which MCQ option is correct.
  final bool reveal;

  /// The student's pick, marked right or wrong when [reveal].
  final int? chosen;
  final Widget? trailing;
  final List<Widget> children;
  final List<Widget> pills;

  const QuestionView({
    super.key,
    required this.number,
    required this.q,
    this.reveal = false,
    this.chosen,
    this.trailing,
    this.children = const [],
    this.pills = const [],
  });

  OptionMark _mark(int i) {
    if (reveal && i == q.correct) return OptionMark.correct;
    if (chosen == i) return reveal ? OptionMark.wrongPick : OptionMark.pick;
    return OptionMark.none;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.standard),
      decoration: BoxDecoration(
        color: AppColors.glassStrong,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColors.glassEdge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                constraints: const BoxConstraints(minWidth: 30),
                height: 26,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppRadius.full),
                ),
                child: Text(
                  'Q$number',
                  style: AppTypography.caption.copyWith(
                    color: AppColors.primaryDark,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    AppPill(q.type.label),
                    AppPill(marksLabel(q.effectiveMarks), tone: AppTone.info),
                    AppPill(
                      difficultyName(q.difficulty),
                      tone: questionDifficultyTone(q.difficulty),
                    ),
                    if (q.topic.isNotEmpty) AppPill(q.topic),
                    ...pills,
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            q.text,
            style: AppTypography.body.copyWith(
              fontWeight: FontWeight.w600,
              height: 1.4,
            ),
          ),
          if (q.isMcq) ...[
            const SizedBox(height: AppSpacing.md),
            for (var i = 0; i < q.options.length; i++)
              _OptionLine(index: i, text: q.options[i], mark: _mark(i)),
          ],
          if (children.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(height: AppSpacing.sm),
              children[i],
            ],
          ],
        ],
      ),
    );
  }
}

class _OptionLine extends StatelessWidget {
  final int index;
  final String text;
  final OptionMark mark;
  const _OptionLine({
    required this.index,
    required this.text,
    required this.mark,
  });

  @override
  Widget build(BuildContext context) {
    final letter = String.fromCharCode(65 + index);
    final (badgeBg, badgeFg, icon, iconColor) = switch (mark) {
      OptionMark.correct => (
        AppColors.primary,
        CupertinoColors.white,
        CupertinoIcons.checkmark_circle_fill,
        AppColors.primary,
      ),
      OptionMark.wrongPick => (
        AppColors.error,
        CupertinoColors.white,
        CupertinoIcons.xmark_circle_fill,
        AppColors.error,
      ),
      OptionMark.pick => (
        AppColors.primary,
        CupertinoColors.white,
        null,
        AppColors.primary,
      ),
      OptionMark.none => (
        AppColors.surfaceContainerLow,
        AppColors.textSecondary,
        null,
        AppColors.textMuted,
      ),
    };
    final what = switch (mark) {
      OptionMark.correct => ', correct answer',
      OptionMark.wrongPick => ', your answer, wrong',
      OptionMark.pick => ', your answer',
      OptionMark.none => '',
    };
    return Semantics(
      label: 'Option $letter: $text$what',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: badgeBg, shape: BoxShape.circle),
              child: Text(
                letter,
                style: AppTypography.caption.copyWith(
                  color: badgeFg,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  text,
                  style: AppTypography.body.copyWith(
                    fontWeight: mark == OptionMark.none
                        ? FontWeight.w400
                        : FontWeight.w600,
                  ),
                ),
              ),
            ),
            if (icon != null) ...[
              const SizedBox(width: AppSpacing.sm),
              Icon(icon, size: 20, color: iconColor),
            ],
          ],
        ),
      ),
    );
  }
}

/// A small stat tile for summaries ("24 MCQs", "86 marks").
class CountTile extends StatelessWidget {
  final String value;
  final String label;
  final Color? color;
  const CountTile({
    super.key,
    required this.value,
    required this.label,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(
          vertical: AppSpacing.md,
          horizontal: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: AppColors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(AppRadius.button),
        ),
        child: Column(
          children: [
            Text(
              value,
              maxLines: 1,
              style: AppTypography.title3.copyWith(
                color: color ?? AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.caption,
            ),
          ],
        ),
      ),
    );
  }
}

/// One-field sheet ("Rename", "Ask AI to…"). Null when dismissed, or when
/// empty unless [allowEmpty] (then an empty field gives '').
Future<String?> showTextPrompt(
  BuildContext context, {
  required String title,
  String initial = '',
  String? label,
  String? placeholder,
  String action = 'Save',
  int maxLength = 120,
  int maxLines = 1,
  bool allowEmpty = false,
}) async {
  final controller = TextEditingController(text: initial);
  BuildContext? sheetContext;
  final result = await showAppSheet<String>(
    context,
    title: title,
    doneLabel: action,
    onDone: () => Navigator.of(sheetContext!).pop(controller.text),
    builder: (sheet) {
      sheetContext = sheet;
      return SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.standard),
        child: AppTextField(
          label: label,
          placeholder: placeholder,
          controller: controller,
          autofocus: true,
          maxLines: maxLines,
          minLines: maxLines > 1 ? 3 : 1,
          textCapitalization: TextCapitalization.sentences,
          inputFormatters: [LengthLimitingTextInputFormatter(maxLength)],
          textInputAction: maxLines > 1
              ? TextInputAction.newline
              : TextInputAction.done,
          onSubmitted: maxLines > 1
              ? null
              : (v) => Navigator.of(sheet).pop(v),
        ),
      );
    },
  );
  // The controller is left to the garbage collector: the sheet may still be
  // animating out with it.
  if (result == null) return null;
  final text = result.trim();
  return text.isEmpty && !allowEmpty ? null : text;
}

/// Builds a PDF and lets the user save it. Returns true once saved.
Future<bool> exportPdf(
  BuildContext context, {
  required Future<Uint8List> Function() build,
  required String fileName,
}) async {
  try {
    final bytes = await build();
    final saved = await PdfSaver.instance.save(fileName, bytes);
    if (saved && context.mounted) {
      AppToast.show(context, 'PDF saved');
    }
    return saved;
  } catch (_) {
    if (context.mounted) {
      await showAppAlert(
        context,
        title: 'Could not create the PDF',
        message: 'Something went wrong while saving the file. Please try again.',
      );
    }
    return false;
  }
}
