import 'package:flutter/cupertino.dart';

import '../../../core/services/papers/question_models.dart';
import '../../../core/services/quiz/quiz_services.dart';
import '../../../core/services/quiz/quiz_source_file.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ios_widgets.dart';
import '../../shared/question_widgets.dart';
import '../ai_quiz/ai_quiz_widgets.dart' show QuizGlassCard;
import 'question_set_generating_screen.dart';
import 'question_sets_list_screen.dart';

/// Upload a page photo or a whole PDF; the AI writes every MCQ, short and
/// long question the material supports (no fixed number).
class QuestionSetSetupScreen extends StatefulWidget {
  const QuestionSetSetupScreen({super.key});

  @override
  State<QuestionSetSetupScreen> createState() => _QuestionSetSetupScreenState();
}

class _QuestionSetSetupScreenState extends State<QuestionSetSetupScreen> {
  final List<QuizSourceFile> _files = [];
  List<FileRejection> _rejected = const [];
  bool _picking = false;
  Set<QuestionType> _types = {...QuestionType.values};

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

  void _generate() {
    if (_files.isEmpty) return;
    pushFullScreen(
      context,
      QuestionSetGeneratingScreen(
        files: List.of(_files),
        types: {..._types},
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final services = QuizServicesScope.of(context);
    final state = AppScope.of(context);
    final sub = state.subscription;
    final upload = UploadLimits.fromPlanLimits(sub.plan, sub.limits);
    final full = _files.length >= upload.maxFiles;
    final ai = services.aiAvailable;
    final sets = state.questionSets;

    return AppPage(
      title: 'Exam questions',
      bottom: AppButton(
        label: !ai
            ? 'Sign in to use AI'
            : _files.isEmpty
            ? 'Add a page or PDF to begin'
            : 'Write the questions',
        icon: CupertinoIcons.sparkles,
        onPressed: _files.isEmpty || !ai ? null : _generate,
      ),
      children: [
        Text(
          'Upload a photo of a page or a whole PDF. The AI reads all of it and '
          'writes every MCQ, short and long question it supports, then you '
          'solve them yourself or let the AI answer.',
          style: AppTypography.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.standard),
        _HowCard(aiReady: ai),
        const SizedBox(height: AppSpacing.xl),
        AppSection(
          header: 'Material',
          footer:
              'PDF up to ${QuizFileValidator.formatSize(upload.maxPdfBytes)}, '
              'PNG, JPG or WEBP up to ${QuizFileValidator.formatSize(upload.maxImageBytes)}. '
              'Up to ${upload.maxFiles} ${upload.maxFiles == 1 ? 'file' : 'files'}. '
              'Scanned PDFs have no text layer: add their pages as photos.',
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
                  onPressed: () => setState(() {
                    _files.remove(f);
                    _rejected = const [];
                  }),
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
                  ? 'Choose a PDF or page photos'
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
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: AppColors.errorBg,
              borderRadius: BorderRadius.circular(AppRadius.button),
            ),
            child: Semantics(
              liveRegion: true,
              child: Text(
                [for (final r in _rejected) '${r.name}: ${r.reason}'].join('\n'),
                style: AppTypography.bodySecondary.copyWith(
                  color: AppColors.errorText,
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
        ],
        const AppSectionTitle('Question types'),
        QuestionTypePicker(
          value: _types,
          onChanged: (v) => setState(() => _types = v),
        ),
        const SizedBox(height: AppSpacing.sm),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'There is no fixed number: a single page gives a dozen or so, a '
            'long chapter 50, 100 or more.',
            style: AppTypography.caption,
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
        AppSection(
          header: 'Saved',
          children: [
            AppRow(
              icon: CupertinoIcons.collections_solid,
              title: 'My question sets',
              subtitle: sets.isEmpty
                  ? 'Sets you generate are kept here'
                  : '${sets.length} saved',
              chevron: true,
              onTap: () => pushPage(context, const QuestionSetsListScreen()),
            ),
          ],
        ),
      ],
    );
  }
}

class _HowCard extends StatelessWidget {
  final bool aiReady;
  const _HowCard({required this.aiReady});

  @override
  Widget build(BuildContext context) {
    if (!aiReady) {
      return QuizGlassCard(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: [
            const AppIconBadge(
              icon: CupertinoIcons.exclamationmark_triangle_fill,
              color: AppColors.warning,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(
                'Sign in to a StudyBuddy account to use AI. It reads your '
                'pages and writes and marks the questions.',
                style: AppTypography.bodySecondary,
              ),
            ),
          ],
        ),
      );
    }
    Widget step(IconData icon, String title, String body) => Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppIconBadge(icon: icon, size: 28),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppTypography.headline),
                Text(body, style: AppTypography.caption),
              ],
            ),
          ),
        ],
      ),
    );
    return QuizGlassCard(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.md,
        0,
      ),
      child: Column(
        children: [
          step(
            CupertinoIcons.doc_text_viewfinder,
            'Reads every page',
            'Text from PDFs, photos read by AI.',
          ),
          step(
            CupertinoIcons.list_number,
            'MCQs, short and long questions',
            'Concise, from your material only, no repeats.',
          ),
          step(
            CupertinoIcons.checkmark_seal_fill,
            'Solve, compare, download',
            'Your answers next to the AI\'s, and a PDF to print.',
          ),
        ],
      ),
    );
  }
}
