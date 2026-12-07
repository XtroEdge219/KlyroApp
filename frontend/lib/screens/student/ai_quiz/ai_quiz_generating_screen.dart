import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../../../core/services/quiz/quiz_errors.dart';
import '../../../core/services/quiz/quiz_pipeline.dart';
import '../../../core/services/quiz/quiz_services.dart';
import '../../../core/services/api/api_client.dart';
import '../../../core/services/quiz/quiz_source_file.dart';
import '../../../core/services/subscription/plan_catalog.dart';
import '../../../core/services/subscription/subscription_backend.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ios_widgets.dart';
import '../../../core/widgets/app_loader.dart';
import '../../shared/subscription_screens.dart';
import 'ai_quiz_play_screen.dart';
import 'ai_quiz_widgets.dart';
import 'ai_settings_sheet.dart';

/// What to build a quiz from: freshly picked files, or text kept from an
/// earlier run (regenerating).
class QuizJob {
  final List<QuizSourceFile> files;
  final String sourceText;
  final List<String> sourceNames;
  final int count;
  final int difficulty;

  const QuizJob.fromFiles({
    required this.files,
    required this.count,
    required this.difficulty,
  }) : sourceText = '',
       sourceNames = const [],
       textUploads = null;

  const QuizJob.regenerate({
    required this.sourceText,
    required this.sourceNames,
    required this.count,
    required this.difficulty,
  }) : files = const [],
       textUploads = null;

  /// A first quiz from text that was already read (a scanned page set, or
  /// material in the library). It counts and is limited like any new quiz;
  /// [textUploads] says what the text came from, for the plan check.
  const QuizJob.fromText({
    required this.sourceText,
    required this.sourceNames,
    required List<UploadSpec> this.textUploads,
    required this.count,
    required this.difficulty,
  }) : files = const [];

  /// What [QuizJob.fromText] text was read from; null for the other jobs.
  final List<UploadSpec>? textUploads;

  /// New questions from an earlier quiz's text (a paid-plan feature).
  bool get isRegenerate => files.isEmpty && textUploads == null;

  /// Skips reading files: the text is already there.
  bool get usesText => files.isEmpty;

  List<UploadSpec> get uploads =>
      textUploads ??
      [
        for (final f in files)
          UploadSpec(isPdf: f.kind == QuizFileKind.pdf, bytes: f.size),
      ];

  bool get hasImages => files.any((f) => f.kind == QuizFileKind.image);
}

/// Runs the pipeline with visible progress, then opens the quiz. On failure it
/// explains what went wrong and offers a way forward.
class AiQuizGeneratingScreen extends StatefulWidget {
  final QuizJob job;
  const AiQuizGeneratingScreen({super.key, required this.job});

  @override
  State<AiQuizGeneratingScreen> createState() => _AiQuizGeneratingScreenState();
}

class _AiQuizGeneratingScreenState extends State<AiQuizGeneratingScreen> {
  QuizCancelToken _token = QuizCancelToken();
  QuizStage _stage = QuizStage.reading;
  String _detail = 'Getting started';
  QuizException? _error;
  PlanLimitException? _planLimit;
  bool _offlineAttempt = false;
  bool _finished = false;
  GenerationTicket? _ticket;

  static const _stages = [
    (QuizStage.reading, 'Checking your files'),
    (QuizStage.extracting, 'Reading the content'),
    (QuizStage.generating, 'Writing questions'),
    (QuizStage.finalizing, 'Checking answers'),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  @override
  void dispose() {
    _token.cancel();
    _giveBack();
    super.dispose();
  }

  /// A generation that did not produce a quiz does not count against the plan.
  void _giveBack() {
    final ticket = _ticket;
    if (ticket == null || _finished) return;
    _ticket = null;
    unawaited(_subscription.releaseGeneration(ticket));
  }

  late final _subscription = AppScope.read(context).subscription;

  Future<void> _run({bool offline = false}) async {
    _token.cancel();
    final token = _token = QuizCancelToken();
    setState(() {
      _error = null;
      _planLimit = null;
      _offlineAttempt = offline;
      _stage = QuizStage.reading;
      _detail = 'Getting started';
    });
    final services = QuizServicesScope.read(context);
    final job = widget.job;
    final sub = _subscription;
    try {
      // The server checks the plan and counts this quiz before any work starts.
      _giveBack();
      _ticket = await sub.reserveGeneration(
        questionCount: job.count,
        difficulty: job.difficulty,
        regenerate: job.isRegenerate,
        files: job.uploads,
      );
      if (!mounted || token.isCancelled) {
        _giveBack();
        return;
      }
      final limits = sub.limits;
      final pipeline = services.buildPipeline(offline: offline);
      void progress(QuizStage s, String d) {
        if (!mounted || token.isCancelled) return;
        setState(() {
          _stage = s;
          _detail = d;
        });
      }

      final build = job.usesText
          ? await pipeline.regenerate(
              sourceText: job.sourceText,
              sourceNames: job.sourceNames,
              count: job.count,
              difficulty: job.difficulty,
              maxContextChars: limits.maxContextChars,
              onProgress: progress,
              cancel: token,
            )
          : await pipeline.run(
              job.files,
              count: job.count,
              difficulty: job.difficulty,
              maxContextChars: limits.maxContextChars,
              parallelExtraction: limits.priorityAi,
              onProgress: progress,
              cancel: token,
            );
      if (!mounted || token.isCancelled) {
        _giveBack();
        return;
      }
      _finished = true;
      Navigator.of(context).pushReplacement(
        CupertinoPageRoute<void>(
          builder: (_) => AiQuizPlayScreen(
            session: QuizSession.fromBuild(build, job.difficulty),
          ),
        ),
      );
    } on PlanLimitException catch (e) {
      if (!mounted || token.isCancelled) return;
      setState(() => _planLimit = e);
    } on ApiException catch (e) {
      _giveBack();
      if (!mounted || token.isCancelled) return;
      setState(
        () => _error = QuizException(
          QuizErrorKind.generationFailed,
          e.network
              ? 'Can’t reach StudyBuddy to check your plan. Check your '
                    'connection and try again.'
              : e.message,
          retryable: true,
        ),
      );
    } on QuizException catch (e) {
      _giveBack();
      if (!mounted || e.kind == QuizErrorKind.cancelled) return;
      setState(() => _error = e);
    } catch (_) {
      _giveBack();
      if (!mounted || token.isCancelled) return;
      setState(
        () => _error = const QuizException(
          QuizErrorKind.generationFailed,
          'Something went wrong while building the quiz. Please try again.',
          retryable: true,
        ),
      );
    }
  }

  Future<void> _cancel() async {
    if (_error == null && _planLimit == null) {
      final stop = await showAppConfirm(
        context,
        title: 'Stop generating?',
        message: 'The quiz has not been created yet.',
        confirmLabel: 'Stop',
        cancelLabel: 'Keep going',
        destructive: true,
      );
      if (!stop || !mounted) return;
    }
    _token.cancel();
    _giveBack();
    Navigator.of(context).pop();
  }

  bool get _canGoOffline {
    final e = _error;
    if (e == null || _offlineAttempt) return false;
    if (widget.job.hasImages) return false;
    return e.kind == QuizErrorKind.aiFailed ||
        e.kind == QuizErrorKind.aiNotConfigured ||
        e.kind == QuizErrorKind.generationFailed;
  }

  bool get _needsAiSettings {
    final e = _error;
    // The built-in AI has nothing for the user to configure.
    if (QuizServicesScope.read(context).usesBuiltIn) return false;
    return e != null &&
        (e.kind == QuizErrorKind.aiNotConfigured ||
            e.kind == QuizErrorKind.aiFailed ||
            e.kind == QuizErrorKind.ocrFailed);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: AppFlowPage(
        title: widget.job.isRegenerate ? 'New questions' : 'Building your quiz',
        showBackButton: false,
        leading: AppNavTextButton(label: 'Cancel', onPressed: _cancel),
        child: _planLimit != null
            ? _limitReached(_planLimit!)
            : _error == null
            ? _progress()
            : _failure(_error!),
      ),
    );
  }

  Widget _progress() {
    final current = _stages.indexWhere((s) => s.$1 == _stage);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        children: [
          const SizedBox(height: AppSpacing.xl),
          const AppSpinner(size: 40),
          const SizedBox(height: AppSpacing.standard),
          Semantics(
            liveRegion: true,
            child: Text(
              _detail,
              textAlign: TextAlign.center,
              style: AppTypography.headline,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            widget.job.isRegenerate
                ? 'Using the material you already uploaded'
                : 'This can take a little while for long documents',
            textAlign: TextAlign.center,
            style: AppTypography.bodySecondary,
          ),
          const SizedBox(height: AppSpacing.xl),
          QuizGlassCard(
            child: Column(
              children: [
                for (var i = 0; i < _stages.length; i++) ...[
                  if (i > 0) const SizedBox(height: AppSpacing.md),
                  _StageRow(
                    label: _stages[i].$2,
                    state: i < current
                        ? _StageState.done
                        : i == current
                        ? _StageState.active
                        : _StageState.pending,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _limitReached(PlanLimitException e) {
    final sub = _subscription;
    final canUpgrade = !isTopPlan(sub.plan);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        children: [
          AppEmptyState(
            icon: CupertinoIcons.lock_fill,
            title: e.quota
                ? 'You’ve used this month’s quizzes'
                : 'Not on your plan',
            message: e.message,
          ),
          if (canUpgrade) ...[
            AppButton(
              label: 'See plans',
              icon: CupertinoIcons.star_circle_fill,
              onPressed: () async {
                await showPaywall(context, reason: e.message);
                if (mounted) _run(offline: _offlineAttempt);
              },
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          AppButton(
            label: 'Back',
            style: AppButtonStyle.plain,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  Widget _failure(QuizException e) {
    final (icon, title) = switch (e.kind) {
      QuizErrorKind.protectedPdf => (
        CupertinoIcons.lock_fill,
        'This PDF is locked',
      ),
      QuizErrorKind.corruptPdf || QuizErrorKind.invalidFile => (
        CupertinoIcons.doc_text_search,
        'We could not read the file',
      ),
      QuizErrorKind.noText => (
        CupertinoIcons.text_badge_xmark,
        'No readable text found',
      ),
      QuizErrorKind.aiNotConfigured => (
        CupertinoIcons.sparkles,
        'AI is not set up',
      ),
      _ => (
        CupertinoIcons.exclamationmark_triangle_fill,
        'Could not build the quiz',
      ),
    };
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        children: [
          AppEmptyState(icon: icon, title: title, message: e.message),
          if (e.retryable || e.kind == QuizErrorKind.generationFailed) ...[
            AppButton(
              label: 'Try again',
              icon: CupertinoIcons.arrow_clockwise,
              onPressed: () => _run(offline: _offlineAttempt),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          if (_needsAiSettings) ...[
            AppButton(
              label: 'AI settings',
              icon: CupertinoIcons.slider_horizontal_3,
              style: e.retryable
                  ? AppButtonStyle.outline
                  : AppButtonStyle.filled,
              onPressed: () async {
                await showAiSettingsSheet(context);
                if (mounted) _run();
              },
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          if (_canGoOffline) ...[
            AppButton(
              label: 'Build without AI',
              icon: CupertinoIcons.doc_text,
              style: AppButtonStyle.tinted,
              onPressed: () => _run(offline: true),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Makes simpler fill-in-the-blank questions from the PDF text.',
              textAlign: TextAlign.center,
              style: AppTypography.caption,
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          AppButton(
            label: 'Back',
            style: AppButtonStyle.plain,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }
}

enum _StageState { pending, active, done }

class _StageRow extends StatelessWidget {
  final String label;
  final _StageState state;
  const _StageRow({required this.label, required this.state});

  @override
  Widget build(BuildContext context) {
    final Widget lead = switch (state) {
      _StageState.done => const Icon(
        CupertinoIcons.checkmark_circle_fill,
        size: 22,
        color: AppColors.primary,
      ),
      _StageState.active => const SizedBox(
        width: 22,
        height: 22,
        child: AppSpinner(size: 20),
      ),
      _StageState.pending => Icon(
        CupertinoIcons.circle,
        size: 22,
        color: AppColors.textMuted,
      ),
    };
    return Row(
      children: [
        lead,
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Text(
            label,
            style: AppTypography.body.copyWith(
              color: state == _StageState.pending
                  ? AppColors.textMuted
                  : AppColors.textPrimary,
              fontWeight: state == _StageState.active
                  ? FontWeight.w600
                  : FontWeight.w400,
            ),
          ),
        ),
      ],
    );
  }
}
