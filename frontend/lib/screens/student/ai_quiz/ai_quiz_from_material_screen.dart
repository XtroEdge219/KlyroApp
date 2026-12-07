import 'package:flutter/cupertino.dart';

import '../../../core/services/quiz/quiz_pipeline.dart';
import '../../../core/services/quiz/quiz_services.dart';
import '../../../core/services/subscription/plan_catalog.dart';
import '../../../core/services/subscription/subscription_backend.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ios_widgets.dart';
import '../../shared/subscription_screens.dart';
import 'ai_quiz_generating_screen.dart';

/// Chooses how many questions and how hard, then writes a quiz from text the
/// app has already read (a scan, or something in the library). Nothing is
/// uploaded again.
class AiQuizFromMaterialScreen extends StatefulWidget {
  final String title;
  final String text;

  /// What the text came from, for the plan's per-quiz file and size checks.
  final UploadSpec upload;

  const AiQuizFromMaterialScreen({
    super.key,
    required this.title,
    required this.text,
    required this.upload,
  });

  @override
  State<AiQuizFromMaterialScreen> createState() =>
      _AiQuizFromMaterialScreenState();
}

class _AiQuizFromMaterialScreenState extends State<AiQuizFromMaterialScreen> {
  int _count = 10;
  int _difficulty = 2;

  bool get _enoughText => widget.text.trim().length >= QuizPipeline.minChars;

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

  void _generate() {
    final sub = AppScope.read(context).subscription;
    pushFullScreen(
      context,
      AiQuizGeneratingScreen(
        job: QuizJob.fromText(
          sourceText: widget.text,
          sourceNames: [widget.title],
          textUploads: [widget.upload],
          count: _effectiveCount(sub.limits),
          difficulty: _effectiveDifficulty(sub.limits),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final services = QuizServicesScope.of(context);
    final sub = AppScope.of(context).subscription;
    final limits = sub.limits;
    final count = _effectiveCount(limits);
    final difficulty = _effectiveDifficulty(limits);
    final aiOk = services.aiReady;
    final ready = _enoughText && aiOk;

    return AppPage(
      title: 'Make a quiz',
      bottom: AppButton(
        label: ready ? 'Generate $count questions' : 'Quiz not available',
        icon: CupertinoIcons.sparkles,
        onPressed: ready ? _generate : null,
      ),
      children: [
        AppSection(
          header: 'Material',
          children: [
            AppRow(
              leading: AppIconBadge(
                icon: CupertinoIcons.doc_text_fill,
                color: AppColors.primary,
              ),
              title: widget.title,
              subtitle: _enoughText
                  ? '${widget.text.trim().length} characters read'
                  : 'Not enough readable text for a quiz',
              subtitleLines: 1,
            ),
          ],
        ),
        if (!_enoughText) ...[
          const SizedBox(height: AppSpacing.md),
          Text(
            'A quiz needs at least ${QuizPipeline.minChars} characters. Scan '
            'more pages or a clearer photo, then try again.',
            style: AppTypography.bodySecondary,
          ),
        ],
        if (_enoughText && !aiOk) ...[
          const SizedBox(height: AppSpacing.md),
          Text(
            'AI isn’t available right now. Sign in to your account, or add '
            'your own model in Settings › Advanced.',
            style: AppTypography.bodySecondary,
          ),
        ],
        const SizedBox(height: AppSpacing.xl),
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
        const SizedBox(height: AppSpacing.md),
        Text(
          'Each question has four options, one correct answer and an '
          'explanation. You can save the quiz to your account when you finish.',
          style: AppTypography.caption,
        ),
      ],
    );
  }
}
