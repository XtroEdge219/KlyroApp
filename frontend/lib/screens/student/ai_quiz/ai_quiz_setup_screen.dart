import 'package:flutter/cupertino.dart';

import '../../../core/services/quiz/quiz_services.dart';
import '../../../core/services/quiz/quiz_source_file.dart';
import '../../../core/services/subscription/plan_catalog.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ios_widgets.dart';
import '../../shared/subscription_screens.dart';
import 'ai_quiz_generating_screen.dart';
import 'ai_quiz_library_screen.dart';
import 'ai_quiz_widgets.dart';
import 'ai_settings_sheet.dart';

/// Upload PDFs or images, choose how many questions and how hard, then build
/// a quiz from them.
class AiQuizSetupScreen extends StatefulWidget {
  const AiQuizSetupScreen({super.key});

  @override
  State<AiQuizSetupScreen> createState() => _AiQuizSetupScreenState();
}

class _AiQuizSetupScreenState extends State<AiQuizSetupScreen> {
  final List<QuizSourceFile> _files = [];
  List<FileRejection> _rejected = const [];
  bool _picking = false;
  int _count = 10;
  int _difficulty = 2;

  Future<void> _pick() async {
    if (_picking) return;
    final services = QuizServicesScope.read(context);
    setState(() => _picking = true);
    try {
      final picked = await services.picker.pick();
      if (picked.isEmpty || !mounted) return;
      final sub = AppScope.read(context).subscription;
      final batch = await QuizFileValidator.validateBatch(
        _files,
        picked,
        limits: UploadLimits.fromPlanLimits(sub.plan, sub.limits),
      );
      if (!mounted) return;
      setState(() {
        _files.addAll(batch.accepted);
        _rejected = batch.rejected;
      });
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _rejected = const [
          FileRejection(
            'File picker',
            'The file chooser could not be opened. Check the app has access to your files and try again.',
          ),
        ],
      );
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _remove(QuizSourceFile f) => setState(() {
    _files.remove(f);
    _rejected = const [];
  });

  void _generate() {
    if (_files.isEmpty) return;
    final sub = AppScope.read(context).subscription;
    pushFullScreen(
      context,
      AiQuizGeneratingScreen(
        job: QuizJob.fromFiles(
          files: List.of(_files),
          count: _effectiveCount(sub.limits),
          difficulty: _effectiveDifficulty(sub.limits),
        ),
      ),
    );
  }

  // The plan can change while this screen is open (trial ends, renewal lapses).
  int _effectiveCount(PlanLimits l) => _count.clamp(3, l.maxQuestionsPerQuiz);
  int _effectiveDifficulty(PlanLimits l) =>
      _difficulty == 3 && !l.hardDifficulty ? 2 : _difficulty;

  void _pickDifficulty(int v) {
    final sub = AppScope.read(context).subscription;
    if (v == 3 && !sub.allowsHard) {
      final plans = paidPlansWhere((l) => l.hardDifficulty);
      showUpgradePrompt(
        context,
        title: 'Hard questions are on ${planNames(plans.take(1).toList())}',
        message:
            'Hard difficulty (multi-step reasoning, close distractors) is '
            'part of ${planNames(plans)}.',
      );
      return;
    }
    setState(() => _difficulty = v);
  }

  @override
  Widget build(BuildContext context) {
    final services = QuizServicesScope.of(context);
    final state = AppScope.of(context);
    final saved = state.savedQuizzes;
    final sub = state.subscription;
    final limits = sub.limits;
    final upload = UploadLimits.fromPlanLimits(sub.plan, limits);
    final full = _files.length >= upload.maxFiles;
    final count = _effectiveCount(limits);
    final difficulty = _effectiveDifficulty(limits);

    return AppPage(
      title: 'AI quiz',
      bottom: AppButton(
        label: _files.isEmpty
            ? 'Add a file to begin'
            : 'Generate $count questions',
        icon: CupertinoIcons.sparkles,
        onPressed: _files.isEmpty ? null : _generate,
      ),
      children: [
        Text(
          'Upload notes, a textbook chapter or a photo of a page. '
          'StudyBuddy reads it and writes multiple-choice questions with answers and explanations.',
          style: AppTypography.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.standard),
        ListenableBuilder(
          listenable: services.aiSettings,
          builder: (context, _) => _AiStatusCard(
            configured: services.aiAvailable,
            model: services.usesBuiltIn
                ? 'StudyBuddy AI'
                : services.aiSettings.value.model,
            // The built-in AI needs nothing from the user.
            onTap: services.usesBuiltIn
                ? null
                : () => showAiSettingsSheet(context),
          ),
        ),
        const SizedBox(height: AppSpacing.standard),
        _PlanCard(plan: sub.info.planLabel, canUpgrade: !isTopPlan(sub.plan)),
        const SizedBox(height: AppSpacing.xl),
        AppSection(
          header: 'Material',
          footer:
              'PDF up to ${QuizFileValidator.formatSize(upload.maxPdfBytes)}, '
              'PNG, JPG or WEBP up to ${QuizFileValidator.formatSize(upload.maxImageBytes)}. '
              'Up to ${upload.maxFiles} ${upload.maxFiles == 1 ? 'file' : 'files'}.',
          children: [
            for (final f in _files)
              AppRow(
                leading: AppIconBadge(
                  icon: f.kind == QuizFileKind.pdf
                      ? CupertinoIcons.doc_fill
                      : CupertinoIcons.photo_fill,
                  color: f.kind == QuizFileKind.pdf
                      ? AppColors.error
                      : AppColors.info,
                ),
                title: f.name,
                subtitle:
                    '${f.kind == QuizFileKind.pdf ? 'PDF' : 'Image'} · ${QuizFileValidator.formatSize(f.size)}',
                subtitleLines: 1,
                trailing: CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(44, 44),
                  onPressed: () => _remove(f),
                  child: Icon(
                    CupertinoIcons.xmark_circle_fill,
                    color: AppColors.textMuted,
                    semanticLabel: 'Remove file',
                  ),
                ),
              ),
            AppRow(
              icon: _picking
                  ? CupertinoIcons.hourglass
                  : CupertinoIcons.arrow_up_doc_fill,
              title: _picking
                  ? 'Opening…'
                  : _files.isEmpty
                  ? 'Choose PDF or images'
                  : 'Add another file',
              subtitle: full
                  ? 'File limit reached for ${sub.info.planLabel}'
                  : _files.isEmpty
                  ? 'From Files, Photos or your computer'
                  : null,
              onTap: full || _picking ? null : _pick,
            ),
          ],
        ),
        if (_rejected.isNotEmpty) ...[
          _RejectionList(
            items: _rejected,
            onDismiss: () => setState(() => _rejected = const []),
          ),
          const SizedBox(height: AppSpacing.xl),
        ],
        AppSection(
          header: 'Questions',
          children: [
            AppRow(
              title: 'Number of questions',
              subtitle:
                  'Between 3 and ${limits.maxQuestionsPerQuiz}'
                  '${isTopPlan(sub.plan) ? '' : ' on ${sub.info.planLabel}'}',
              trailing: AppStepper(
                value: count,
                min: 3,
                max: limits.maxQuestionsPerQuiz,
                onChanged: (v) => setState(() => _count = v),
              ),
            ),
          ],
        ),
        const AppSectionTitle('Difficulty'),
        AppSegmented<int>(
          options: {
            1: 'Easy',
            2: 'Medium',
            3: limits.hardDifficulty ? 'Hard' : hardLockedLabel(),
          },
          value: difficulty,
          onChanged: _pickDifficulty,
        ),
        const SizedBox(height: AppSpacing.xs),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(switch (difficulty) {
            1 => 'Recall of key facts and definitions.',
            3 => 'Multi-step reasoning and close distractors.',
            _ => 'Understanding and applying the ideas.',
          }, style: AppTypography.caption),
        ),
        const SizedBox(height: AppSpacing.xl),
        AppSection(
          header: 'Library',
          children: [
            AppRow(
              icon: CupertinoIcons.bookmark_fill,
              title: 'Saved quizzes',
              subtitle: saved.isEmpty
                  ? 'Quizzes you save appear here'
                  : '${saved.length} saved',
              chevron: true,
              onTap: () => pushPage(context, const AiQuizLibraryScreen()),
            ),
          ],
        ),
      ],
    );
  }
}

/// Plan name, monthly AI allowance and a way to the plans screen.
class _PlanCard extends StatelessWidget {
  final String plan;
  final bool canUpgrade;
  const _PlanCard({required this.plan, required this.canUpgrade});

  @override
  Widget build(BuildContext context) {
    return QuizGlassCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const AppIconBadge(icon: CupertinoIcons.star_circle_fill),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text('$plan plan', style: AppTypography.headline),
              ),
              AppTap(
                onTap: () => showPaywall(context),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(AppRadius.full),
                  ),
                  child: Text(
                    canUpgrade ? 'Upgrade' : 'Plans',
                    style: AppTypography.caption.copyWith(
                      color: AppColors.primaryDark,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          const UsageMeter(),
        ],
      ),
    );
  }
}

class _AiStatusCard extends StatelessWidget {
  final bool configured;
  final String model;
  final VoidCallback? onTap;

  const _AiStatusCard({
    required this.configured,
    required this.model,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AppTap(
      onTap: onTap,
      child: QuizGlassCard(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: [
            AppIconBadge(
              icon: configured
                  ? CupertinoIcons.sparkles
                  : CupertinoIcons.exclamationmark_triangle_fill,
              color: configured ? AppColors.primary : AppColors.warning,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    configured ? 'AI is ready' : 'Set up AI',
                    style: AppTypography.headline,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    configured ? model : 'Add an API key to read images and write better questions. PDFs still work without it.',
                    style: AppTypography.bodySecondary,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: AppSpacing.sm),
              Icon(
                CupertinoIcons.slider_horizontal_3,
                size: 20,
                color: AppColors.textSecondary,
                semanticLabel: 'AI settings',
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _RejectionList extends StatelessWidget {
  final List<FileRejection> items;
  final VoidCallback onDismiss;

  const _RejectionList({required this.items, required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: AppColors.errorBg,
          borderRadius: BorderRadius.circular(AppRadius.button),
          border: Border.all(color: AppColors.error.withValues(alpha: 0.35)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(
                CupertinoIcons.exclamationmark_circle_fill,
                size: 18,
                color: AppColors.error,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final r in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '${r.name}: ',
                              style: AppTypography.bodySecondary.copyWith(
                                fontWeight: FontWeight.w700,
                                color: AppColors.errorText,
                              ),
                            ),
                            TextSpan(
                              text: r.reason,
                              style: AppTypography.bodySecondary.copyWith(
                                color: AppColors.errorText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(32, 32),
              onPressed: onDismiss,
              child: Icon(
                CupertinoIcons.xmark,
                size: 16,
                color: AppColors.errorText,
                semanticLabel: 'Dismiss',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
