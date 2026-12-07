import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../core/data/question_bank.dart';
import '../../core/navigation/tab_nav.dart';
import '../../core/widgets/glass.dart';
import '../../core/widgets/question_card.dart';
import '../../core/widgets/history_art.dart';
import '../../core/services/library/scan_camera.dart';
import '../../core/services/math_solver.dart';
import '../../core/services/quiz/quiz_services.dart';
import '../../core/services/quiz/quiz_source_file.dart';
import '../../core/services/solver/ai_solver.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/ios_widgets.dart';
import '../../core/widgets/app_loader.dart';
import '../../models/models.dart';
import '../shared/photo_capture.dart';
import 'ai_quiz/ai_quiz_setup_screen.dart';
import 'assigned_tests_screens.dart';
import 'ai_quiz/ai_settings_sheet.dart';
import 'student_attempt_review.dart';
import 'student_tests_and_profile.dart';
import 'subjects_screen.dart';

String _letter(int i) => String.fromCharCode(65 + i);

String _ago(DateTime d) {
  final now = DateTime.now();
  final days = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(d.year, d.month, d.day)).inDays;
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  return '$days days ago';
}

/// Small uppercase caption above a block of content (matches AppSection).
class _BlockHeader extends StatelessWidget {
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;
  const _BlockHeader(this.text, {this.actionLabel, this.onAction});

  @override
  Widget build(BuildContext context) {
    final title = Text(
      text.toUpperCase(),
      style: AppTypography.caption.copyWith(
        letterSpacing: 0.4,
        fontWeight: FontWeight.w600,
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(
        left: 4,
        right: 4,
        bottom: AppSpacing.sm,
        top: AppSpacing.xs,
      ),
      child: actionLabel == null
          ? title
          : Row(
              children: [
                Expanded(child: title),
                Semantics(
                  button: true,
                  label: actionLabel,
                  excludeSemantics: true,
                  child: AppTap(
                    onTap: onAction,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 32),
                      child: Center(
                        child: Text(
                          actionLabel!,
                          style: AppTypography.bodySecondary.copyWith(
                            fontWeight: FontWeight.w600,
                            color: AppColors.primaryDark,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

// ───────────────────────────── Solver tab ─────────────────────────────

class SolveProblemInputScreen extends StatefulWidget {
  const SolveProblemInputScreen({super.key});

  @override
  State<SolveProblemInputScreen> createState() =>
      _SolveProblemInputScreenState();
}

class _SolveProblemInputScreenState extends State<SolveProblemInputScreen> {
  final TextEditingController _controller = TextEditingController();
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    MathSolver.loadHistory().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _canSolve => _controller.text.trim().isNotEmpty;

  void _open(String problem) {
    FocusManager.instance.primaryFocus?.unfocus();
    final p = problem.trim();
    if (p.isEmpty) return;
    if (MathSolver.solve(p).solved) MathSolver.remember(p);
    setState(() {});
    pushPage(
      context,
      ProblemSolutionScreen(problem: p),
    ).then((_) => mounted ? setState(() {}) : null);
  }

  void _setProblem(String text) {
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// Types [text] at the cursor (or at the end when the field has no cursor).
  void _insert(String text) {
    final v = _controller.value;
    final sel = v.selection.isValid
        ? v.selection
        : TextSelection.collapsed(offset: v.text.length);
    final next = v.text.replaceRange(sel.start, sel.end, text);
    final at = sel.start + text.length;
    setState(
      () => _controller.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: at),
      ),
    );
  }

  void _backspace() {
    final v = _controller.value;
    final sel = v.selection.isValid
        ? v.selection
        : TextSelection.collapsed(offset: v.text.length);
    if (sel.isCollapsed) {
      if (sel.start == 0) return;
      final next = v.text.replaceRange(sel.start - 1, sel.start, '');
      setState(
        () => _controller.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: sel.start - 1),
        ),
      );
    } else {
      final next = v.text.replaceRange(sel.start, sel.end, '');
      setState(
        () => _controller.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: sel.start),
        ),
      );
    }
  }

  void _toastError(String message) => AppToast.show(
    context,
    message,
    icon: CupertinoIcons.exclamationmark_circle_fill,
    iconColor: AppColors.error,
  );

  Future<void> _offerAiSetup(String why) async {
    final go = await showAppConfirm(
      context,
      title: 'Set up AI first',
      message: why,
      confirmLabel: 'AI settings',
    );
    if (go && mounted) {
      await showAiSettingsSheet(context);
      if (mounted) setState(() {});
    }
  }

  Future<void> _paste() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      _toastError('Nothing to paste. Copy a problem first.');
      return;
    }
    setState(() => _setProblem(text));
  }

  /// Reads the problem out of a photo with the AI: take one with the camera,
  /// choose one from the photo library (both go through the page editor to
  /// crop to the problem), or pick an image file.
  Future<void> _scan() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_scanning) return;
    final services = QuizServicesScope.read(context);
    final client = services.buildAiClient();
    if (client == null) {
      await _offerAiSetup(
        'Reading a problem from a photo uses AI. Add an API key in AI settings, then scan again.',
      );
      return;
    }
    final pick = await showAppActionSheet(
      context,
      title: 'Scan a problem',
      message: 'Photograph one problem, then crop the photo to it.',
      actions: const ['Take photo', 'Choose from photos', 'Choose file'],
    );
    if (pick == null || !mounted) return;
    PickedQuizFile? shot;
    if (pick == 2) {
      final picked = await services.picker.pick(maxFiles: 1);
      if (picked.isNotEmpty) shot = picked.first;
    } else {
      shot = await captureEditedPhoto(
        context,
        camera: services.camera,
        source: pick == 0 ? ScanSource.camera : ScanSource.gallery,
        title: 'Your problem',
        confirmLabel: 'Read problem',
        fileName: 'Problem.jpg',
        afterwards: 'scan again',
      );
    }
    if (shot == null || !mounted) return;
    final batch = await QuizFileValidator.validateBatch(
      const [],
      [shot],
      limits: UploadLimits.fromPlanLimits(
        AppScope.read(context).subscription.plan,
        AppScope.read(context).subscription.limits,
      ),
    );
    if (!mounted) return;
    if (batch.accepted.isEmpty) {
      _toastError(batch.rejected.first.reason);
      return;
    }
    final chosen = batch.accepted.first;
    if (chosen.kind != QuizFileKind.image) {
      _toastError('Choose a photo (PNG, JPG or WEBP), not a PDF.');
      return;
    }
    setState(() => _scanning = true);
    try {
      // Full-size phone photos are too big for the AI request.
      final file = await shrinkForAi(chosen);
      final text = await AiSolver(client).transcribe(file);
      if (!mounted) return;
      setState(() => _setProblem(text));
      AppToast.show(context, 'Problem read. Check it, then tap Solve.');
    } on SolverException catch (e) {
      if (!mounted) return;
      _toastError(e.message);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _clearHistory() async {
    final ok = await showAppConfirm(
      context,
      title: 'Clear recent problems?',
      message: 'This only removes the list. Saved flashcards stay.',
      confirmLabel: 'Clear',
      destructive: true,
    );
    if (ok && mounted) setState(MathSolver.clearHistory);
  }

  @override
  Widget build(BuildContext context) {
    final recents = MathSolver.recentProblems;
    // Solver is a tab: Back returns to Home. Outside a tab shell (pushed, or
    // the screen catalog) the page's own back button applies.
    final tabs = TabNav.maybeOf(context);
    return AppPage(
      title: 'Solver',
      leading: tabs != null && !(ModalRoute.of(context)?.canPop ?? false)
          ? GlassBackButton(
              icon: CupertinoIcons.arrow_left,
              color: AppColors.textPrimary,
              onPressed: () => tabs.goTo(0),
            )
          : null,
      bottom: AppButton(
        label: 'Solve',
        icon: CupertinoIcons.sparkles,
        onPressed: _canSolve && !_scanning
            ? () => _open(_controller.text)
            : null,
      ),
      children: [
        Text(
          'Type an equation or a short word problem and get a worked, step-by-step solution.',
          style: AppTypography.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.standard),
        Stack(
          children: [
            AppTextField(
              controller: _controller,
              placeholder: 'e.g. 2x + 6 = 14',
              minLines: 3,
              maxLines: 6,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              onChanged: (_) => setState(() {}),
              // Keeps long lines from running under the Paste/Clear button.
              suffix: const SizedBox(width: 48),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: _canSolve
                  ? Semantics(
                      button: true,
                      label: 'Clear problem',
                      child: CupertinoButton(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(44, 44),
                        onPressed: () => setState(_controller.clear),
                        child: Icon(
                          CupertinoIcons.clear_circled_solid,
                          size: 22,
                          color: AppColors.textMuted,
                        ),
                      ),
                    )
                  : Semantics(
                      button: true,
                      label: 'Paste problem from clipboard',
                      excludeSemantics: true,
                      child: AppTap(
                        onTap: _paste,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                CupertinoIcons.doc_on_clipboard,
                                size: 20,
                                color: AppColors.textSecondary,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Paste',
                                style: AppTypography.caption.copyWith(
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        _MathKeypad(onKey: _insert, onBackspace: _backspace),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  if (_scanning)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: AppSpinner(size: 16),
                    )
                  else
                    Icon(
                      CupertinoIcons.info_circle,
                      size: 14,
                      color: AppColors.textMuted,
                    ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      _scanning
                          ? 'Reading your photo…'
                          : 'Solved on your device · works offline',
                      style: AppTypography.caption.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Semantics(
              button: true,
              label: 'Scan a problem from a photo',
              excludeSemantics: true,
              child: AppTap(
                onTap: _scanning ? null : _scan,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: AppColors.glass,
                    borderRadius: BorderRadius.circular(AppRadius.full),
                    border: Border.all(color: AppColors.glassEdge),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        CupertinoIcons.camera,
                        size: 16,
                        color: _scanning
                            ? AppColors.textMuted
                            : AppColors.textPrimary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Scan photo',
                        style: AppTypography.caption.copyWith(
                          fontWeight: FontWeight.w600,
                          color: _scanning
                              ? AppColors.textMuted
                              : AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        const _BlockHeader('Try an example'),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final e in MathSolver.examples)
              _ExampleChip(
                label: e,
                onTap: () => setState(() => _setProblem(e)),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),
        _BlockHeader(
          'Recent problems',
          actionLabel: recents.isEmpty ? null : 'Clear',
          onAction: _clearHistory,
        ),
        if (recents.isEmpty)
          const AppEmptyState(
            art: HistoryArt(size: 72),
            title: 'No solved problems yet',
            message:
                'Problems you solve will show up here so you can reopen them.',
          )
        else
          AppSection(
            children: [
              for (final p in recents)
                AppRow(
                  icon: CupertinoIcons.function,
                  title: p,
                  subtitle: MathSolver.solve(p).topic,
                  chevron: true,
                  subtitleLines: 1,
                  onTap: () => _open(p),
                ),
            ],
          ),
      ],
    );
  }
}

/// Symbol keys for what is awkward on a phone keyboard, in swipeable pages
/// (dots below, ">" for the next page, delete pinned). Only things the
/// solver understands.
class _MathKeypad extends StatefulWidget {
  final ValueChanged<String> onKey;
  final VoidCallback onBackspace;

  const _MathKeypad({required this.onKey, required this.onBackspace});

  @override
  State<_MathKeypad> createState() => _MathKeypadState();
}

class _MathKeypadState extends State<_MathKeypad> {
  // (shown, typed), grouped: basics · operators · variables & powers ·
  // calculus words · fractions & brackets. Chunked to fit the width.
  static const _keys = <(String, String)>[
    ('x', 'x'),
    ('x²', '²'),
    ('xⁿ', '^'),
    ('√', '√('),
    ('π', 'π'),
    ('(', '('),
    (')', ')'),
    ('+', '+'),
    ('−', '−'),
    ('×', '×'),
    ('÷', '÷'),
    ('=', '='),
    ('%', '%'),
    ('/', '/'),
    ('y', 'y'),
    ('z', 'z'),
    ('a', 'a'),
    ('b', 'b'),
    ('c', 'c'),
    ('x³', '³'),
    ('x⁴', '⁴'),
    ('d/dx', 'derivative of '),
    ('∫', 'integral of '),
    ('of', ' of '),
    ('from', ' from '),
    ('to', ' to '),
    (',', ', '),
    ('.', '.'),
    ('½', '½'),
    ('¼', '¼'),
    ('¾', '¾'),
    ('[', '['),
    (']', ']'),
  ];

  static const _gap = AppSpacing.xs;
  static const _minKey = 32.0;

  final PageController _controller = PageController();
  int _perPage = 7;
  int _page = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  int get _pageCount => (_keys.length / _perPage).ceil();

  void _goTo(int page) {
    if (!_controller.hasClients) return;
    _controller.animateToPage(
      page,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  Widget _buildPage(int page) {
    return Row(
      children: [
        for (var i = 0; i < _perPage; i++) ...[
          if (i > 0) const SizedBox(width: _gap),
          Expanded(
            child: page * _perPage + i < _keys.length
                ? _Key(
                    compact: true,
                    label: _keys[page * _perPage + i].$1,
                    semantics: 'Insert ${_keys[page * _perPage + i].$2}',
                    onTap: () => widget.onKey(_keys[page * _perPage + i].$2),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 44,
          child: Row(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) {
                    final n = ((c.maxWidth + _gap) / (_minKey + _gap))
                        .floor()
                        .clamp(4, 7);
                    if (n != _perPage) {
                      // Width changed (rotation, resize): start over.
                      _perPage = n;
                      _page = 0;
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (!mounted) return;
                        if (_controller.hasClients) _controller.jumpToPage(0);
                        setState(() {});
                      });
                    }
                    return ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context).copyWith(
                        dragDevices: {
                          PointerDeviceKind.touch,
                          PointerDeviceKind.mouse,
                          PointerDeviceKind.trackpad,
                        },
                      ),
                      child: PageView.builder(
                        controller: _controller,
                        itemCount: _pageCount,
                        onPageChanged: (i) => setState(() => _page = i),
                        itemBuilder: (context, page) => _buildPage(page),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(width: _gap),
              _Key(
                icon: CupertinoIcons.chevron_right,
                semantics: 'More symbols',
                onTap: () => _goTo((_page + 1) % _pageCount),
              ),
              // Always in reach, whichever page is showing.
              const SizedBox(width: _gap),
              _Key(
                icon: CupertinoIcons.delete_left,
                semantics: 'Delete',
                onTap: widget.onBackspace,
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < _pageCount; i++)
              Semantics(
                button: true,
                label: 'Symbols page ${i + 1} of $_pageCount',
                selected: i == _page,
                excludeSemantics: true,
                child: AppTap(
                  onTap: () => _goTo(i),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: Center(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        curve: Curves.easeOut,
                        width: i == _page ? 16 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: i == _page
                              ? AppColors.textSecondary
                              : AppColors.textMuted.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _Key extends StatelessWidget {
  final String? label;
  final IconData? icon;
  final String semantics;
  final VoidCallback onTap;

  /// Fills the width it is given (a paged key) instead of sizing to its label.
  final bool compact;

  const _Key({
    this.label,
    this.icon,
    required this.semantics,
    required this.onTap,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final text = label == null
        ? null
        : Text(
            label!,
            maxLines: 1,
            style: AppTypography.body.copyWith(
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          );
    return Semantics(
      button: true,
      label: semantics,
      excludeSemantics: true,
      child: AppTap(
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(
            minWidth: compact ? 0 : 44,
            minHeight: 44,
          ),
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(horizontal: compact ? 2 : 12),
          decoration: BoxDecoration(
            color: AppColors.glass,
            borderRadius: BorderRadius.circular(AppRadius.sm + 2),
            border: Border.all(color: AppColors.glassEdge),
          ),
          child: icon != null
              ? Icon(icon, size: 20, color: AppColors.textPrimary)
              : compact
              ? FittedBox(fit: BoxFit.scaleDown, child: text)
              : text,
        ),
      ),
    );
  }
}

// ───────────────────────────── Solution ─────────────────────────────

class ProblemSolutionScreen extends StatefulWidget {
  final String problem;

  /// A solution that already exists (from the AI). Without it the built-in
  /// solver works the problem out.
  final SolveResult? result;

  const ProblemSolutionScreen({super.key, required this.problem, this.result});

  @override
  State<ProblemSolutionScreen> createState() => _ProblemSolutionScreenState();
}

class _ProblemSolutionScreenState extends State<ProblemSolutionScreen> {
  late final SolveResult _result =
      widget.result ?? MathSolver.solve(widget.problem);
  bool _cardSaved = false;

  // "One at a time" mode: steps appear as the student asks for them.
  bool _stepwise = false;
  int _revealed = 1;
  bool _answerShown = false;

  // Asking the AI about a problem the built-in solver cannot do.
  bool _aiBusy = false;
  String? _aiError;

  bool get _showAll => !_stepwise || _answerShown;

  TextStyle get _mono => AppTypography.body.copyWith(
    fontFamily: 'Menlo',
    fontFamilyFallback: const ['Roboto Mono', 'Courier New', 'monospace'],
    fontSize: 15,
    fontWeight: FontWeight.w500,
  );

  void _makeFlashcard() {
    if (_cardSaved) return;
    final r = _result;
    AppScope.read(context).addFlashcard(
      widget.problem.trim(),
      r.answer,
      source: 'Solver · ${r.title}',
    );
    setState(() => _cardSaved = true);
    AppToast.show(context, 'Flashcard saved');
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _result.plainText));
    if (!mounted) return;
    AppToast.show(context, 'Solution copied');
  }

  void _practiceSimilar() {
    final r = _result;
    final seen = <String>{};
    final qs = <McqQuestion>[];
    void add(McqQuestion q) {
      if (seen.add(q.id)) qs.add(q);
    }

    for (final q in QuestionBank.all) {
      if (q.subject == r.subject && q.topic == r.practiceTopic) add(q);
    }
    for (final q in QuestionBank.pick(subject: r.subject, count: 8, seed: 3)) {
      add(q);
    }
    pushFullScreen(
      context,
      McqPracticeScreen(
        title: '${r.practiceTopic} practice',
        questions: qs.take(5).toList(),
      ),
    );
  }

  void _setStepwise(bool on) => setState(() {
    _stepwise = on;
    _revealed = 1;
    _answerShown = false;
  });

  Future<void> _askAi() async {
    final client = QuizServicesScope.read(context).buildAiClient();
    if (client == null) {
      await showAiSettingsSheet(context);
      if (mounted) setState(() {});
      return;
    }
    setState(() {
      _aiBusy = true;
      _aiError = null;
    });
    try {
      final solved = await AiSolver(client).solve(widget.problem.trim());
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(
        CupertinoPageRoute<void>(
          builder: (_) =>
              ProblemSolutionScreen(problem: widget.problem, result: solved),
        ),
      );
    } on SolverException catch (e) {
      if (!mounted) return;
      setState(() {
        _aiBusy = false;
        _aiError = e.message;
      });
    }
  }

  void _check() {
    showAppSheet<void>(
      context,
      title: 'Check my answer',
      builder: (_) => _CheckAnswerSheet(result: _result),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    return AppPage(
      title: 'Solution',
      children: [
        _problemCard(r),
        const SizedBox(height: AppSpacing.standard),
        if (!r.solved) ..._unsupported(r) else ..._solved(r),
      ],
    );
  }

  Widget _problemCard(SolveResult r) {
    return GlassSurface(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: AppSpacing.xs),
                child: Text(
                  'PROBLEM',
                  style: AppTypography.caption.copyWith(
                    letterSpacing: 0.4,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (r.solved) AppPill(r.topic, tone: AppTone.success),
              r.byAi
                  ? const AppPill(
                      'AI',
                      tone: AppTone.info,
                      icon: CupertinoIcons.sparkles,
                    )
                  : const AppPill('Built-in solver'),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(widget.problem.trim(), style: AppTypography.title3),
        ],
      ),
    );
  }

  List<Widget> _unsupported(SolveResult r) {
    return [
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.standard),
        decoration: BoxDecoration(
          color: AppColors.warningBg,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              CupertinoIcons.exclamationmark_circle,
              color: AppColors.amberBadgeText,
              size: 22,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.message,
                    style: AppTypography.headline.copyWith(
                      color: AppColors.amberBadgeText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'The built-in solver handles linear and quadratic equations, derivatives and integrals of polynomials, circles, Pythagoras, simple kinematics, percentages and arithmetic.',
                    style: AppTypography.bodySecondary.copyWith(
                      color: AppColors.amberBadgeText,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      if (widget.problem.trim().isNotEmpty) ..._aiOffer(),
      const SizedBox(height: AppSpacing.xl),
      const _BlockHeader('Try one of these'),
      AppSection(
        children: [
          for (final e in r.suggestions)
            AppRow(
              icon: CupertinoIcons.function,
              title: e,
              chevron: true,
              onTap: () => Navigator.of(context).pushReplacement(
                CupertinoPageRoute<void>(
                  builder: (_) => ProblemSolutionScreen(problem: e),
                ),
              ),
            ),
        ],
      ),
      AppButton(
        label: 'Edit problem',
        style: AppButtonStyle.tinted,
        icon: CupertinoIcons.pencil,
        onPressed: () => Navigator.of(context).maybePop(),
      ),
    ];
  }

  /// What to do next with a problem the built-in solver cannot do.
  List<Widget> _aiOffer() {
    final ready = QuizServicesScope.read(context).aiReady;
    return [
      const SizedBox(height: AppSpacing.standard),
      Text(
        ready
            ? 'AI can work through word problems and topics the built-in solver does not know.'
            : 'Set up AI in settings to solve word problems and other topics.',
        style: AppTypography.bodySecondary,
      ),
      if (_aiError != null) ...[
        const SizedBox(height: AppSpacing.sm),
        Text(
          _aiError!,
          style: AppTypography.bodySecondary.copyWith(
            color: AppColors.errorText,
          ),
        ),
      ],
      const SizedBox(height: AppSpacing.md),
      AppButton(
        label: ready ? 'Solve with AI' : 'Set up AI',
        icon: CupertinoIcons.sparkles,
        loading: _aiBusy,
        onPressed: _aiBusy ? null : _askAi,
      ),
    ];
  }

  List<Widget> _solved(SolveResult r) {
    final lastStep = r.steps.length;
    return [
      Text(r.title, style: AppTypography.title2),
      if (r.byAi) ...[
        const SizedBox(height: AppSpacing.sm),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.warningBg,
            borderRadius: BorderRadius.circular(AppRadius.button),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                CupertinoIcons.exclamationmark_circle,
                size: 18,
                color: AppColors.amberBadgeText,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  'Solved by AI. It can make mistakes, so check the steps.',
                  style: AppTypography.bodySecondary.copyWith(
                    color: AppColors.amberBadgeText,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
      const SizedBox(height: AppSpacing.md),
      AppSegmented<bool>(
        options: const {false: 'All steps', true: 'One at a time'},
        value: _stepwise,
        onChanged: _setStepwise,
      ),
      const SizedBox(height: AppSpacing.md),
      for (var i = 0; i < (_showAll ? lastStep : _revealed); i++) ...[
        _StepCard(index: i + 1, step: r.steps[i], mono: _mono),
        const SizedBox(height: AppSpacing.md),
      ],
      if (!_showAll) ...[
        Text(
          'Try the next step yourself before you reveal it.',
          style: AppTypography.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.md),
        if (_revealed < lastStep)
          AppButton(
            label: 'Show next step ($_revealed of $lastStep shown)',
            icon: CupertinoIcons.arrow_down_circle,
            style: AppButtonStyle.tinted,
            onPressed: () => setState(() => _revealed++),
          )
        else
          AppButton(
            label: 'Show answer',
            icon: CupertinoIcons.checkmark_seal,
            onPressed: () => setState(() => _answerShown = true),
          ),
      ] else ...[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpacing.standard),
          decoration: BoxDecoration(
            color: AppColors.primaryLight,
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(color: AppColors.primary, width: 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    CupertinoIcons.checkmark_seal_fill,
                    size: 18,
                    color: AppColors.primaryDark,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'ANSWER',
                    style: AppTypography.caption.copyWith(
                      letterSpacing: 0.4,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryDark,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                r.answer,
                style: _mono.copyWith(
                  fontSize: 20,
                  color: AppColors.primaryDark,
                ),
              ),
            ],
          ),
        ),
        if (!r.byAi) ...[
          const SizedBox(height: AppSpacing.standard),
          AppButton(
            label: 'Check my answer',
            icon: CupertinoIcons.pencil_circle,
            onPressed: _check,
          ),
        ],
        const SizedBox(height: AppSpacing.xl),
        AppSection(
          children: [
            AppRow(
              icon: CupertinoIcons.rectangle_stack_badge_plus,
              title: _cardSaved ? 'Flashcard saved' : 'Make flashcard',
              subtitle: 'Save the problem and answer to your deck',
              trailing: _cardSaved
                  ? const Icon(
                      CupertinoIcons.checkmark_alt,
                      size: 18,
                      color: AppColors.primary,
                    )
                  : null,
              chevron: !_cardSaved,
              onTap: _cardSaved ? null : _makeFlashcard,
            ),
            if (!r.byAi)
              AppRow(
                icon: CupertinoIcons.arrow_2_circlepath,
                title: 'Practice similar',
                subtitle: 'Quick ${r.practiceTopic.toLowerCase()} questions',
                chevron: true,
                onTap: _practiceSimilar,
              ),
            AppRow(
              icon: CupertinoIcons.doc_on_doc,
              title: 'Copy solution',
              subtitle: 'Copy the steps as plain text',
              chevron: true,
              onTap: _copy,
            ),
          ],
        ),
      ],
    ];
  }
}

class _StepCard extends StatelessWidget {
  final int index;
  final SolveStep step;
  final TextStyle mono;

  const _StepCard({
    required this.index,
    required this.step,
    required this.mono,
  });

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.primaryLight,
              shape: BoxShape.circle,
            ),
            child: Text(
              '$index',
              style: AppTypography.bodySecondary.copyWith(
                fontWeight: FontWeight.w700,
                color: AppColors.primaryDark,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(step.explanation, style: AppTypography.body),
                if (step.expression.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(AppRadius.sm + 2),
                    ),
                    child: Text(step.expression, style: mono),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CheckAnswerSheet extends StatefulWidget {
  final SolveResult result;
  const _CheckAnswerSheet({required this.result});

  @override
  State<_CheckAnswerSheet> createState() => _CheckAnswerSheetState();
}

class _CheckAnswerSheetState extends State<_CheckAnswerSheet> {
  final TextEditingController _c = TextEditingController();
  bool? _correct;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _check() {
    if (_c.text.trim().isEmpty) return;
    setState(() => _correct = widget.result.checkAnswer(_c.text));
  }

  @override
  Widget build(BuildContext context) {
    final ok = _correct;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        AppSpacing.md,
        AppSpacing.standard,
        AppSpacing.standard,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Solve it yourself, then type your answer. Roots can be separated with commas or "or".',
            style: AppTypography.bodySecondary,
          ),
          const SizedBox(height: AppSpacing.md),
          AppTextField(
            controller: _c,
            placeholder: 'Your answer, e.g. x = 4',
            textInputAction: TextInputAction.done,
            onChanged: (_) => setState(() => _correct = null),
            onSubmitted: (_) => _check(),
          ),
          if (ok != null) ...[
            const SizedBox(height: AppSpacing.md),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: ok ? AppColors.successBg : AppColors.errorBg,
                borderRadius: BorderRadius.circular(AppRadius.button),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    ok
                        ? CupertinoIcons.checkmark_circle_fill
                        : CupertinoIcons.xmark_circle_fill,
                    color: ok ? AppColors.primary : AppColors.error,
                    size: 20,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      ok ? 'Correct. Nice work.' : 'Not quite. Compare with the steps above and try again.',
                      style: AppTypography.body.copyWith(
                        fontWeight: FontWeight.w600,
                        color: ok ? AppColors.primaryDark : AppColors.errorText,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.standard),
          AppButton(
            label: 'Check',
            onPressed: _c.text.trim().isEmpty ? null : _check,
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Practice tab ─────────────────────────────

class GenerateMcqsSetupScreen extends StatefulWidget {
  const GenerateMcqsSetupScreen({super.key});

  @override
  State<GenerateMcqsSetupScreen> createState() =>
      _GenerateMcqsSetupScreenState();
}

class _GenerateMcqsSetupScreenState extends State<GenerateMcqsSetupScreen> {
  String? _subject;
  String? _docId;
  int _count = 10;
  int _difficulty = 0; // 0 mixed, 1 easy, 2 medium, 3 hard

  String _source(AppState state) {
    final doc = state.docById(_docId);
    if (doc != null) return doc.title;
    return _subject ?? 'Mixed';
  }

  void _start(AppState state) {
    final diff = _difficulty == 0 ? null : _difficulty;
    final doc = state.docById(_docId);
    final subject = _subject;
    if (subject != null) {
      startSubjectPractice(
        context,
        subject,
        count: _count,
        difficulty: diff,
        title: doc?.title,
      );
      return;
    }
    pushFullScreen(
      context,
      McqPracticeScreen(
        title: '${_source(state)} practice',
        questions: QuestionBank.pick(
          count: _count,
          difficulty: diff,
          seed: state.attempts.length * 7 + _count,
        ),
      ),
    );
  }

  Future<void> _addSubject() async {
    final name = await promptAddSubject(context);
    if (name != null && mounted) {
      setState(() {
        _subject = name;
        _docId = null;
      });
    }
  }

  void _startTopic(AppState state, String topic) {
    final pool = QuestionBank.all.where((q) => q.topic == topic).toList();
    if (pool.isEmpty) return;
    final qs = [for (var i = 0; i < _count; i++) pool[i % pool.length]];
    pushFullScreen(
      context,
      McqPracticeScreen(title: '$topic practice', questions: qs),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final attempts = state.attempts;
    final weak = state.topicAccuracy
        .where((e) => e.value < 100)
        .take(3)
        .toList();

    return AppPage(
      title: 'Practice',
      bottom: _StartPracticeBar(
        count: _count,
        source: _source(state),
        onPressed: () => _start(state),
      ),
      onRefresh: state.refreshAssignments,
      children: [
        const AssignedToYouSection(),
        _StatsCard(state: state),
        const SizedBox(height: AppSpacing.xl),
        AppSection(
          header: 'More ways to study',
          children: [
            AppRow(
              icon: CupertinoIcons.sparkles,
              title: 'Quiz from my files',
              subtitle: state.savedQuizzes.isEmpty
                  ? 'PDF or image · pick count and difficulty'
                  : '${state.savedQuizzes.length} saved quizzes',
              chevron: true,
              onTap: () => pushPage(context, const AiQuizSetupScreen()),
            ),
            AppRow(
              icon: CupertinoIcons.doc_checkmark,
              title: 'Mock test',
              subtitle: 'Timed, exam-style paper',
              chevron: true,
              onTap: () => pushPage(context, const CreateTestScreen()),
            ),
            AppRow(
              icon: CupertinoIcons.square_stack_3d_up,
              title: 'Flashcards',
              subtitle:
                  '${state.flashcards.where((c) => !c.mastered).length} to review',
              chevron: true,
              onTap: () => pushPage(context, const FlashcardsDeckScreen()),
            ),
            AppRow(
              icon: CupertinoIcons.clock,
              title: 'History',
              subtitle: '${attempts.length} attempts recorded',
              chevron: true,
              onTap: () => pushPage(context, const AttemptHistoryScreen()),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),
        if (weak.isNotEmpty) ...[
          AppSection(
            header: 'Quick start · weakest topics',
            children: [
              for (final e in weak)
                AppRow(
                  icon: CupertinoIcons.scope,
                  iconColor: e.value < 50 ? AppColors.error : AppColors.warning,
                  title: e.key,
                  subtitle: 'Accuracy ${e.value}% · tap to practise',
                  chevron: true,
                  onTap: () => _startTopic(state, e.key),
                ),
            ],
          ),
        ],
        _BlockHeader(
          'Subject',
          actionLabel: 'Manage',
          onAction: () => pushPage(context, const SubjectsScreen()),
        ),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            AppChip(
              label: 'Mixed',
              selected: _subject == null,
              onTap: () => setState(() {
                _subject = null;
                _docId = null;
              }),
            ),
            for (final s in state.studySubjects)
              AppChip(
                label: s,
                selected: _subject == s,
                onTap: () => setState(() {
                  _subject = s;
                  _docId = null;
                }),
              ),
            AppChip(
              label: 'Add',
              icon: CupertinoIcons.plus_circle,
              onTap: _addSubject,
            ),
          ],
        ),
        if (_subject != null && state.practicePoolFor(_subject!).isEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            'No practice questions for $_subject yet. Add your notes to the '
            'Library and use “Quiz from my files” to make some.',
            style: AppTypography.caption,
          ),
        ],
        const SizedBox(height: AppSpacing.xl),
        if (state.docs.isNotEmpty)
          AppSection(
            header: 'From my library',
            footer: 'Questions come from the offline bank for the material\'s subject.',
            children: [
              for (final d in state.docs)
                AppRow(
                  icon: CupertinoIcons.doc_text,
                  title: d.title,
                  subtitle: d.subject,
                  subtitleLines: 1,
                  trailing: _docId == d.id
                      ? const Icon(
                          CupertinoIcons.checkmark_alt,
                          size: 20,
                          color: AppColors.primary,
                        )
                      : null,
                  onTap: () => setState(() {
                    if (_docId == d.id) {
                      _docId = null;
                      _subject = null;
                    } else {
                      _docId = d.id;
                      _subject = d.subject;
                    }
                  }),
                ),
            ],
          ),
        AppSection(
          header: 'Questions',
          children: [
            AppRow(
              title: 'Number of questions',
              subtitle: 'Between 3 and 20',
              trailing: AppStepper(
                value: _count,
                min: 3,
                max: 20,
                onChanged: (v) => setState(() => _count = v),
              ),
            ),
          ],
        ),
        const _BlockHeader('Difficulty'),
        AppSegmented<int>(
          options: const {0: 'Mixed', 1: 'Easy', 2: 'Medium', 3: 'Hard'},
          value: _difficulty,
          onChanged: (v) => setState(() => _difficulty = v),
        ),
        const SizedBox(height: AppSpacing.xl),
        const _BlockHeader('Recent attempts'),
        if (attempts.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'Finish a practice set and it will appear here.',
              style: AppTypography.bodySecondary,
            ),
          )
        else
          AppSection(
            children: [
              for (final a in attempts.take(5))
                AppRow(
                  icon: a.kind == AttemptKind.test
                      ? CupertinoIcons.doc_checkmark
                      : CupertinoIcons.bolt,
                  title: a.title,
                  subtitle:
                      '${a.correctCount} of ${a.total} correct · ${_ago(a.date)}',
                  subtitleLines: 1,
                  trailing: AppPill(
                    '${a.percent}%',
                    tone: a.percent >= 75
                        ? AppTone.success
                        : a.percent >= 50
                        ? AppTone.warning
                        : AppTone.danger,
                  ),
                  chevron: true,
                  onTap: () =>
                      pushPage(context, AttemptResultsScreen(attempt: a)),
                ),
            ],
          ),
      ],
    );
  }
}

class _StatsCard extends StatelessWidget {
  final AppState state;
  const _StatsCard({required this.state});

  @override
  Widget build(BuildContext context) {
    final has = state.attempts.isNotEmpty;
    final streak = state.streakDays;
    return GlassSurface(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Row(
        children: [
          const AppIconBadge(icon: CupertinoIcons.chart_bar_alt_fill, size: 40),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  has
                      ? 'Avg score ${state.averageScore}% · streak $streak ${streak == 1 ? 'day' : 'days'}'
                      : 'No practice yet',
                  style: AppTypography.headline,
                ),
                const SizedBox(height: 2),
                Text(
                  has
                      ? '${state.attempts.length} attempts recorded'
                      : 'Start a set to build your stats and streak.',
                  style: AppTypography.bodySecondary,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Practice flow ─────────────────────────────

class McqPracticeScreen extends StatefulWidget {
  final String title;
  final List<McqQuestion> questions;

  const McqPracticeScreen({
    super.key,
    required this.title,
    required this.questions,
  });

  @override
  State<McqPracticeScreen> createState() => _McqPracticeScreenState();
}

class _McqPracticeScreenState extends State<McqPracticeScreen> {
  late final List<int?> _answers = List<int?>.filled(
    widget.questions.length,
    null,
  );
  final Stopwatch _clock = Stopwatch()..start();
  int _index = 0;
  int? _selected;
  bool _checked = false;
  bool _finished = false;

  McqQuestion get _q => widget.questions[_index];
  bool get _isLast => _index == widget.questions.length - 1;

  @override
  void dispose() {
    _clock.stop();
    super.dispose();
  }

  Future<void> _confirmExit() async {
    if (_finished) return;
    final leave = await showAppConfirm(
      context,
      title: 'End this practice set?',
      message: 'Your progress in this set will be lost.',
      confirmLabel: 'End set',
      cancelLabel: 'Keep going',
      destructive: true,
    );
    if (leave && mounted) Navigator.of(context).pop();
  }

  void _select(int i) {
    if (_checked) return;
    if (AppScope.read(context).settings.haptics)
      HapticFeedback.selectionClick();
    setState(() => _selected = i);
  }

  void _check() {
    if (_selected == null || _checked) return;
    setState(() {
      _checked = true;
      _answers[_index] = _selected;
    });
  }

  void _next() {
    if (_isLast) {
      _finish();
      return;
    }
    setState(() {
      _index++;
      _selected = null;
      _checked = false;
    });
  }

  void _skip() {
    if (_checked) return;
    _answers[_index] = null;
    _next();
  }

  void _finish() {
    if (_finished) return;
    _finished = true;
    final state = AppScope.read(context);
    final attempt = QuizAttempt(
      id: state.newId('a'),
      title: widget.title,
      kind: AttemptKind.practice,
      date: DateTime.now(),
      questions: List.of(widget.questions),
      answers: List<int?>.of(_answers),
      durationSeconds: _clock.elapsed.inSeconds,
    );
    state.recordAttempt(attempt);
    Navigator.of(context).pushReplacement(
      CupertinoPageRoute<void>(
        builder: (_) => AttemptResultsScreen(attempt: attempt, fresh: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.questions.length;
    if (total == 0) {
      return AppFlowPage(
        title: widget.title,
        child: AppEmptyState(
          icon: CupertinoIcons.question_circle,
          title: 'No questions available',
          message: 'There is nothing to practise for this selection yet.',
          actionLabel: 'Close',
          onAction: () => Navigator.of(context).maybePop(),
        ),
      );
    }

    final q = _q;
    final progress = (_index + (_checked ? 1 : 0)) / total;
    final correct = _checked && _selected == q.correct;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmExit();
      },
      child: AppFlowPage(
        title: 'Question ${_index + 1} of $total',
        showBackButton: false,
        leading: GlassBackButton(
          icon: CupertinoIcons.xmark,
          label: 'Close practice',
          onPressed: _confirmExit,
          color: AppColors.textPrimary,
        ),
        trailing: _checked
            ? null
            : AppNavTextButton(label: 'Skip', onPressed: _skip),
        bottom: _checked
            ? AppButton(
                label: _isLast ? 'Finish' : 'Next question',
                icon: _isLast
                    ? CupertinoIcons.flag_fill
                    : CupertinoIcons.arrow_right,
                onPressed: _next,
              )
            : AppButton(
                label: 'Check answer',
                onPressed: _selected == null ? null : _check,
              ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.standard,
                AppSpacing.md,
                AppSpacing.standard,
                0,
              ),
              child: Semantics(
                label: 'Progress ${_index + 1} of $total',
                child: AppProgressBar(value: progress),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                key: ValueKey('q$_index'),
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.all(AppSpacing.standard),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    QuestionCard(
                      topic: q.topic,
                      difficulty: switch (q.difficulty) {
                        1 => 'Easy',
                        3 => 'Hard',
                        _ => 'Medium',
                      },
                      text: q.text,
                      options: q.options,
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    for (var i = 0; i < q.options.length; i++) ...[
                      _OptionRow(
                        letter: _letter(i),
                        text: q.options[i],
                        state: _optionState(i, q),
                        onTap: _checked ? null : () => _select(i),
                      ),
                      const SizedBox(height: AppSpacing.sm + 2),
                    ],
                    if (_checked) ...[
                      const SizedBox(height: AppSpacing.sm),
                      _Feedback(correct: correct, explanation: q.explanation),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  _OptState _optionState(int i, McqQuestion q) {
    if (!_checked) {
      return _selected == i ? _OptState.selected : _OptState.idle;
    }
    if (i == q.correct) return _OptState.correct;
    if (i == _selected) return _OptState.wrong;
    return _OptState.dimmed;
  }
}

enum _OptState { idle, selected, correct, wrong, dimmed }

class _OptionRow extends StatelessWidget {
  final String letter;
  final String text;
  final _OptState state;
  final VoidCallback? onTap;

  const _OptionRow({
    required this.letter,
    required this.text,
    required this.state,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final (bg, border, badgeBg, badgeFg, icon) = switch (state) {
      _OptState.idle => (
        AppColors.glass,
        AppColors.glassEdge,
        AppColors.surfaceContainerLow,
        AppColors.textSecondary,
        null,
      ),
      _OptState.selected => (
        AppColors.softMint,
        AppColors.primary,
        AppColors.primary,
        CupertinoColors.white,
        null,
      ),
      _OptState.correct => (
        AppColors.successBg,
        AppColors.primary,
        AppColors.primary,
        CupertinoColors.white,
        CupertinoIcons.checkmark_circle_fill,
      ),
      _OptState.wrong => (
        AppColors.errorBg,
        AppColors.error,
        AppColors.error,
        CupertinoColors.white,
        CupertinoIcons.xmark_circle_fill,
      ),
      _OptState.dimmed => (
        AppColors.glass,
        AppColors.glassEdge,
        AppColors.surfaceContainerLow,
        AppColors.textMuted,
        null,
      ),
    };
    final iconColor = state == _OptState.correct
        ? AppColors.primary
        : AppColors.error;
    return Semantics(
      button: true,
      selected: state == _OptState.selected,
      label: 'Option $letter: $text',
      child: AppTap(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.md,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(AppRadius.button),
            border: Border.all(
              color: border,
              width:
                  state == _OptState.selected ||
                      state == _OptState.correct ||
                      state == _OptState.wrong
                  ? 1.5
                  : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: badgeBg,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  letter,
                  style: AppTypography.bodySecondary.copyWith(
                    fontWeight: FontWeight.w700,
                    color: badgeFg,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  text,
                  style: AppTypography.body.copyWith(
                    color: state == _OptState.dimmed
                        ? AppColors.textMuted
                        : AppColors.textPrimary,
                  ),
                ),
              ),
              if (icon != null) ...[
                const SizedBox(width: AppSpacing.sm),
                Icon(icon, size: 22, color: iconColor),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Feedback extends StatelessWidget {
  final bool correct;
  final String explanation;

  const _Feedback({required this.correct, required this.explanation});

  @override
  Widget build(BuildContext context) {
    final color = correct ? AppColors.primaryDark : AppColors.errorText;
    return GlassSurface(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                correct
                    ? CupertinoIcons.checkmark_circle_fill
                    : CupertinoIcons.xmark_circle_fill,
                size: 20,
                color: correct ? AppColors.primary : AppColors.error,
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                correct ? 'Correct' : 'Not quite',
                style: AppTypography.headline.copyWith(color: color),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text('Explanation', style: AppTypography.caption),
          const SizedBox(height: 2),
          Text(explanation, style: AppTypography.body),
        ],
      ),
    );
  }
}

/// Example chip that ellipsizes instead of overflowing on narrow screens.
class _ExampleChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _ExampleChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) => ConstrainedBox(
        constraints: BoxConstraints(maxWidth: c.maxWidth),
        child: Semantics(
          button: true,
          label: 'Use example $label',
          excludeSemantics: true,
          child: AppTap(
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 36),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.glass,
                borderRadius: BorderRadius.circular(AppRadius.full),
                border: Border.all(color: AppColors.glassEdge),
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.bodySecondary.copyWith(
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-width green call to action: "START PRACTICE" on the left and a white
/// chip on the right summarising the set ("10 Qs • Mixed" with a play glyph).
class _StartPracticeBar extends StatelessWidget {
  final int count;
  final String source;
  final VoidCallback onPressed;

  const _StartPracticeBar({
    required this.count,
    required this.source,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Start practice · $count questions',
      excludeSemantics: true,
      child: AppTap(
        onTap: onPressed,
        child: Container(
          height: 56,
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.xs,
            AppSpacing.xs,
            AppSpacing.xs,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.full),
            gradient: const LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [AppColors.primary, Color(0xFF2ED573)],
            ),
            border: Border.all(color: const Color(0x4DFFFFFF)),
            boxShadow: AppShadows.primaryGlow,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                flex: 4,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'START PRACTICE',
                    maxLines: 1,
                    style: AppTypography.button.copyWith(
                      color: CupertinoColors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                flex: 5,
                child: Container(
                  height: 44,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.standard,
                  ),
                  decoration: BoxDecoration(
                    color: CupertinoColors.white,
                    borderRadius: BorderRadius.circular(AppRadius.full),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          '$count Qs • $source',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.headline.copyWith(
                            color: const Color(0xFF1C1C1E),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Icon(
                        CupertinoIcons.play_fill,
                        size: 16,
                        color: AppColors.primary,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
