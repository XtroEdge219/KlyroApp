import 'package:flutter/cupertino.dart';

import '../../core/data/question_bank.dart';
import '../../core/data/subject_catalog.dart';
import '../../core/services/study_ai.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/ios_widgets.dart';
import 'student_solver_and_mcqs.dart';

// ───────────────────────────── Shared flows ─────────────────────────────

/// Bottom sheet that asks for a subject name. Resolves to the cleaned name, or
/// null when cancelled. [validate] returns the reason a name is not allowed.
/// Tapping one of [suggestions] submits it straight away.
Future<String?> showSubjectNameSheet(
  BuildContext context, {
  required String title,
  required String actionLabel,
  required String? Function(String raw) validate,
  String initial = '',
  List<String> suggestions = const [],
}) {
  return showAppSheet<String>(
    context,
    title: title,
    doneLabel: 'Cancel',
    builder: (_) => _SubjectNameForm(
      actionLabel: actionLabel,
      validate: validate,
      initial: initial,
      suggestions: suggestions,
    ),
  );
}

class _SubjectNameForm extends StatefulWidget {
  final String actionLabel;
  final String? Function(String raw) validate;
  final String initial;
  final List<String> suggestions;

  const _SubjectNameForm({
    required this.actionLabel,
    required this.validate,
    required this.initial,
    required this.suggestions,
  });

  @override
  State<_SubjectNameForm> createState() => _SubjectNameFormState();
}

class _SubjectNameFormState extends State<_SubjectNameForm> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initial,
  );
  bool _tried = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// Errors appear once there is something to judge, or after a tap on the
  /// button with an empty field.
  String? get _error {
    final raw = _name.text;
    if (raw.trim().isEmpty && !_tried) return null;
    return widget.validate(raw);
  }

  void _submit([String? value]) {
    final raw = value ?? _name.text;
    if (widget.validate(raw) != null) {
      // Show the reason next to the name that was refused.
      if (value != null) _name.text = value;
      setState(() => _tried = true);
      return;
    }
    Navigator.of(context).pop(SubjectCatalog.clean(raw));
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppTextField(
            label: 'Subject name',
            placeholder: 'e.g. Organic Chemistry',
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            errorText: _error,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit(),
          ),
          if (widget.suggestions.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.standard),
            Text(
              'SUGGESTIONS',
              style: AppTypography.caption.copyWith(
                letterSpacing: 0.4,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final s in widget.suggestions)
                  AppChip(
                    label: s,
                    icon: CupertinoIcons.plus,
                    onTap: () => _submit(s),
                  ),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          AppButton(label: widget.actionLabel, onPressed: _submit),
        ],
      ),
    );
  }
}

/// Asks for a new subject and adds it to the student's list. Returns the
/// stored name, or null when cancelled.
Future<String?> promptAddSubject(BuildContext context) async {
  final state = AppScope.read(context);
  final raw = await showSubjectNameSheet(
    context,
    title: 'New subject',
    actionLabel: 'Add subject',
    validate: (s) => state.subjectError(s),
    suggestions: SubjectCatalog.remainingSuggestions(
      state.mySubjects,
    ).take(8).toList(),
  );
  if (raw == null) return null;
  final name = state.addSubject(raw);
  if (name != null && context.mounted) AppToast.show(context, 'Added $name');
  return name;
}

/// Lets the student choose one of their subjects, or add a new one. Resolves to
/// the chosen name, or null when cancelled.
Future<String?> pickSubject(
  BuildContext context, {
  String title = 'Subject',
  String? current,
}) async {
  final state = AppScope.read(context);
  final names = state.mySubjects;
  final i = await showAppActionSheet(
    context,
    title: title,
    message: names.isEmpty ? 'You have not added any subjects yet.' : null,
    actions: [...names, 'New subject…'],
    selected: current == null
        ? null
        : names.indexWhere((s) => SubjectCatalog.same(s, current)) < 0
        ? null
        : names.indexWhere((s) => SubjectCatalog.same(s, current)),
  );
  if (i == null || !context.mounted) return null;
  if (i < names.length) return names[i];
  return promptAddSubject(context);
}

/// Starts a practice set for [subject] from the offline bank plus the
/// student's own saved quizzes. Subjects without any questions get an
/// explanation instead of a set of unrelated ones.
void startSubjectPractice(
  BuildContext context,
  String subject, {
  int count = 10,
  int? difficulty,
  String? title,
}) {
  final state = AppScope.read(context);
  final pool = state.practicePoolFor(subject);
  if (pool.isEmpty) {
    showAppAlert(
      context,
      title: 'No questions for $subject yet',
      message:
          'The offline question bank does not cover $subject. Add your notes '
          'to the Library, then use “Quiz from my files” on the Practice tab '
          'to make questions from them.',
    );
    return;
  }
  // Without a bank, repeating the same few questions would not help.
  final n = SubjectCatalog.hasBank(subject)
      ? count
      : count > pool.length
      ? pool.length
      : count;
  pushFullScreen(
    context,
    McqPracticeScreen(
      title: title ?? '$subject practice',
      questions: QuestionBank.pickFrom(
        pool,
        count: n,
        difficulty: difficulty,
        seed: state.attempts.length * 7 + n,
      ),
    ),
  );
}

// ───────────────────────────── My subjects ─────────────────────────────

class SubjectsScreen extends StatelessWidget {
  const SubjectsScreen({super.key});

  String _detail(AppState state, String subject) {
    final docs = state.docCountFor(subject);
    final questions = state.practicePoolFor(subject).length;
    final parts = [
      if (docs > 0) StudyFormat.plural(docs, 'material'),
      if (questions > 0) StudyFormat.plural(questions, 'practice question'),
    ];
    return parts.isEmpty
        ? 'Nothing yet · add material to start studying it'
        : parts.join(' · ');
  }

  Future<void> _rename(BuildContext context, String subject) async {
    final state = AppScope.read(context);
    final raw = await showSubjectNameSheet(
      context,
      title: 'Rename subject',
      actionLabel: 'Save',
      initial: subject,
      validate: (s) => state.subjectError(s, except: subject),
    );
    if (raw == null || !context.mounted) return;
    final name = state.renameSubject(subject, raw);
    if (name != null && name != subject) {
      AppToast.show(context, 'Renamed to $name');
    }
  }

  Future<void> _remove(BuildContext context, String subject) async {
    final state = AppScope.read(context);
    final docs = state.docCountFor(subject);
    final ok = await showAppConfirm(
      context,
      title: 'Remove “$subject”?',
      message: docs > 0
          ? 'Your ${StudyFormat.plural(docs, 'item')} in the library stay '
                'where they are. You can add $subject back any time.'
          : 'You can add $subject back any time.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    state.removeSubject(subject);
    AppToast.show(context, 'Removed $subject');
  }

  Future<void> _actions(BuildContext context, String subject) async {
    final i = await showAppActionSheet(
      context,
      title: subject,
      actions: const ['Practice', 'Rename', 'Remove'],
      destructive: const {2},
    );
    if (i == null || !context.mounted) return;
    switch (i) {
      case 0:
        startSubjectPractice(context, subject);
      case 1:
        await _rename(context, subject);
      case 2:
        await _remove(context, subject);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final mine = state.mySubjects;
    final room = SubjectCatalog.maxSubjects - mine.length;
    final ideas = SubjectCatalog.remainingSuggestions(mine);

    return AppPage(
      title: 'My subjects',
      previousPageTitle: 'Profile',
      trailing: AppNavIconButton(
        icon: CupertinoIcons.add_circled_solid,
        semanticLabel: 'Add subject',
        onPressed: room > 0
            ? () => promptAddSubject(context)
            : () => showAppAlert(
                context,
                title: 'Subject limit reached',
                message:
                    'You can keep up to ${SubjectCatalog.maxSubjects} '
                    'subjects. Remove one to add another.',
              ),
      ),
      children: [
        Text(
          'Practice, mock tests and your library are organised by these '
          'subjects.',
          style: AppTypography.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.xl),
        if (mine.isEmpty)
          AppEmptyState(
            icon: CupertinoIcons.book,
            title: 'No subjects yet',
            message:
                'Add the subjects you study. Until you do, practice shows the '
                'built-in ones: ${QuestionBank.subjects.join(', ')}.',
            actionLabel: 'Add a subject',
            onAction: () => promptAddSubject(context),
          )
        else
          AppSection(
            header: 'Your subjects',
            footer:
                'Tap a subject to practise, rename or remove it. '
                '${mine.length} of ${SubjectCatalog.maxSubjects}.',
            children: [
              for (final s in mine)
                AppRow(
                  icon: SubjectCatalog.hasBank(s)
                      ? CupertinoIcons.book_fill
                      : CupertinoIcons.book,
                  title: s,
                  subtitle: _detail(state, s),
                  subtitleLines: 1,
                  chevron: true,
                  onTap: () => _actions(context, s),
                ),
            ],
          ),
        if (ideas.isNotEmpty && room > 0) ...[
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: AppSpacing.sm),
            child: Text(
              'ADD A SUBJECT',
              style: AppTypography.caption.copyWith(
                letterSpacing: 0.4,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final s in ideas.take(12))
                AppChip(
                  label: s,
                  icon: CupertinoIcons.plus,
                  onTap: () {
                    final name = state.addSubject(s);
                    if (name != null) AppToast.show(context, 'Added $name');
                  },
                ),
              AppChip(
                label: 'Other…',
                icon: CupertinoIcons.pencil,
                onTap: () => promptAddSubject(context),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            'Subjects with a filled book icon have offline practice '
            'questions. For any other subject, add your notes to the Library '
            'and practise from them.',
            style: AppTypography.caption,
          ),
        ],
      ],
    );
  }
}
