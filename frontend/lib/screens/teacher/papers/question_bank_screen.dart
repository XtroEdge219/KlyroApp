import 'package:flutter/cupertino.dart';

import '../../../core/services/papers/duplicates.dart';
import '../../../core/services/papers/question_models.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ios_widgets.dart';
import '../../shared/question_widgets.dart';
import 'ai_question_generator_screen.dart';
import 'question_editor_screen.dart';

/// Opens the bank to pick questions for a paper. Returns the picked ones.
Future<List<QuestionItem>?> pickFromBank(
  BuildContext context, {
  String subject = '',
  List<QuestionItem> inPaper = const [],
}) => pushPage<List<QuestionItem>>(
  context,
  QuestionBankScreen(pick: true, subject: subject, inPaper: inPaper),
);

const _none = '(No chapter)';
const _noTopic = 'Other questions';

/// The teacher's question bank, organised subject → chapter → topic, with
/// type, difficulty and text filters. In [pick] mode questions are ticked and
/// returned to the paper builder.
class QuestionBankScreen extends StatefulWidget {
  final bool pick;

  /// Subject selected on open (when the bank has it).
  final String subject;

  /// Questions already in the paper (marked "In paper" while picking).
  final List<QuestionItem> inPaper;

  const QuestionBankScreen({
    super.key,
    this.pick = false,
    this.subject = '',
    this.inPaper = const [],
  });

  @override
  State<QuestionBankScreen> createState() => _QuestionBankScreenState();
}

class _QuestionBankScreenState extends State<QuestionBankScreen> {
  String? _subject;
  String? _chapter;
  QuestionType? _type;
  int? _difficulty;
  final _search = TextEditingController();
  final Set<String> _picked = {};

  @override
  void initState() {
    super.initState();
    final bank = AppScope.read(context).bank;
    final match = _subjects(bank).where(
      (s) => s.toLowerCase() == widget.subject.trim().toLowerCase(),
    );
    if (match.isNotEmpty) _subject = match.first;
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static String _subjectOf(QuestionItem q) =>
      q.subject.trim().isEmpty ? 'General' : q.subject.trim();
  static String _chapterOf(QuestionItem q) =>
      q.chapter.trim().isEmpty ? _none : q.chapter.trim();
  static String _topicOf(QuestionItem q) =>
      q.topic.trim().isEmpty ? _noTopic : q.topic.trim();

  static List<String> _subjects(List<QuestionItem> bank) =>
      ({for (final q in bank) _subjectOf(q)}.toList()..sort());

  QuestionDefaults get _defaults => QuestionDefaults(
    subject: _subject ?? widget.subject,
    chapter: _chapter == null || _chapter == _none ? '' : _chapter!,
  );

  Future<void> _add() async {
    final state = AppScope.read(context);
    final pick = await showAppActionSheet(
      context,
      title: 'Add to the bank',
      actions: const ['Write a question', 'Generate with AI'],
    );
    if (pick == null || !mounted) return;
    if (pick == 0) {
      final q = await editQuestion(context, defaults: _defaults);
      if (q == null || !mounted) return;
      final twin = DuplicateDetector.findIn(q, state.bank);
      if (twin != null) {
        final keep = await showAppConfirm(
          context,
          title: 'A similar question is in the bank',
          message: '“${twin.text}”',
          confirmLabel: 'Save anyway',
        );
        if (!keep || !mounted) return;
      }
      state.saveToBank([q]);
      AppToast.show(context, 'Saved to the bank');
    } else {
      final got = await generateQuestions(
        context,
        defaults: _defaults,
        existing: state.bank,
        addLabel: 'Save to bank',
      );
      if (got == null || got.isEmpty || !mounted) return;
      state.saveToBank(got);
      AppToast.show(context, '${got.length} questions saved to the bank');
    }
  }

  Future<void> _menu(QuestionItem q) async {
    final state = AppScope.read(context);
    final pick = await showAppActionSheet(
      context,
      actions: const ['Edit', 'Delete'],
      destructive: const {1},
    );
    if (pick == null || !mounted) return;
    if (pick == 0) {
      final edited = await editQuestion(context, initial: q);
      if (edited != null && mounted) state.saveToBank([edited]);
    } else {
      final ok = await showAppConfirm(
        context,
        title: 'Delete this question?',
        message: 'Papers that already use it keep their copy.',
        confirmLabel: 'Delete',
        destructive: true,
      );
      if (ok && mounted) state.deleteFromBank([q.id]);
    }
  }

  Future<void> _duplicates() async {
    final state = AppScope.read(context);
    final groups = DuplicateDetector.groups(state.bank);
    if (groups.isEmpty) {
      await showAppAlert(
        context,
        title: 'No duplicates',
        message: 'Every question in the bank is different.',
      );
      return;
    }
    final extra = groups.fold<int>(0, (s, g) => s + g.length - 1);
    final ok = await showAppConfirm(
      context,
      title: '$extra repeated question${extra == 1 ? '' : 's'}',
      message:
          '${groups.length} question${groups.length == 1 ? ' appears' : 's appear'} '
          'more than once (same or nearly the same wording). Keep the first of '
          'each and delete the repeats?',
      confirmLabel: 'Delete repeats',
      destructive: true,
    );
    if (!ok || !mounted) return;
    state.deleteFromBank([
      for (final g in groups)
        for (final q in g.skip(1)) q.id,
    ]);
    AppToast.show(context, '$extra repeats deleted');
  }

  @override
  Widget build(BuildContext context) {
    final bank = AppScope.of(context).bank;
    final subjects = _subjects(bank);
    if (_subject != null && !subjects.contains(_subject)) _subject = null;
    final inSubject = [
      for (final q in bank)
        if (_subject == null || _subjectOf(q) == _subject) q,
    ];
    final chapters = {for (final q in inSubject) _chapterOf(q)}.toList()..sort();
    if (_chapter != null && !chapters.contains(_chapter)) _chapter = null;
    final query = _search.text.trim().toLowerCase();
    final shown = [
      for (final q in inSubject)
        if ((_chapter == null || _chapterOf(q) == _chapter) &&
            (_type == null || q.type == _type) &&
            (_difficulty == null || q.difficulty == _difficulty) &&
            (query.isEmpty ||
                q.text.toLowerCase().contains(query) ||
                q.topic.toLowerCase().contains(query)))
          q,
    ];

    // subject → chapter → topic
    final tree = <String, Map<String, Map<String, List<QuestionItem>>>>{};
    for (final q in shown) {
      tree
          .putIfAbsent(_subjectOf(q), () => {})
          .putIfAbsent(_chapterOf(q), () => {})
          .putIfAbsent(_topicOf(q), () => [])
          .add(q);
    }
    final pickedItems = [
      for (final q in bank)
        if (_picked.contains(q.id)) q,
    ];
    var number = 0;

    return AppPage(
      title: widget.pick ? 'Pick questions' : 'Question bank',
      largeTitle: !widget.pick,
      trailing: widget.pick
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppNavIconButton(
                  icon: CupertinoIcons.square_on_square,
                  semanticLabel: 'Find duplicates',
                  onPressed: bank.isEmpty ? null : _duplicates,
                ),
                AppNavIconButton(
                  icon: CupertinoIcons.add,
                  semanticLabel: 'Add questions',
                  onPressed: _add,
                ),
              ],
            ),
      bottom: widget.pick
          ? AppButton(
              label: _picked.isEmpty
                  ? 'Tick questions to add'
                  : 'Add ${_picked.length} to paper',
              icon: CupertinoIcons.plus,
              onPressed: _picked.isEmpty
                  ? null
                  : () => Navigator.of(context).pop(pickedItems),
            )
          : null,
      children: [
        if (bank.isEmpty)
          AppEmptyState(
            icon: CupertinoIcons.archivebox,
            title: 'Your bank is empty',
            message:
                'Save questions here to reuse them across papers. Write them '
                'yourself, generate them with AI, or save them from a paper.',
            actionLabel: widget.pick ? null : 'Add questions',
            onAction: widget.pick ? null : _add,
          )
        else ...[
          AppTextField(
            placeholder: 'Search questions or topics',
            controller: _search,
            prefix: Icon(
              CupertinoIcons.search,
              size: 18,
              color: AppColors.textMuted,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: AppSpacing.md),
          _chips<String?>(
            values: [null, ...subjects],
            label: (s) => s ?? 'All subjects',
            selected: _subject,
            onTap: (s) => setState(() {
              _subject = s;
              _chapter = null;
            }),
          ),
          if (_subject != null && chapters.length > 1) ...[
            const SizedBox(height: AppSpacing.sm),
            _chips<String?>(
              values: [null, ...chapters],
              label: (c) => c ?? 'All chapters',
              selected: _chapter,
              onTap: (c) => setState(() => _chapter = c),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          _chips<int?>(
            values: const [null, 1, 2, 3],
            label: (d) => d == null ? 'Any difficulty' : difficultyName(d),
            selected: _difficulty,
            onTap: (d) => setState(() => _difficulty = d),
          ),
          const SizedBox(height: AppSpacing.md),
          QuestionTypeFilter(
            items: inSubject,
            value: _type,
            onChanged: (t) => setState(() => _type = t),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            '${shown.length} of ${bank.length} questions',
            style: AppTypography.caption,
          ),
          const SizedBox(height: AppSpacing.md),
          if (shown.isEmpty)
            const AppEmptyState(
              icon: CupertinoIcons.search,
              title: 'No matching questions',
              message: 'Clear a filter or search for something else.',
            ),
          for (final subject in tree.keys.toList()..sort())
            for (final chapter in tree[subject]!.keys.toList()..sort()) ...[
              Padding(
                padding: const EdgeInsets.only(
                  top: AppSpacing.sm,
                  bottom: AppSpacing.sm,
                ),
                child: Semantics(
                  header: true,
                  child: Text(
                    chapter == _none ? subject : '$subject › $chapter',
                    style: AppTypography.title3,
                  ),
                ),
              ),
              for (final topic in tree[subject]![chapter]!.keys.toList()..sort()) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Text(
                    '${topic.toUpperCase()} · ${tree[subject]![chapter]![topic]!.length}',
                    style: AppTypography.caption.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                for (final q in tree[subject]![chapter]![topic]!)
                  QuestionView(
                    key: ValueKey(q.id),
                    number: ++number,
                    q: q,
                    reveal: true,
                    pills: [
                      if (widget.pick &&
                          DuplicateDetector.findIn(q, widget.inPaper) != null)
                        const AppPill('In paper', tone: AppTone.warning),
                      if (q.fromAi) const AppPill('AI'),
                    ],
                    trailing: widget.pick
                        ? _PickBox(
                            value: _picked.contains(q.id),
                            onChanged: (v) => setState(() {
                              if (v) {
                                _picked.add(q.id);
                              } else {
                                _picked.remove(q.id);
                              }
                            }),
                          )
                        : AppNavIconButton(
                            icon: CupertinoIcons.ellipsis,
                            semanticLabel: 'Question options',
                            onPressed: () => _menu(q),
                          ),
                    children: [
                      if (!q.isMcq && q.answer.isNotEmpty)
                        AnswerPanel(label: 'Model answer', text: q.answer),
                    ],
                  ),
              ],
            ],
        ],
        const SizedBox(height: AppSpacing.xl),
      ],
    );
  }

  Widget _chips<T>({
    required List<T> values,
    required String Function(T) label,
    required T selected,
    required ValueChanged<T> onTap,
  }) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final v in values) ...[
          AppChip(
            label: label(v),
            selected: v == selected,
            onTap: () => onTap(v),
          ),
          const SizedBox(width: AppSpacing.sm),
        ],
      ],
    ),
  );
}

class _PickBox extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  const _PickBox({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      checked: value,
      button: true,
      label: 'Pick',
      excludeSemantics: true,
      child: AppTap(
        onTap: () => onChanged(!value),
        child: SizedBox(
          width: 44,
          height: 32,
          child: Align(
            alignment: Alignment.topRight,
            child: Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: value ? AppColors.primary : null,
                border: value
                    ? null
                    : Border.all(color: AppColors.textMuted, width: 1.5),
              ),
              child: value
                  ? const Icon(
                      CupertinoIcons.checkmark_alt,
                      size: 16,
                      color: CupertinoColors.white,
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
