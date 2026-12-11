import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../../../core/services/api/api_client.dart';
import '../../../core/services/papers/question_ai.dart';
import '../../../core/services/papers/question_models.dart';
import '../../../core/services/quiz/quiz_errors.dart';
import '../../../core/services/quiz/quiz_pipeline.dart';
import '../../../core/services/quiz/quiz_services.dart';
import '../../../core/services/quiz/quiz_source_file.dart';
import '../../../core/services/quiz/text_extraction.dart';
import '../../../core/services/subscription/plan_catalog.dart';
import '../../../core/services/subscription/subscription_backend.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_loader.dart';
import '../../../core/widgets/ios_widgets.dart';
import '../../shared/subscription_screens.dart';
import '../ai_quiz/ai_quiz_widgets.dart' show QuizGlassCard;
import 'question_set_screen.dart';

/// Reads the files, writes the questions part by part with live progress,
/// saves the set and opens it. A failed run does not count against the plan.
class QuestionSetGeneratingScreen extends StatefulWidget {
  final List<QuizSourceFile> files;
  final Set<QuestionType> types;

  const QuestionSetGeneratingScreen({
    super.key,
    required this.files,
    required this.types,
  });

  /// Text a set keeps for answering its questions later (the server's cap).
  static const storedTextChars = 60000;

  @override
  State<QuestionSetGeneratingScreen> createState() =>
      _QuestionSetGeneratingScreenState();
}

enum _Stage { reading, writing, saving }

class _QuestionSetGeneratingScreenState
    extends State<QuestionSetGeneratingScreen> {
  QuizCancelToken _token = QuizCancelToken();
  _Stage _stage = _Stage.reading;
  String _detail = 'Getting started';
  int _partsDone = 0;
  int _parts = 0;
  int _found = 0;
  QuizException? _error;
  PlanLimitException? _planLimit;
  bool _finished = false;
  GenerationTicket? _ticket;

  late final _subscription = AppScope.read(context).subscription;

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

  void _giveBack() {
    final ticket = _ticket;
    if (ticket == null || _finished) return;
    _ticket = null;
    unawaited(_subscription.releaseGeneration(ticket));
  }

  Future<void> _run() async {
    _token.cancel();
    final token = _token = QuizCancelToken();
    setState(() {
      _error = null;
      _planLimit = null;
      _stage = _Stage.reading;
      _detail = 'Getting started';
      _partsDone = _parts = _found = 0;
    });
    final services = QuizServicesScope.read(context);
    final state = AppScope.read(context);
    final sub = _subscription;
    final files = widget.files;
    try {
      final client = services.buildAiClient();
      if (client == null) {
        throw const QuizException(
          QuizErrorKind.aiNotConfigured,
          'Sign in to a StudyBuddy account to write questions with AI.',
        );
      }
      _giveBack();
      _ticket = await sub.reserveGeneration(
        questionCount: 1,
        difficulty: 2,
        questionSet: true,
        files: [
          for (final f in files)
            UploadSpec(isPdf: f.kind == QuizFileKind.pdf, bytes: f.size),
        ],
      );
      if (!mounted || token.isCancelled) return _giveBack();
      final limits = sub.limits;

      // 1. Read every file (all at once on plans with priority AI).
      final extractor =
          services.pipelineOverride?.call().extractor ??
          DocumentTextExtractor(ocr: AiVisionOcrEngine(client));
      final sources = <ExtractedSource>[];
      if (limits.priorityAi && files.length > 1) {
        _show(_Stage.reading, 'Reading ${files.length} files at once');
        sources.addAll(await Future.wait(files.map(extractor.extract)));
      } else {
        for (final f in files) {
          _show(
            _Stage.reading,
            f.kind == QuizFileKind.pdf
                ? 'Reading ${f.name}'
                : 'Reading the photo ${f.name}',
          );
          sources.add(await extractor.extract(f));
          token.throwIfCancelled();
        }
      }
      token.throwIfCancelled();
      final text = sources.map((s) => s.text).join('\n\n');
      if (text.trim().length < QuizPipeline.minChars) {
        throw const QuizException(
          QuizErrorKind.noText,
          'There is not enough text in the upload to write questions. Add more pages or a clearer photo.',
        );
      }

      // 2. Questions, part by part.
      final names = [for (final f in files) f.name];
      final pages = sources.fold(0, (n, s) => n + s.pages);
      _show(_Stage.writing, 'Writing questions from $pages page${pages == 1 ? '' : 's'}');
      final built = await QuestionSetGenerator(client).generate(
        QuestionSetRequest(
          text: text,
          types: widget.types,
          sourceLabel: QuizPipeline.labelFor(names),
          // Three times the plan's quiz budget: a set reads the whole document.
          maxChars: limits.maxContextChars * 3,
          concurrency: limits.priorityAi ? 4 : 2,
        ),
        cancel: token,
        onProgress: (done, total, found) {
          if (!mounted || token.isCancelled) return;
          setState(() {
            _partsDone = done;
            _parts = total;
            _found = found;
            _detail = total > 1
                ? 'Writing questions · part ${done < total ? done + 1 : total} of $total'
                : 'Writing questions';
          });
        },
      );
      if (!mounted || token.isCancelled) return _giveBack();

      // 3. Save and open.
      _show(_Stage.saving, 'Saving ${built.items.length} questions');
      final set = state.saveQuestionSet(
        QuestionSet(
          id: state.newId('qs'),
          title: _clip(built.title, 120),
          subject: _clip(built.subject, 120),
          sourceNames: names,
          sourceText: QuestionChunker.fit(
            built.sourceText,
            QuestionSetGeneratingScreen.storedTextChars,
          ),
          items: built.items,
          createdAt: DateTime.now(),
        ),
      );
      _finished = true;
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        CupertinoPageRoute<void>(
          builder: (_) => QuestionSetScreen(setId: set.id, notice: built.notice),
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
              ? 'Can’t reach StudyBuddy to check your plan. Check your connection and try again.'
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
          'Something went wrong while writing the questions. Please try again.',
          retryable: true,
        ),
      );
    }
  }

  static String _clip(String s, int max) =>
      s.length <= max ? s : s.substring(0, max).trim();

  void _show(_Stage s, String detail) {
    if (!mounted || _token.isCancelled) return;
    setState(() {
      _stage = s;
      _detail = detail;
    });
  }

  Future<void> _cancel() async {
    if (_error == null && _planLimit == null) {
      final stop = await showAppConfirm(
        context,
        title: 'Stop writing questions?',
        message: 'Nothing has been saved yet.',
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

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: AppFlowPage(
        title: 'Writing questions',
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
    final stages = [
      (_Stage.reading, 'Reading your pages'),
      (_Stage.writing, 'Writing MCQs, short and long questions'),
      (_Stage.saving, 'Removing repeats and saving'),
    ];
    final current = stages.indexWhere((s) => s.$1 == _stage);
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
            _found > 0
                ? '$_found questions so far'
                : 'Long documents are read part by part and can take a few minutes',
            textAlign: TextAlign.center,
            style: AppTypography.bodySecondary,
          ),
          if (_parts > 1) ...[
            const SizedBox(height: AppSpacing.md),
            AppProgressBar(value: _partsDone / _parts),
          ],
          const SizedBox(height: AppSpacing.xl),
          QuizGlassCard(
            child: Column(
              children: [
                for (var i = 0; i < stages.length; i++) ...[
                  if (i > 0) const SizedBox(height: AppSpacing.md),
                  Row(
                    children: [
                      if (i < current)
                        const Icon(
                          CupertinoIcons.checkmark_circle_fill,
                          size: 22,
                          color: AppColors.primary,
                        )
                      else if (i == current)
                        const SizedBox(
                          width: 22,
                          height: 22,
                          child: AppSpinner(size: 20),
                        )
                      else
                        Icon(
                          CupertinoIcons.circle,
                          size: 22,
                          color: AppColors.textMuted,
                        ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Text(
                          stages[i].$2,
                          style: AppTypography.body.copyWith(
                            color: i > current
                                ? AppColors.textMuted
                                : AppColors.textPrimary,
                            fontWeight: i == current
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                    ],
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
    final canUpgrade = !isTopPlan(_subscription.plan);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        children: [
          AppEmptyState(
            icon: CupertinoIcons.lock_fill,
            title: e.quota
                ? 'You’ve used this month’s AI generations'
                : 'Not on your plan',
            message: e.message,
          ),
          if (canUpgrade) ...[
            AppButton(
              label: 'See plans',
              icon: CupertinoIcons.star_circle_fill,
              onPressed: () async {
                await showPaywall(context, reason: e.message);
                if (mounted) _run();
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
      QuizErrorKind.protectedPdf => (CupertinoIcons.lock_fill, 'This PDF is locked'),
      QuizErrorKind.corruptPdf || QuizErrorKind.invalidFile => (
        CupertinoIcons.doc_text_search,
        'We could not read the file',
      ),
      QuizErrorKind.noText => (
        CupertinoIcons.text_badge_xmark,
        'No readable text found',
      ),
      QuizErrorKind.aiNotConfigured => (CupertinoIcons.sparkles, 'AI is not available'),
      QuizErrorKind.aiBlocked => (CupertinoIcons.nosign, 'AI is turned off'),
      _ => (
        CupertinoIcons.exclamationmark_triangle_fill,
        'Could not write the questions',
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
              onPressed: _run,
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
