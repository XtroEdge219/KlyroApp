import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:studybuddy/core/services/library/auto_practice_quiz.dart';
import 'package:studybuddy/core/services/library/material_ingest.dart';
import 'package:studybuddy/core/services/library/scan_camera.dart';
import 'package:studybuddy/core/services/library/scan_session.dart';
import 'package:studybuddy/core/services/permissions/device_permissions.dart';
import 'package:studybuddy/core/services/quiz/quiz_services.dart';
import 'package:studybuddy/core/services/quiz/quiz_source_file.dart';
import 'package:studybuddy/core/services/quiz/text_extraction.dart';
import 'package:studybuddy/core/services/study_ai.dart';
import 'package:studybuddy/core/services/quiz/quiz_pipeline.dart';
import 'package:studybuddy/core/services/subscription/plan_catalog.dart';
import 'package:studybuddy/core/services/subscription/subscription_backend.dart' show UploadSpec;
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/data/subject_catalog.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/core/widgets/glass.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';
import 'package:studybuddy/core/widgets/app_loader.dart';
import 'package:studybuddy/models/models.dart';
import 'package:studybuddy/screens/shared/permission_prompts.dart';
import 'package:studybuddy/screens/shared/subscription_screens.dart';
import 'package:studybuddy/screens/student/ai_quiz/ai_quiz_from_material_screen.dart';
import 'package:studybuddy/screens/student/ai_quiz/ai_quiz_play_screen.dart';
import 'package:studybuddy/screens/student/scan_review_screen.dart';
import 'package:studybuddy/screens/student/student_home_and_chat.dart';
import 'package:studybuddy/screens/student/student_solver_and_mcqs.dart';
import 'package:studybuddy/screens/student/student_tests_and_profile.dart';
import 'package:studybuddy/screens/student/subjects_screen.dart';

// ───────────────────────────── Library ─────────────────────────────

class MyLibraryScreen extends StatefulWidget {
  const MyLibraryScreen({super.key});

  @override
  State<MyLibraryScreen> createState() => _MyLibraryScreenState();
}

class _MyLibraryScreenState extends State<MyLibraryScreen> {
  final TextEditingController _search = TextEditingController();
  String? _subject; // null = All

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(LibraryDoc d, String q) {
    if (q.isEmpty) return true;
    final hay = '${d.title} ${d.subject} ${d.topics.join(' ')}'.toLowerCase();
    return hay.contains(q);
  }

  void _openChat(LibraryDoc d) =>
      pushFullScreen(context, AiStudyChatScreen(docId: d.id));

  void _upload([UploadSource source = UploadSource.files]) =>
      pushPage(context, UploadMaterialScreen(initialSource: source));

  Future<bool> _confirmDelete(LibraryDoc d) {
    return showAppConfirm(
      context,
      title: 'Delete “${d.title}”?',
      message: 'This removes the document and its chat history. This cannot be undone.',
      confirmLabel: 'Delete',
      destructive: true,
    );
  }

  Future<void> _delete(LibraryDoc d) async {
    final ok = await _confirmDelete(d);
    if (!ok || !mounted) return;
    AppScope.read(context).removeDoc(d.id);
    AppToast.show(context, 'Document deleted');
  }

  void _makeFlashcards(LibraryDoc d) {
    final state = AppScope.read(context);
    final added = addStudyFlashcards(
      state,
      StudyAi.flashcardsForDoc(d),
      source: d.title,
    );
    showStudyActionToast(
      context,
      added == 0
          ? 'Those flashcards are already in your deck'
          : '${StudyFormat.plural(added, 'flashcard')} added',
      actionLabel: 'View',
      onAction: () => pushPage(context, const FlashcardsDeckScreen()),
    );
  }

  Future<void> _actions(LibraryDoc d) async {
    final i = await showAppActionSheet(
      context,
      title: d.title,
      actions: const [
        'Open chat',
        'Make flashcards',
        'Change subject',
        'Delete',
      ],
      destructive: const {3},
    );
    if (i == null || !mounted) return;
    switch (i) {
      case 0:
        _openChat(d);
      case 1:
        _makeFlashcards(d);
      case 2:
        await _changeSubject(d);
      case 3:
        await _delete(d);
    }
  }

  Future<void> _changeSubject(LibraryDoc d) async {
    final subject = await pickSubject(
      context,
      title: 'Subject for “${d.title}”',
      current: d.subject,
    );
    if (subject == null || !mounted) return;
    AppScope.read(context).setDocSubject(d.id, subject);
    AppToast.show(context, 'Moved to $subject');
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final docs = state.docs;
    final subjects = {for (final d in docs) d.subject}.toList()..sort();
    final subject = subjects.contains(_subject) ? _subject : null;
    final q = _search.text.trim().toLowerCase();
    final shown = [
      for (final d in docs)
        if ((subject == null || d.subject == subject) && _matches(d, q)) d,
    ];
    final pages = shown.fold<int>(0, (s, d) => s + d.pages);

    return AppPage(
      title: 'Library',
      trailing: AppNavIconButton(
        icon: CupertinoIcons.add_circled_solid,
        semanticLabel: 'Add material',
        onPressed: _upload,
      ),
      children: [
        if (docs.isEmpty)
          _LibraryEmpty(onAdd: _upload)
        else ...[
          CupertinoSearchTextField(
            controller: _search,
            backgroundColor: AppColors.glassStrong,
            borderRadius: BorderRadius.circular(AppRadius.input),
            placeholder: 'Search title, subject or topic',
            style: AppTypography.body.copyWith(fontSize: 16),
            placeholderStyle: AppTypography.body.copyWith(
              fontSize: 16,
              color: AppColors.textMuted,
            ),
            onChanged: (_) => setState(() {}),
            onSuffixTap: () {
              _search.clear();
              setState(() {});
            },
          ),
          if (subjects.length > 1) ...[
            const SizedBox(height: AppSpacing.md),
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  AppChip(
                    label: 'All',
                    selected: subject == null,
                    onTap: () => setState(() => _subject = null),
                  ),
                  for (final s in subjects) ...[
                    const SizedBox(width: AppSpacing.sm),
                    AppChip(
                      label: s,
                      selected: subject == s,
                      onTap: () => setState(() => _subject = s),
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.standard),
          if (shown.isEmpty)
            AppEmptyState(
              icon: CupertinoIcons.search,
              title: 'No matches',
              message: q.isEmpty
                  ? 'You have no documents in this subject yet.'
                  : 'Nothing in your library matches “${_search.text.trim()}”.',
              actionLabel: 'Clear filters',
              onAction: () => setState(() {
                _search.clear();
                _subject = null;
              }),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: AppSpacing.sm),
              child: Text(
                '${StudyFormat.plural(shown.length, 'document')} · ${StudyFormat.plural(pages, 'page')}',
                style: AppTypography.caption,
              ),
            ),
            for (final d in shown)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: Dismissible(
                  key: ValueKey('doc-${d.id}'),
                  direction: DismissDirection.endToStart,
                  confirmDismiss: (_) => _confirmDelete(d),
                  onDismissed: (_) {
                    AppScope.read(context).removeDoc(d.id);
                    AppToast.show(context, 'Document deleted');
                  },
                  background: Container(
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: AppSpacing.xl),
                    decoration: BoxDecoration(
                      color: AppColors.error,
                      borderRadius: BorderRadius.circular(AppRadius.card),
                    ),
                    child: const Icon(
                      CupertinoIcons.trash,
                      color: CupertinoColors.white,
                      size: 22,
                    ),
                  ),
                  child: _DocTile(
                    doc: d,
                    messages: state.chatFor(d.id).length,
                    onOpen: () => _openChat(d),
                    onMore: () => _actions(d),
                  ),
                ),
              ),
          ],
        ],
      ],
    );
  }
}

/// First-run state of the library: what it's for, one obvious primary action,
/// and a shortcut into each import source.
class _LibraryEmpty extends StatelessWidget {
  final ValueChanged<UploadSource> onAdd;
  const _LibraryEmpty({required this.onAdd});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Center(child: _SourceStackArt()),
          const SizedBox(height: AppSpacing.xl),
          Text(
            'Your library is empty',
            style: AppTypography.title2,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpacing.sm),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Text(
              'Add your notes once, then chat with them, make flashcards and practise from them.',
              style: AppTypography.bodySecondary,
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          _AddMaterialButton(onTap: () => onAdd(UploadSource.files)),
          const SizedBox(height: AppSpacing.xl),
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: AppSpacing.md),
            child: Text('OR START FROM', style: AppTypography.footnote),
          ),
          Row(
            children: [
              Expanded(
                child: _SourceTile(
                  icon: CupertinoIcons.doc_richtext,
                  title: 'Files',
                  hint: 'PDF or photo',
                  onTap: () => onAdd(UploadSource.files),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: _SourceTile(
                  icon: CupertinoIcons.camera,
                  title: 'Scan',
                  hint: 'Use the camera',
                  onTap: () => onAdd(UploadSource.scan),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: _SourceTile(
                  icon: CupertinoIcons.doc_plaintext,
                  title: 'Paste text',
                  hint: 'Notes or outline',
                  onTap: () => onAdd(UploadSource.text),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: _SourceTile(
                  icon: CupertinoIcons.link,
                  title: 'Web link',
                  hint: 'Articles & pages',
                  onTap: () => onAdd(UploadSource.link),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Primary call to action: dark emerald so the white label stays AA, a leading
/// "+" badge and a trailing arrow chip.
class _AddMaterialButton extends StatelessWidget {
  final VoidCallback onTap;
  const _AddMaterialButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(AppRadius.sheet));
    return Semantics(
      button: true,
      label: 'Add material',
      excludeSemantics: true,
      onTap: onTap,
      child: AppTap(
        onTap: onTap,
        pressedOpacity: 0.85,
        child: Container(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.md,
            AppSpacing.md,
            AppSpacing.md,
          ),
          decoration: BoxDecoration(
            borderRadius: radius,
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [AppColors.primaryContainer, AppColors.stitchPrimary],
            ),
            border: Border.all(
              color: CupertinoColors.white.withValues(alpha: 0.22),
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.stitchPrimary.withValues(alpha: 0.32),
                offset: const Offset(0, 10),
                blurRadius: 24,
                spreadRadius: -8,
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: CupertinoColors.white.withValues(alpha: 0.18),
                ),
                child: const Icon(
                  CupertinoIcons.plus,
                  size: 22,
                  color: CupertinoColors.white,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Add material',
                      style: AppTypography.headline.copyWith(
                        color: CupertinoColors.white,
                        fontSize: 17,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'PDFs, photos, notes and web links',
                      style: AppTypography.caption.copyWith(
                        color: CupertinoColors.white.withValues(alpha: 0.88),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Container(
                width: 36,
                height: 36,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: CupertinoColors.white,
                ),
                child: const Icon(
                  CupertinoIcons.arrow_right,
                  size: 18,
                  color: AppColors.stitchPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String hint;
  final VoidCallback onTap;

  const _SourceTile({
    required this.icon,
    required this.title,
    required this.hint,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$title, $hint',
      excludeSemantics: true,
      onTap: onTap,
      child: AppTap(
        onTap: onTap,
        child: GlassSurface(
          radius: AppRadius.lg,
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(AppRadius.input - 4),
                ),
                child: Icon(icon, size: 18, color: AppColors.primaryDark),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppTypography.headline.copyWith(fontSize: 15),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      hint,
                      style: AppTypography.caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Three fanned sheets — a photo, a link and the front document — standing in
/// for "things you can add". Built from theme tokens, so it follows dark mode.
class _SourceStackArt extends StatelessWidget {
  const _SourceStackArt();

  Widget _sheet({
    required double angle,
    required Offset shift,
    required IconData icon,
    required Color tint,
    required Color ink,
    bool front = false,
  }) {
    return Transform.translate(
      offset: shift,
      child: Transform.rotate(
        angle: angle,
        child: Container(
          width: 84,
          height: 104,
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: front ? AppColors.surface : tint,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: AppColors.glassBorder),
            boxShadow: AppShadows.glass,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Align(
                alignment: angle > 0
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: Icon(icon, size: front ? 24 : 20, color: ink),
              ),
              if (front) ...[
                const SizedBox(height: AppSpacing.md),
                for (final w in const [1.0, 0.8, 0.55]) ...[
                  FractionallySizedBox(
                    widthFactor: w,
                    child: Container(
                      height: 5,
                      decoration: BoxDecoration(
                        color: AppColors.inkMedium,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                  const SizedBox(height: 7),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox(
        width: 248,
        height: 124,
        child: Stack(
          alignment: Alignment.center,
          children: [
            _sheet(
              angle: -0.2,
              shift: const Offset(-74, 6),
              icon: CupertinoIcons.photo,
              tint: AppColors.infoBg,
              ink: AppColors.blueBadgeText,
            ),
            _sheet(
              angle: 0.2,
              shift: const Offset(74, 6),
              icon: CupertinoIcons.link,
              tint: AppColors.amberBadgeBg,
              ink: AppColors.amberBadgeText,
            ),
            _sheet(
              angle: 0,
              shift: const Offset(0, -4),
              icon: CupertinoIcons.doc_text_fill,
              tint: AppColors.surface,
              ink: AppColors.primary,
              front: true,
            ),
          ],
        ),
      ),
    );
  }
}

class _DocTile extends StatelessWidget {
  final LibraryDoc doc;
  final int messages;
  final VoidCallback onOpen;
  final VoidCallback onMore;

  const _DocTile({
    required this.doc,
    required this.messages,
    required this.onOpen,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onLongPress: onMore,
      child: AppTap(
        onTap: onOpen,
        child: GlassSurface(
          padding: const EdgeInsets.only(
            left: AppSpacing.standard,
            top: AppSpacing.md,
            bottom: AppSpacing.md,
          ),
          child: Row(
            children: [
              DocThumb(doc: doc),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      doc.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.headline,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${doc.subject} · ${StudyFormat.plural(doc.pages, 'page')}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.bodySecondary.copyWith(fontSize: 13),
                    ),
                    Text(
                      'Added ${StudyFormat.relativeDay(doc.addedAt).toLowerCase()}'
                      '${messages > 0 ? ' · ${StudyFormat.plural(messages, 'message')}' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Semantics(
                button: true,
                label: 'More actions for ${doc.title}',
                child: CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(44, 44),
                  onPressed: onMore,
                  child: Icon(
                    CupertinoIcons.ellipsis,
                    size: 20,
                    color: AppColors.textSecondary,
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

// ───────────────────────────── Upload ─────────────────────────────

enum UploadSource { files, text, link, scan }

/// One picked file on its way into the library.
class _FileItem {
  _FileItem(this.file);

  final QuizSourceFile file;
  IngestedMaterial? material;
  String? error;

  /// False when the error is permanent (AI turned off): no Retry is offered.
  bool retryable = true;
  bool loading = true;

  bool get ready => material != null;
}

/// What will be added to the library for one piece of material.
class _Draft {
  const _Draft(this.title, this.material, {this.picture});

  final String title;
  final IngestedMaterial material;

  /// The photo or screenshot itself (image files only), kept for its preview.
  final Uint8List? picture;
}

class UploadMaterialScreen extends StatefulWidget {
  /// Which source opens first (the library's empty state links to each one).
  final UploadSource initialSource;

  /// Set when the app was restarted while the camera was open: the screen picks
  /// up the pages already confirmed and the photo that was lost.
  final bool resumeScan;

  const UploadMaterialScreen({
    super.key,
    this.initialSource = UploadSource.files,
    this.resumeScan = false,
  });

  @override
  State<UploadMaterialScreen> createState() => _UploadMaterialScreenState();
}

class _UploadMaterialScreenState extends State<UploadMaterialScreen> {
  static const _otherLabel = 'Other';

  /// Scanned pages are merged into one item, so this is a cap on that item.
  static const _maxScanPages = 10;

  final TextEditingController _title = TextEditingController();
  final TextEditingController _body = TextEditingController();
  final TextEditingController _url = TextEditingController();
  final TextEditingController _custom = TextEditingController();

  late UploadSource _source = widget.initialSource;
  final List<_FileItem> _items = [];
  final List<String> _notes = [];
  IngestedMaterial? _page;
  String? _pageUrl;
  String? _pageError;
  bool _fetching = false;
  bool _picking = false;

  final List<_FileItem> _scans = [];
  int _scanCounter = 0;
  IngestedMaterial? _scanMerged;

  /// The camera, the page editor or a gallery chooser is open.
  bool _scanBusy = false;

  /// Pages are read one at a time so a long scan does not flood the AI.
  Future<void> _readQueue = Future.value();

  // What to prepare once the material is added. The practice quiz switch is a
  // saved account setting (`AppSettings.autoPracticeQuiz`), not screen state.
  bool _autoSummary = true;
  bool _autoCards = true;

  String? _subject;
  bool _titleTouched = false;
  bool _subjectTouched = false;
  bool _adding = false;

  /// "Add to library" was tapped while something was missing: the missing
  /// field shows its error and the page scrolls to it.
  bool _triedAdd = false;
  final GlobalKey _titleKey = GlobalKey();
  final GlobalKey _subjectKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    for (final c in [_title, _custom]) {
      c.addListener(_refresh);
    }
    _body.addListener(_onBody);
    _url.addListener(_onUrl);
    if (widget.resumeScan) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _resumeScan());
    }
  }

  @override
  void dispose() {
    for (final c in [_title, _custom]) {
      c.removeListener(_refresh);
    }
    _body.removeListener(_onBody);
    _url.removeListener(_onUrl);
    for (final c in [_title, _body, _url, _custom]) {
      c.dispose();
    }
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _onBody() {
    if (_source == UploadSource.text) _syncAuto();
    _refresh();
  }

  void _onUrl() {
    // Editing the address throws away the page that was read from the old one.
    if (_page != null && _url.text.trim() != _pageUrl) {
      _page = null;
      _pageUrl = null;
      _syncAuto();
    }
    if (_pageError != null) _pageError = null;
    _refresh();
  }

  // ───── derived values ─────

  String get _titleText => _title.text.trim();
  String get _subjectText =>
      _subject == _otherLabel ? _custom.text.trim() : (_subject ?? '');

  bool get _urlValid => MaterialIngestor.parseWebAddress(_url.text) != null;

  List<_FileItem> get _ready => [
    for (final i in _items)
      if (i.ready) i,
  ];

  List<_FileItem> get _readyScans => [
    for (final i in _scans)
      if (i.ready) i,
  ];

  /// All ready scanned pages as one piece of material (null when none).
  IngestedMaterial? get _scanMaterial {
    final ready = _readyScans;
    if (ready.isEmpty) return null;
    return _scanMerged ??= MaterialIngestor(QuizServicesScope.read(context))
        .fromScans([for (final i in ready) i.material!]);
  }

  bool get _anyLoading =>
      _items.any((i) => i.loading) || _scans.any((i) => i.loading) || _fetching;

  /// A single item carries the title field; several are named after themselves.
  bool get _showTitle => !(_source == UploadSource.files && _ready.length > 1);

  List<_Draft> _drafts() {
    switch (_source) {
      case UploadSource.files:
        final ready = _ready;
        return [
          for (final i in ready)
            _Draft(
              ready.length == 1 ? _titleText : i.material!.title,
              i.material!,
              picture: i.file.kind == QuizFileKind.image ? i.file.bytes : null,
            ),
        ];
      case UploadSource.text:
        final t = _body.text.trim();
        if (t.length < 20) return const [];
        return [
          _Draft(
            _titleText,
            MaterialIngestor(QuizServicesScope.read(context)).fromText(t),
          ),
        ];
      case UploadSource.link:
        final p = _page;
        return p == null ? const [] : [_Draft(_titleText, p)];
      case UploadSource.scan:
        final m = _scanMaterial;
        return m == null ? const [] : [_Draft(_titleText, m)];
    }
  }

  /// A quiz is made for one item at a time (from its text, so any subject).
  bool get _quizAvailable => _drafts().length <= 1;

  String? get _titleError => (_titleTouched && _titleText.length < 3)
      ? 'Enter a title of at least 3 characters.'
      : null;

  bool _valid(AppState state) {
    if (_anyLoading || _subjectText.isEmpty) return false;
    if (_subjectText.length > SubjectCatalog.maxLength) return false;
    final drafts = _drafts();
    if (drafts.isEmpty || drafts.length > state.libraryRoom) return false;
    return drafts.every((d) => d.title.trim().length >= 3);
  }

  String? _missingHint(AppState state) {
    if (_anyLoading) {
      return _fetching ? 'Reading the page…' : 'Reading your files…';
    }
    final drafts = _drafts();
    if (drafts.isEmpty) {
      return switch (_source) {
        UploadSource.files =>
          _items.any((i) => i.error != null)
              ? 'None of these files could be read. Remove them and try another file.'
              : 'Choose a PDF or photo to continue.',
        UploadSource.text => 'Paste at least 20 characters of notes to continue.',
        UploadSource.link =>
          _urlValid
              ? 'Tap “Read page” to fetch the text.'
              : 'Enter a full web address starting with http:// or https://.',
        UploadSource.scan =>
          _scans.any((i) => i.error != null)
              ? 'No page could be read yet. Tap Retry, or remove the page and scan it again.'
              : 'Scan a page to continue.',
      };
    }
    if (state.libraryRoom == 0) {
      return 'Your library is full. Delete something or upgrade to add more.';
    }
    if (drafts.length > state.libraryRoom) {
      return 'Your plan has room for ${StudyFormat.plural(state.libraryRoom, 'more item')}. Remove some files.';
    }
    if (_showTitle && _titleText.length < 3) {
      return 'Give the material a title.';
    }
    if (_subjectText.isEmpty) return 'Choose a subject below to add this.';
    if (_subjectText.length > SubjectCatalog.maxLength) {
      return 'Keep the subject under ${SubjectCatalog.maxLength} characters.';
    }
    return null;
  }

  /// Something is ready to add, so the button stays tappable; a tap with a
  /// missing title or subject explains it instead of silently doing nothing.
  /// A full library stays disabled: its hint and the meter's Upgrade say why.
  bool _canTryAdd(AppState state) {
    if (_adding || _anyLoading) return false;
    final n = _drafts().length;
    return n > 0 && n <= state.libraryRoom;
  }

  String? get _subjectError {
    if (!_triedAdd) return null;
    if (_subjectText.isEmpty) {
      return _subject == _otherLabel
          ? 'Type the subject name.'
          : 'Choose a subject so you can find this later.';
    }
    if (_subjectText.length > SubjectCatalog.maxLength) {
      return 'Keep the subject under ${SubjectCatalog.maxLength} characters.';
    }
    return null;
  }

  void _onAddPressed(AppState state) {
    if (_valid(state)) {
      _add();
      return;
    }
    final hint = _missingHint(state);
    setState(() {
      _triedAdd = true;
      if (_showTitle) _titleTouched = true;
    });
    final GlobalKey? target = _showTitle && _titleText.length < 3
        ? _titleKey
        : _subjectText.isEmpty ||
              _subjectText.length > SubjectCatalog.maxLength
        ? _subjectKey
        : null;
    final at = target?.currentContext;
    if (at != null) {
      Scrollable.ensureVisible(
        at,
        alignment: 0.15,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
    if (hint != null) {
      AppToast.show(
        context,
        hint,
        icon: CupertinoIcons.exclamationmark_circle_fill,
        iconColor: AppColors.warning,
      );
    }
  }

  // ───── auto-fill ─────

  /// The student's own subjects first, then any the library already uses.
  List<String> _subjectChoices(AppState state) {
    final out = <String>[];
    for (final s in [...state.studySubjects, for (final d in state.docs) d.subject]) {
      if (!out.any((o) => SubjectCatalog.same(o, s))) out.add(s);
    }
    return [...out, _otherLabel];
  }

  void _applySubject(String guess) {
    final match = _subjectChoices(
      AppScope.read(context),
    ).where((s) => s != _otherLabel && SubjectCatalog.same(s, guess));
    if (match.isNotEmpty) {
      _subject = match.first;
    } else {
      _subject = _otherLabel;
      _custom.text = guess;
    }
  }

  /// Fills the title and subject from what was added, until the user types
  /// their own.
  void _syncAuto() {
    String? title;
    String? subject;
    switch (_source) {
      case UploadSource.files:
        final ready = _ready;
        if (ready.length == 1) title = ready.first.material!.title;
        final counts = <String, int>{};
        for (final i in ready) {
          final s = i.material!.subject;
          if (s != null) counts[s] = (counts[s] ?? 0) + 1;
        }
        if (counts.isNotEmpty) {
          subject =
              (counts.entries.toList()
                    ..sort((a, b) => b.value.compareTo(a.value)))
                  .first
                  .key;
        }
      case UploadSource.text:
        final t = TextCleaner.clean(_body.text);
        if (t.length >= 20) {
          title = MaterialIngestor.titleFromText(t);
          subject = StudyAi.guessSubjectScored('$title\n$t');
        }
      case UploadSource.link:
        title = _page?.title;
        subject = _page?.subject;
      case UploadSource.scan:
        final m = _scanMaterial;
        title = m?.title;
        subject = m?.subject;
    }
    if (!_titleTouched && title != null && _title.text != title) {
      _title.text = title;
    }
    if (!_subjectTouched && subject != null) _applySubject(subject);
  }

  // ───── actions ─────

  void _setSource(UploadSource s) {
    if (s == _source) return;
    setState(() {
      _source = s;
      // Suggestions belong to the source they came from.
      if (!_titleTouched) _title.clear();
      if (!_subjectTouched) {
        _subject = null;
        _custom.clear();
      }
      _syncAuto();
    });
  }

  UploadLimits _limits(AppState state) {
    final base = UploadLimits.fromPlanLimits(
      state.subscription.plan,
      state.subscription.limits,
    );
    final room = state.libraryRoom;
    final byRoom = room < base.maxFiles;
    return UploadLimits(
      maxFiles: byRoom ? room : base.maxFiles,
      maxPdfBytes: base.maxPdfBytes,
      maxImageBytes: base.maxImageBytes,
      upgradeHint: byRoom ? null : base.upgradeHint,
    );
  }

  Future<void> _libraryFull() => showUpgradePrompt(
    context,
    title: 'Your library is full',
    message:
        'The ${AppScope.read(context).subscription.plan.label} plan keeps up to '
        '${AppScope.read(context).subscription.limits.maxLibraryDocs} items. '
        'Delete one, or upgrade to keep more.',
  );

  Future<void> _pickFiles() async {
    if (_picking) return;
    final state = AppScope.read(context);
    final services = QuizServicesScope.read(context);
    if (state.libraryRoom == 0) {
      await _libraryFull();
      return;
    }
    final limits = _limits(state);
    final slots = limits.maxFiles - _items.length;
    if (slots <= 0) return;

    setState(() {
      _picking = true;
      _notes.clear();
    });
    var picked = const <PickedQuizFile>[];
    try {
      picked = await services.picker.pick(maxFiles: slots);
    } catch (_) {
      _notes.add('The file chooser could not be opened.');
    }
    if (!mounted) return;
    final batch = await QuizFileValidator.validateBatch(
      [for (final i in _items) i.file],
      picked,
      limits: limits,
    );
    if (!mounted) return;
    final fresh = [for (final f in batch.accepted) _FileItem(f)];
    setState(() {
      _picking = false;
      _items.addAll(fresh);
      for (final r in batch.rejected) {
        _notes.add('${r.name}: ${r.reason}');
      }
    });

    final ingestor = MaterialIngestor(services);
    Future<void> read(_FileItem item) async {
      try {
        item.material = await ingestor.fromFile(item.file);
      } on MaterialException catch (e) {
        item.error = e.message;
        item.retryable = e.retryable;
      } catch (_) {
        item.error = 'This file could not be read.';
      }
      item.loading = false;
      if (mounted) setState(_syncAuto);
    }

    // Priority AI (same perk as the quiz): every file is read at the same time.
    if (state.subscription.limits.priorityAi) {
      await Future.wait(fresh.map(read));
      return;
    }
    for (final item in fresh) {
      await read(item);
      if (!mounted) return;
    }
  }

  void _removeItem(_FileItem item) {
    setState(() {
      _items.remove(item);
      _syncAuto();
    });
  }

  bool _aiReady(QuizServices services) => services.aiReady;

  static const _aiSetupHint =
      'AI scan isn’t available. Sign in to your account and try again.';

  String get _owner => AppScope.read(context).profile.email;

  void _note(String text) {
    if (mounted) setState(() => _notes.add(text));
  }

  /// Takes (or chooses) photos and walks each one through the page editor.
  /// Every step stays on this screen: a cancelled camera, a refused permission
  /// or a failed read only leaves a note here.
  Future<void> _scanPage(ScanSource source) async {
    if (_scanBusy || _picking) return;
    final state = AppScope.read(context);
    final services = QuizServicesScope.read(context);
    if (state.libraryRoom == 0) {
      await _libraryFull();
      return;
    }
    if (!_aiReady(services)) {
      // Photos are read with a vision model, so there is no point shooting one.
      AppToast.show(context, _aiSetupHint);
      return;
    }
    if (_scans.length >= _maxScanPages) return;

    setState(() {
      _scanBusy = true;
      _notes.clear();
    });
    try {
      if (source == ScanSource.gallery) {
        await _chooseFromGallery(services);
      } else {
        await _shootPages(services);
      }
    } finally {
      if (mounted) setState(() => _scanBusy = false);
    }
  }

  Future<void> _shootPages(QuizServices services) async {
    // Ask first, so a refusal is explained here instead of failing inside the
    // camera app. Browsers show their own prompt when the camera opens.
    if (!kIsWeb) {
      final allowed = await askForPermission(
        context,
        DevicePermission.camera,
        announce: false,
        afterwards: 'try scanning again',
      );
      if (!allowed || !mounted) return;
    }
    final owner = _owner;
    var retake = true;
    while (retake && mounted) {
      retake = false;
      PickedQuizFile? shot;
      // Android may end this app while the camera is in front of it. The marker
      // is how the next start knows to bring the user back to this screen.
      await ScanSessionStore.markCapturing(owner);
      try {
        shot = await services.camera.capture(
          page: _scanCounter + 1,
          source: ScanSource.camera,
        );
      } on ScanCameraException catch (e) {
        await _cameraProblem(e, camera: true);
        return;
      } catch (_) {
        _note(
          'The camera could not be opened. Try again, or choose a photo '
          'from your library.',
        );
        return;
      } finally {
        await ScanSessionStore.clearMarker();
      }
      // Cancelling the camera simply leaves the user here.
      if (!mounted || shot == null) return;
      retake =
          await _review(shot, retakeLabel: 'Retake') == ScanReviewAction.retake;
    }
  }

  Future<void> _chooseFromGallery(QuizServices services) async {
    List<PickedQuizFile> picked;
    try {
      picked = await services.camera.pickFromGallery(
        firstPage: _scanCounter + 1,
        limit: _maxScanPages - _scans.length,
      );
    } on ScanCameraException catch (e) {
      await _cameraProblem(e, camera: false);
      return;
    } catch (_) {
      _note('Your photos could not be opened. Please try again.');
      return;
    }
    for (final shot in picked) {
      if (!mounted) return;
      if (_scans.length >= _maxScanPages) {
        _note('One item holds up to $_maxScanPages pages.');
        return;
      }
      await _review(shot, retakeLabel: 'Skip photo');
    }
  }

  /// Shows the page editor for [shot] and adds the page when it is confirmed.
  /// Null when the photo was discarded or could not be read.
  Future<ScanReviewAction?> _review(
    PickedQuizFile shot, {
    required String retakeLabel,
  }) async {
    Uint8List? raw;
    try {
      raw = await shot.read();
    } catch (_) {
      raw = null;
    }
    if (!mounted) return null;
    if (raw == null || raw.isEmpty) {
      _note('That photo was empty. Please try again.');
      return null;
    }
    final photo = raw;
    final result = await Navigator.of(context).push<ScanReviewResult>(
      CupertinoPageRoute<ScanReviewResult>(
        builder: (_) => ScanReviewScreen(
          photo: photo,
          page: _scans.length + 1,
          retakeLabel: retakeLabel,
        ),
      ),
    );
    if (!mounted || result == null) return null;
    if (result.action == ScanReviewAction.retake) {
      return ScanReviewAction.retake;
    }
    await _addScanPage(result.bytes!);
    return ScanReviewAction.confirm;
  }

  Future<void> _cameraProblem(
    ScanCameraException e, {
    required bool camera,
  }) async {
    if (!mounted) return;
    if (e.needsSettings) {
      await showPermissionBlocked(
        context,
        title: e.problem == ScanCameraProblem.cameraDenied
            ? 'Camera is off'
            : 'Photos are off',
        reason: e.message,
        afterwards: 'try scanning again',
      );
    } else {
      _note(
        camera
            ? '${e.message} You can choose a photo from your library instead.'
            : e.message,
      );
    }
  }

  Future<void> _addScanPage(Uint8List bytes, {bool persist = true}) async {
    final base = _limits(AppScope.read(context));
    final file = PickedQuizFile.memory('Scan page ${++_scanCounter}.jpg', bytes);
    final batch = await QuizFileValidator.validateBatch(
      [for (final i in _scans) i.file],
      [file],
      limits: UploadLimits(
        maxFiles: _maxScanPages,
        maxPdfBytes: base.maxPdfBytes,
        maxImageBytes: base.maxImageBytes,
        upgradeHint: base.upgradeHint,
      ),
    );
    if (!mounted) return;
    final fresh = [for (final f in batch.accepted) _FileItem(f)];
    setState(() {
      _scans.addAll(fresh);
      for (final r in batch.rejected) {
        _notes.add(r.reason);
      }
    });
    if (persist) unawaited(_persistDraft());
    for (final item in fresh) {
      _queueRead(item);
    }
  }

  /// Keeps the confirmed pages so a restart does not lose them.
  Future<void> _persistDraft() => ScanSessionStore.saveDraft(_owner, [
    for (final i in _scans) i.file.bytes,
  ]);

  void _queueRead(_FileItem item) {
    _readQueue = _readQueue.then((_) => _readScan(item));
  }

  /// Reads the text of one page (vision OCR). Failures leave a retry on the row.
  Future<void> _readScan(_FileItem item) async {
    if (!mounted || !_scans.contains(item)) return;
    setState(() {
      item.loading = true;
      item.error = null;
      item.retryable = true;
    });
    final ingestor = MaterialIngestor(QuizServicesScope.read(context));
    try {
      item.material = await ingestor.fromFile(item.file);
    } on MaterialException catch (e) {
      item.error = e.message;
      item.retryable = e.retryable;
    } catch (_) {
      item.error =
          'This page could not be read. Check your connection and try again.';
    }
    item.loading = false;
    if (!mounted) return;
    setState(() {
      _scanMerged = null;
      _syncAuto();
    });
  }

  void _retryScan(_FileItem item) {
    setState(() {
      item.loading = true;
      item.error = null;
    });
    _queueRead(item);
  }

  void _removeScan(_FileItem item) {
    setState(() {
      _scans.remove(item);
      _scanMerged = null;
      _syncAuto();
    });
    unawaited(_persistDraft());
  }

  /// After a restart: bring back the confirmed pages and the photo the camera
  /// app took but Android never delivered.
  Future<void> _resumeScan() async {
    final services = QuizServicesScope.read(context);
    final owner = _owner;
    setState(() {
      _scanBusy = true;
      _notes.clear();
    });
    try {
      final draft = await ScanSessionStore.loadDraft(owner);
      PickedQuizFile? lost;
      try {
        lost = await services.camera.recoverLost(
          page: _scanCounter + draft.length + 1,
        );
      } catch (_) {
        lost = null;
      }
      await ScanSessionStore.clearMarker();
      if (!mounted) return;
      for (final bytes in draft) {
        await _addScanPage(bytes, persist: false);
      }
      if (!mounted) return;
      unawaited(_persistDraft());
      if (lost == null) {
        _note(
          'The camera closed before your last photo was saved. '
          'Tap “Scan a page” to take it again.',
        );
      } else {
        final action = await _review(lost, retakeLabel: 'Retake');
        if (action == ScanReviewAction.retake && mounted) {
          await _shootPages(services);
        }
      }
    } finally {
      if (mounted) setState(() => _scanBusy = false);
    }
  }

  /// Leaving mid-scan would throw the pages away, so ask first.
  bool get _guardLeave => _scanBusy || _adding || _scans.isNotEmpty;

  Future<void> _confirmLeave() async {
    if (_scanBusy || _adding) return;
    final leave = await showAppConfirm(
      context,
      title: 'Discard scanned pages?',
      message:
          'You have ${StudyFormat.plural(_scans.length, 'scanned page')} that '
          'haven’t been added to your library.',
      confirmLabel: 'Discard',
      cancelLabel: 'Keep scanning',
      destructive: true,
    );
    if (!leave || !mounted) return;
    await ScanSessionStore.clearAll();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _readPage() async {
    if (!_urlValid || _fetching) return;
    final url = _url.text.trim();
    final services = QuizServicesScope.read(context);
    setState(() {
      _fetching = true;
      _pageError = null;
      _page = null;
    });
    IngestedMaterial? page;
    String? error;
    try {
      page = await MaterialIngestor(services).fromUrl(url);
    } on MaterialException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'That page could not be read.';
    }
    if (!mounted) return;
    setState(() {
      _fetching = false;
      // The address may have been edited while the page was loading.
      if (_url.text.trim() == url) {
        _page = page;
        _pageUrl = page == null ? null : url;
        _pageError = error;
        _syncAuto();
      }
    });
  }

  Future<void> _pasteClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      AppToast.show(
        context,
        'Your clipboard has no text',
        icon: CupertinoIcons.info_circle_fill,
        iconColor: AppColors.info,
      );
      return;
    }
    final now = _body.text.trim();
    final merged = now.isEmpty ? text : '$now\n\n$text';
    _body.value = TextEditingValue(
      text: merged,
      selection: TextSelection.collapsed(offset: merged.length),
    );
  }

  Future<void> _add() async {
    final state = AppScope.read(context);
    if (!_valid(state) || _adding) return;
    final drafts = _drafts();
    // A subject typed under "Other" joins the student's list, spelled the way
    // they already have it when it matches one.
    final typed = SubjectCatalog.canonical(_subjectText);
    final subject = state.mySubjects.firstWhere(
      (s) => SubjectCatalog.same(s, typed),
      orElse: () => typed,
    );

    final dups = [
      for (final d in drafts)
        if (state.findDuplicateDoc(title: d.title, content: d.material.text) !=
            null)
          d.title,
    ];
    if (dups.isNotEmpty) {
      final ok = await showAppConfirm(
        context,
        title: dups.length == 1
            ? 'Already in your library'
            : '${dups.length} items are already in your library',
        message: dups.length == 1
            ? '“${dups.first}” looks like something you added before. Add it again?'
            : 'They look like items you added before. Add them again?',
        confirmLabel: 'Add anyway',
      );
      if (!ok || !mounted) return;
    }
    setState(() => _adding = true);
    state.ensureSubject(subject);

    final added = <LibraryDoc>[];
    var cards = 0;
    for (final d in drafts) {
      final text = d.material.text;
      final topics = StudyAi.extractTopics(text, title: d.title);
      added.add(
        state.addDoc(
          title: d.title.trim(),
          subject: subject,
          pages: d.material.pages,
          kind: d.material.kind,
          summary: _autoSummary ? StudyAi.summarize(text) : '',
          topics: topics.isEmpty
              ? StudyAi.defaultTopicsFor(subject, title: d.title)
              : topics,
          content: MaterialIngestor.forStorage(text),
        ),
      );
      final picture = d.picture;
      if (picture != null) {
        unawaited(state.saveDocPicture(added.last.id, picture));
      }
      if (_autoCards) {
        cards += addStudyFlashcards(
          state,
          StudyAi.flashcardsForDoc(added.last),
          source: added.last.title,
        );
      }
    }
    final fromScan = _source == UploadSource.scan && added.length == 1;
    if (fromScan) {
      // Keep the pictures with the item (signed-in accounts only), then forget
      // the restart draft: the pages now live in the library.
      state.saveScanPages(added.first.id, [
        for (final i in _scans)
          if (i.ready) i.file.bytes,
      ]);
    }
    if (_source == UploadSource.scan) unawaited(ScanSessionStore.clearAll());
    if (!mounted) return;
    if (added.length == 1) {
      final scanBytes = fromScan
          ? _scans.fold<int>(
              0,
              (m, i) => i.file.size > m ? i.file.size : m,
            )
          : null;
      Navigator.of(context).pushReplacement(
        CupertinoPageRoute<void>(
          builder: (_) => ProcessingStatesScreen(
            docId: added.first.id,
            flashcardsAdded: _autoCards ? cards : null,
            practiceQuiz: state.settings.autoPracticeQuiz && _quizAvailable,
            scanBytes: scanBytes,
          ),
        ),
      );
    } else {
      AppToast.show(
        context,
        '${StudyFormat.plural(added.length, 'item')} added to your library'
        '${_autoCards && cards > 0 ? ' · ${StudyFormat.plural(cards, 'flashcard')} in your deck' : ''}',
      );
      Navigator.of(context).pop();
    }
  }

  // ───── build ─────

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final choices = _subjectChoices(state);
    final hint = _missingHint(state);
    final canTry = _canTryAdd(state);
    final count = _drafts().length;
    final subjectError = _subjectError;
    final dup = _showTitle && _titleText.length >= 3
        ? state.findDuplicateDoc(title: _titleText)
        : null;

    return PopScope(
      canPop: !_guardLeave,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: AppPage(
      title: 'Add material',
      largeTitle: false,
      previousPageTitle: 'Library',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hint != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Text(hint, style: AppTypography.caption),
            ),
          AppButton(
            label: count > 1 ? 'Add $count items to library' : 'Add to library',
            icon: CupertinoIcons.plus_circle_fill,
            onPressed: canTry ? () => _onAddPressed(state) : null,
          ),
        ],
      ),
      children: [
        _LibraryMeter(
          used: state.docs.length,
          limit: state.subscription.limits.maxLibraryDocs,
          planLabel: state.subscription.plan.label,
          canUpgrade: !isTopPlan(state.subscription.plan),
          alwaysUpgrade: !state.subscription.plan.isPaid,
          onUpgrade: () => showPaywall(
            context,
            reason: 'Keep more material in your library.',
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
        Text('Source', style: AppTypography.headline),
        const SizedBox(height: AppSpacing.sm),
        _SourceGrid(selected: _source, onSelect: _setSource),
        const SizedBox(height: AppSpacing.md),
        _sourceInput(state),
        const SizedBox(height: AppSpacing.xl),
        if (_showTitle) ...[
          AppTextField(
            key: _titleKey,
            label: 'Title',
            placeholder: 'e.g. Biology Chapter 3 notes',
            controller: _title,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.next,
            errorText: _titleError,
            helperText: dup == null
                ? null
                : 'You already have “${dup.title}” in your library.',
            onChanged: (_) {
              if (!_titleTouched) setState(() => _titleTouched = true);
            },
          ),
          const SizedBox(height: AppSpacing.xl),
        ] else ...[
          Text(
            'Each file is added as its own item, named after the file.',
            style: AppTypography.bodySecondary,
          ),
          const SizedBox(height: AppSpacing.xl),
        ],
        Text('Subject', key: _subjectKey, style: AppTypography.headline),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final s in choices)
              AppChip(
                label: s,
                selected: _subject == s,
                onTap: () => setState(() {
                  _subject = s;
                  _subjectTouched = true;
                }),
              ),
          ],
        ),
        if (_subject == _otherLabel) ...[
          const SizedBox(height: AppSpacing.md),
          AppTextField(
            placeholder: 'Subject name',
            controller: _custom,
            textCapitalization: TextCapitalization.words,
            onChanged: (_) => _subjectTouched = true,
          ),
        ],
        if (subjectError != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            subjectError,
            style: AppTypography.caption.copyWith(color: AppColors.errorText),
          ),
        ],
        const SizedBox(height: AppSpacing.xl),
        Text('Auto generate', style: AppTypography.headline),
        const SizedBox(height: AppSpacing.sm),
        AppSection(
          margin: EdgeInsets.zero,
          children: [
            AppSwitchRow(
              icon: CupertinoIcons.doc_text,
              title: 'Summary',
              subtitle: 'A short overview of the key ideas',
              value: _autoSummary,
              onChanged: (v) => setState(() => _autoSummary = v),
            ),
            AppSwitchRow(
              icon: CupertinoIcons.rectangle_stack,
              title: 'Flashcards',
              subtitle: 'Add cards to your deck',
              value: _autoCards,
              onChanged: (v) => setState(() => _autoCards = v),
            ),
            AppSwitchRow(
              icon: CupertinoIcons.checkmark_seal,
              title: 'Practice Quiz',
              subtitle: _quizAvailable
                  ? 'Questions to try as soon as it is added'
                  : 'Only when adding one item at a time',
              value: state.settings.autoPracticeQuiz,
              // Saved on the device and the account, so it stays on.
              onChanged: (v) => state.updateSettings(
                (s) => s.copyWith(autoPracticeQuiz: v),
              ),
            ),
          ],
        ),
      ],
    ),
    );
  }

  Widget _sourceInput(AppState state) {
    switch (_source) {
      case UploadSource.files:
        return _filesInput(state);
      case UploadSource.text:
        final raw = _body.text;
        final words = raw.trim().isEmpty
            ? 0
            : raw.trim().split(RegExp(r'\s+')).length;
        final over = raw.length > MaterialIngestor.storedChars;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppTextField(
              placeholder: 'Paste your notes here',
              controller: _body,
              minLines: 6,
              maxLines: 12,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              inputFormatters: [LengthLimitingTextInputFormatter(100000)],
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${StudyFormat.plural(words, 'word')} · '
                    '${_grouped(raw.length)} characters',
                    style: AppTypography.caption,
                  ),
                ),
                AppTap(
                  onTap: _pasteClipboard,
                  child: Semantics(
                    button: true,
                    label: 'Paste from clipboard',
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                        vertical: AppSpacing.xs,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            CupertinoIcons.doc_on_clipboard,
                            size: 16,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Text(
                            'Paste',
                            style: AppTypography.bodySecondary.copyWith(
                              color: AppColors.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (over)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  'Chat answers use the first ${_grouped(MaterialIngestor.storedChars)} characters.',
                  style: AppTypography.caption.copyWith(
                    color: AppColors.errorText,
                  ),
                ),
              ),
          ],
        );
      case UploadSource.scan:
        return _scanInput(state);
      case UploadSource.link:
        final page = _page;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppTextField(
              placeholder: 'https://example.com/lecture-notes',
              controller: _url,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => _readPage(),
              errorText: _url.text.isNotEmpty && !_urlValid
                  ? 'Enter a full address such as https://example.com'
                  : _pageError,
            ),
            const SizedBox(height: AppSpacing.sm),
            if (page != null)
              AppSection(
                margin: EdgeInsets.zero,
                children: [
                  AppRow(
                    icon: CupertinoIcons.checkmark_seal_fill,
                    title: page.title,
                    subtitle:
                        '${StudyFormat.plural(page.text.split(RegExp(r'\s+')).length, 'word')} read from ${Uri.tryParse(page.source)?.host ?? 'the page'}',
                  ),
                ],
              )
            else
              AppButton(
                label: _fetching ? 'Reading…' : 'Read page',
                icon: CupertinoIcons.arrow_down_doc,
                style: AppButtonStyle.tinted,
                height: 44,
                loading: _fetching,
                onPressed: _urlValid && !_fetching ? _readPage : null,
              ),
          ],
        );
    }
  }

  Widget _scanInput(AppState state) {
    final services = QuizServicesScope.of(context);
    final canAddMore = _scans.length < _maxScanPages;
    final rows = <Widget>[
      for (var i = 0; i < _scans.length; i++) _scanRow(_scans[i], i + 1),
      if (canAddMore) ...[
        AppRow(
          icon: CupertinoIcons.camera_fill,
          title: _scans.isEmpty ? 'Scan a page' : 'Scan another page',
          subtitle: _scanBusy
              ? 'Opening the camera…'
              : 'Pages are combined into one item · up to $_maxScanPages',
          chevron: !_scanBusy,
          onTap: _scanBusy ? null : () => _scanPage(ScanSource.camera),
        ),
        AppRow(
          icon: CupertinoIcons.photo_on_rectangle,
          title: 'Choose from photos',
          subtitle: 'Pick pictures you already took',
          chevron: !_scanBusy,
          onTap: _scanBusy ? null : () => _scanPage(ScanSource.gallery),
        ),
      ],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppSection(margin: EdgeInsets.zero, children: rows),
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.sm),
          child: _aiReady(services)
              ? Row(
                  children: [
                    Icon(
                      CupertinoIcons.checkmark_circle_fill,
                      size: 14,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Text('AI scan is ready', style: AppTypography.caption),
                  ],
                )
              : Text(
                  _aiSetupHint,
                  style: AppTypography.caption.copyWith(
                    color: AppColors.errorText,
                  ),
                ),
        ),
        for (final n in _notes)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              n,
              style: AppTypography.caption.copyWith(color: AppColors.errorText),
            ),
          ),
      ],
    );
  }

  Widget _scanThumb(_FileItem item, {Widget? overlay}) => ClipRRect(
    borderRadius: BorderRadius.circular(AppRadius.sm),
    child: SizedBox(
      width: 40,
      height: 40,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.memory(
            item.file.bytes,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) =>
                ColoredBox(color: AppColors.glass),
          ),
          ?overlay,
        ],
      ),
    ),
  );

  Widget _scanRow(_FileItem item, int page) {
    final m = item.material;
    final Widget remove = AppTap(
      onTap: () => _removeScan(item),
      child: Semantics(
        button: true,
        label: 'Remove page $page',
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: Icon(
            CupertinoIcons.xmark_circle_fill,
            size: 22,
            color: AppColors.textMuted,
          ),
        ),
      ),
    );
    if (item.loading) {
      return AppRow(
        leading: _scanThumb(
          item,
          overlay: ColoredBox(
            color: const Color(0x66000000),
            child: const Center(child: AppSpinner(size: 18)),
          ),
        ),
        title: 'Page $page',
        subtitle: 'Reading the page…',
        trailing: remove,
      );
    }
    if (item.error != null) {
      return AppRow(
        leading: _scanThumb(item),
        title: 'Page $page couldn’t be read',
        subtitle: item.error,
        subtitleLines: 4,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (item.retryable)
              AppTap(
                onTap: () => _retryScan(item),
                child: Semantics(
                  button: true,
                  label: 'Try page $page again',
                  excludeSemantics: true,
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    child: Text(
                      'Retry',
                      style: AppTypography.bodySecondary.copyWith(
                        color: AppColors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            remove,
          ],
        ),
      );
    }
    return AppRow(
      leading: _scanThumb(item),
      title: 'Page $page',
      subtitle: StudyFormat.plural(
        m!.text.trim().split(RegExp(r'\s+')).length,
        'word',
      ),
      trailing: remove,
    );
  }

  Widget _filesInput(AppState state) {
    final limits = _limits(state);
    final plan = state.subscription.limits;
    final canAddMore = _items.length < limits.maxFiles;
    final one = limits.maxFiles == 1;
    final rows = <Widget>[
      for (final item in _items) _itemRow(item),
      if (_items.isEmpty || canAddMore)
        AppRow(
          icon: _items.isEmpty
              ? CupertinoIcons.doc_richtext
              : CupertinoIcons.plus_circle_fill,
          title: _items.isEmpty
              ? (one ? 'Choose a file' : 'Choose files')
              : 'Add another file',
          subtitle: _picking
              ? 'Opening…'
              : '${one ? 'One file' : 'Up to ${limits.maxFiles} files'} · '
                    'PDF up to ${plan.maxPdfMb} MB, photos up to ${plan.maxImageMb} MB',
          chevron: true,
          onTap: _pickFiles,
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppSection(margin: EdgeInsets.zero, children: rows),
        for (final n in _notes)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              n,
              style: AppTypography.caption.copyWith(color: AppColors.errorText),
            ),
          ),
      ],
    );
  }

  Widget _itemRow(_FileItem item) {
    final m = item.material;
    final isPdf = item.file.kind == QuizFileKind.pdf;
    final Widget remove = AppTap(
      onTap: () => _removeItem(item),
      child: Semantics(
        button: true,
        label: 'Remove ${item.file.name}',
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: Icon(
            CupertinoIcons.xmark_circle_fill,
            size: 22,
            color: AppColors.textMuted,
          ),
        ),
      ),
    );
    if (item.loading) {
      return AppRow(
        leading: const SizedBox(
          width: 32,
          height: 32,
          child: Center(child: AppSpinner(size: 20)),
        ),
        title: item.file.name,
        subtitle: isPdf ? 'Reading the text…' : 'Reading the photo…',
      );
    }
    if (item.error != null) {
      return AppRow(
        icon: CupertinoIcons.exclamationmark_triangle_fill,
        iconColor: AppColors.error,
        title: item.file.name,
        subtitle: item.error,
        subtitleLines: 4,
        trailing: remove,
      );
    }
    return AppRow(
      icon: isPdf ? CupertinoIcons.doc_richtext : CupertinoIcons.photo,
      title: item.file.name,
      subtitle:
          '${StudyFormat.plural(m!.pages, 'page')} · '
          '${StudyFormat.plural(m.text.trim().split(RegExp(r'\s+')).length, 'word')}'
          '${m.subject == null ? '' : ' · ${m.subject}'}',
      trailing: remove,
    );
  }

  static String _grouped(int n) {
    final s = n.toString();
    final out = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) out.write(',');
      out.write(s[i]);
    }
    return out.toString();
  }
}

/// How much of the plan's library allowance is used, with a way to get more.
class _LibraryMeter extends StatelessWidget {
  final int used;
  final int limit;
  final String planLabel;
  final bool canUpgrade;

  /// Free plan: always offer the upgrade, not only when the library fills up.
  final bool alwaysUpgrade;
  final VoidCallback onUpgrade;

  const _LibraryMeter({
    required this.used,
    required this.limit,
    required this.planLabel,
    required this.canUpgrade,
    required this.alwaysUpgrade,
    required this.onUpgrade,
  });

  @override
  Widget build(BuildContext context) {
    final fraction = limit <= 0 ? 1.0 : (used / limit).clamp(0.0, 1.0);
    final full = used >= limit;
    final near = fraction >= 0.8;
    final color = full
        ? AppColors.error
        : near
        ? AppColors.warning
        : AppColors.primary;
    return Semantics(
      label: 'Library: $used of $limit items used on the $planLabel plan',
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: AppColors.glass,
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: Border.all(color: AppColors.glassEdge, width: 0.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    full
                        ? 'Library full · $used of $limit items'
                        : '$used of $limit library items',
                    style: AppTypography.bodySecondary.copyWith(
                      color: full ? AppColors.errorText : AppColors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (!canUpgrade || !(alwaysUpgrade || full || near))
                  Text('$planLabel plan', style: AppTypography.caption)
                else ...[
                  if (alwaysUpgrade)
                    Text('$planLabel plan', style: AppTypography.caption),
                  const SizedBox(width: AppSpacing.sm),
                  AppTap(
                    onTap: onUpgrade,
                    child: Semantics(
                      button: true,
                      label: alwaysUpgrade ? 'Upgrade' : 'See plans',
                      excludeSemantics: true,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.md,
                          vertical: AppSpacing.xs,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.primary,
                          borderRadius: BorderRadius.circular(AppRadius.full),
                        ),
                        child: Text(
                          alwaysUpgrade ? 'Upgrade' : 'See plans',
                          style: AppTypography.caption.copyWith(
                            color: CupertinoColors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            AppProgressBar(value: fraction, height: 6, color: color),
          ],
        ),
      ),
    );
  }
}

class _SourceGrid extends StatelessWidget {
  final UploadSource selected;
  final ValueChanged<UploadSource> onSelect;

  const _SourceGrid({required this.selected, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    const items = [
      (UploadSource.files, CupertinoIcons.doc_richtext, 'Files'),
      (UploadSource.text, CupertinoIcons.doc_plaintext, 'Paste text'),
      (UploadSource.link, CupertinoIcons.link, 'Web link'),
      (UploadSource.scan, CupertinoIcons.camera, 'Scan'),
    ];
    Widget tile((UploadSource, IconData, String) it) {
      final sel = it.$1 == selected;
      return Expanded(
        child: Semantics(
          button: true,
          selected: sel,
          label: it.$3,
          child: AppTap(
            onTap: () => onSelect(it.$1),
            child: Container(
              constraints: const BoxConstraints(minHeight: 72),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.xs,
                vertical: AppSpacing.md,
              ),
              decoration: BoxDecoration(
                color: sel ? AppColors.softMint : AppColors.glass,
                borderRadius: BorderRadius.circular(AppRadius.card),
                border: Border.all(
                  color: sel ? AppColors.primary : AppColors.glassEdge,
                  width: sel ? 1.5 : 0.5,
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    it.$2,
                    size: 22,
                    color: sel ? AppColors.primary : AppColors.textSecondary,
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      it.$3,
                      maxLines: 1,
                      textAlign: TextAlign.center,
                      style: AppTypography.bodySecondary.copyWith(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(width: AppSpacing.sm),
            tile(items[i]),
          ],
        ],
      ),
    );
  }
}

// ───────────────────────────── Processing ─────────────────────────────

class ProcessingStatesScreen extends StatefulWidget {
  final String docId;

  /// Flashcards added to the deck while adding the material (null = not asked).
  final int? flashcardsAdded;

  /// The user asked for a practice quiz, so it becomes the main next step.
  final bool practiceQuiz;

  /// Size of the largest scanned page when the material came from a scan: the
  /// AI quiz is then offered as the next step.
  final int? scanBytes;

  const ProcessingStatesScreen({
    super.key,
    required this.docId,
    this.flashcardsAdded,
    this.practiceQuiz = false,
    this.scanBytes,
  });

  @override
  State<ProcessingStatesScreen> createState() => _ProcessingStatesScreenState();
}

class _ProcessingStatesScreenState extends State<ProcessingStatesScreen> {
  static const _baseSteps = [
    ('Reading document', 'Scanning pages and text'),
    ('Extracting key topics', 'Finding the main ideas'),
    ('Building study index', 'Preparing citations for chat'),
  ];
  static const _quizStep = (
    'Generating practice quiz',
    'Writing questions from your material',
  );
  static const _readyStep = ('Ready', 'Your material is ready to study');

  List<(String, String)> get _steps => [
    ..._baseSteps,
    if (widget.practiceQuiz) _quizStep,
    _readyStep,
  ];

  Timer? _timer;
  double _progress = 0;

  // Auto practice quiz (only when `practiceQuiz` is on).
  bool _quizBusy = false;
  AutoPracticeQuiz? _quiz;
  AutoPracticeQuizException? _quizError;

  /// Processing finished and, when asked for, the quiz finished too (made or
  /// failed). A failed quiz never hides the material that was added.
  bool get _done => _progress >= 1 && !_quizBusy;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 100), (t) {
      if (!mounted) return;
      setState(() => _progress = (_progress + 0.03).clamp(0.0, 1.0));
      if (_progress >= 1) t.cancel();
    });
    if (widget.practiceQuiz) {
      _quizBusy = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _makeQuiz());
    }
  }

  Future<void> _makeQuiz() async {
    if (!mounted) return;
    final state = AppScope.read(context);
    final doc = state.docById(widget.docId);
    if (doc == null) {
      setState(() => _quizBusy = false);
      return;
    }
    setState(() {
      _quizBusy = true;
      _quizError = null;
    });
    AutoPracticeQuiz? quiz;
    AutoPracticeQuizException? error;
    try {
      quiz = await AutoPracticeQuiz.build(
        doc: doc,
        services: QuizServicesScope.read(context),
        subscription: state.subscription,
        scanBytes: widget.scanBytes,
      );
    } on AutoPracticeQuizException catch (e) {
      error = e;
    } catch (_) {
      error = const AutoPracticeQuizException(
        'Something went wrong while writing the quiz. Please try again.',
      );
    }
    if (!mounted) return;
    setState(() {
      _quizBusy = false;
      _quiz = quiz;
      _quizError = error;
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Closes this screen and opens [page] over the app.
  void _leaveTo(Widget page) {
    final root = Navigator.of(context, rootNavigator: true);
    Navigator.of(context).pop();
    root.push(CupertinoPageRoute<void>(builder: (_) => page));
  }

  void _startChatting() => _leaveTo(AiStudyChatScreen(docId: widget.docId));

  void _makeFlashcards(LibraryDoc doc) {
    final state = AppScope.read(context);
    final added = addStudyFlashcards(
      state,
      StudyAi.flashcardsForDoc(doc),
      source: doc.title,
    );
    AppToast.show(
      context,
      added == 0
          ? 'Those flashcards are already in your deck'
          : '${StudyFormat.plural(added, 'flashcard')} added to your deck',
    );
  }

  /// An AI quiz written from the text that was read (works for any subject).
  void _aiQuiz(LibraryDoc doc) => _leaveTo(
    AiQuizFromMaterialScreen(
      title: doc.title,
      text: doc.content,
      upload: UploadSpec(isPdf: false, bytes: widget.scanBytes ?? 0),
    ),
  );

  void _practice(LibraryDoc doc) => _leaveTo(
    McqPracticeScreen(
      title: 'Practice: ${doc.title}',
      questions: StudyAi.questionsFor(subject: doc.subject, topics: doc.topics),
    ),
  );

  /// Opens the auto-generated quiz: questions written from the material play
  /// in the quiz player (save / retake); bank questions in practice mode.
  void _startQuiz(LibraryDoc doc, AutoPracticeQuiz quiz) {
    final session = quiz.session;
    _leaveTo(
      session != null
          ? AiQuizPlayScreen(session: session)
          : McqPracticeScreen(
              title: 'Practice: ${doc.title}',
              questions: quiz.questions,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final doc = state.docById(widget.docId);
    if (doc == null) {
      return AppFlowPage(
        title: 'Processing',
        child: SingleChildScrollView(
          child: AppEmptyState(
            icon: CupertinoIcons.doc_text_search,
            title: 'Document not found',
            message: 'It may have been deleted from your library.',
            actionLabel: 'Back to library',
            onAction: () => Navigator.of(context).pop(),
          ),
        ),
      );
    }

    final canQuiz = SubjectCatalog.hasBank(doc.subject);
    final quiz = _quiz;
    final quizFirst = quiz != null;
    final quizError = _quizError;
    final aiQuiz =
        !quizFirst &&
        widget.scanBytes != null &&
        doc.content.trim().length >= QuizPipeline.minChars;
    final cardsDone = widget.flashcardsAdded != null;
    final showCards = !cardsDone;
    final showPractice = canQuiz && !quizFirst;
    final generated = <(IconData, String)>[
      if (doc.summary.isNotEmpty)
        (CupertinoIcons.doc_text_fill, 'Summary written'),
      if (cardsDone)
        (
          CupertinoIcons.rectangle_stack_fill,
          widget.flashcardsAdded == 0
              ? 'Flashcards already in your deck'
              : '${StudyFormat.plural(widget.flashcardsAdded!, 'flashcard')} added to your deck',
        ),
      if (quiz != null)
        (
          CupertinoIcons.checkmark_seal_fill,
          'Practice quiz ready · ${StudyFormat.plural(quiz.questions.length, 'question')}',
        ),
    ];

    // With a quiz the processing steps fill the bar, then the quiz step spins
    // until the questions are written.
    final quizStep = widget.practiceQuiz ? _baseSteps.length : -1;
    final current = _done
        ? _steps.length - 1
        : widget.practiceQuiz
        ? (_progress >= 1 ? quizStep : (_progress * 3).floor().clamp(0, 2))
        : (_progress * 4).floor().clamp(0, 3);
    _StepState stepState(int i) {
      if (i == quizStep && _done && quizError != null) return _StepState.failed;
      if (_done || i < current) return _StepState.done;
      return i == current ? _StepState.active : _StepState.pending;
    }

    return AppFlowPage(
      title: _done ? 'Ready' : 'Processing',
      showBackButton: false,
      leading: AppNavTextButton(
        label: _done ? 'Done' : 'Hide',
        onPressed: () => Navigator.of(context).pop(),
      ),
      bottom: _done
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (aiQuiz && !quizFirst)
                  AppButton(
                    label: 'Make a quiz from this scan',
                    icon: CupertinoIcons.sparkles,
                    onPressed: () => _aiQuiz(doc),
                  )
                else if (quiz != null)
                  AppButton(
                    label: 'Start practice quiz',
                    icon: CupertinoIcons.checkmark_seal_fill,
                    onPressed: () => _startQuiz(doc, quiz),
                  )
                else
                  AppButton(
                    label: 'Start chatting',
                    icon: CupertinoIcons.chat_bubble_text_fill,
                    onPressed: _startChatting,
                  ),
                if (showCards || showPractice) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Row(
                    children: [
                      if (showCards)
                        Expanded(
                          child: AppButton(
                            label: 'Flashcards',
                            icon: CupertinoIcons.rectangle_stack_fill,
                            style: AppButtonStyle.tinted,
                            height: 44,
                            onPressed: () => _makeFlashcards(doc),
                          ),
                        ),
                      if (showCards && showPractice)
                        const SizedBox(width: AppSpacing.md),
                      if (showPractice)
                        Expanded(
                          child: AppButton(
                            label: 'Practice',
                            icon: CupertinoIcons.checkmark_seal_fill,
                            style: AppButtonStyle.tinted,
                            height: 44,
                            onPressed: () => _practice(doc),
                          ),
                        ),
                    ],
                  ),
                ],
                if (quizFirst || aiQuiz) ...[
                  const SizedBox(height: AppSpacing.sm),
                  AppButton(
                    label: 'Start chatting',
                    icon: CupertinoIcons.chat_bubble_text_fill,
                    style: AppButtonStyle.tinted,
                    height: 44,
                    onPressed: _startChatting,
                  ),
                ],
                const SizedBox(height: AppSpacing.sm),
                AppButton(
                  label: 'Back to library',
                  style: AppButtonStyle.plain,
                  height: 44,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            )
          : AppButton(
              label: _progress >= 1 && _quizBusy
                  ? 'Writing your practice quiz…'
                  : 'Working on it…',
              onPressed: null,
            ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.standard),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DocThumb(doc: doc, size: 48),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        doc.title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.title3,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${doc.subject} · ${StudyFormat.plural(doc.pages, 'page')}',
                        style: AppTypography.bodySecondary,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xl),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _done ? 'Finished' : 'Preparing your material',
                    style: AppTypography.headline,
                  ),
                ),
                Text(
                  '${(_progress * 100).round()}%',
                  style: AppTypography.bodySecondary.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            AppProgressBar(value: _progress, height: 8),
            const SizedBox(height: AppSpacing.xl),
            AppSection(
              margin: EdgeInsets.zero,
              children: [
                for (var i = 0; i < _steps.length; i++)
                  _StepRow(
                    title: _steps[i].$1,
                    subtitle: i != quizStep || !_done
                        ? _steps[i].$2
                        : quiz != null
                        ? (quiz.usedAi
                              ? 'Written by AI from your material'
                              : quiz.session != null
                              ? 'Made offline from your text'
                              : 'Picked from the ${doc.subject} question bank')
                        : 'The quiz couldn’t be made',
                    state: stepState(i),
                  ),
              ],
            ),
            if (_done && quizError != null) ...[
              const SizedBox(height: AppSpacing.standard),
              _QuizErrorCard(
                message: quizError.message,
                onRetry: quizError.retryable ? _makeQuiz : null,
              ),
            ],
            if (_done && quiz?.notice != null) ...[
              const SizedBox(height: AppSpacing.standard),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    CupertinoIcons.info_circle_fill,
                    size: 16,
                    color: AppColors.info,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(quiz!.notice!, style: AppTypography.caption),
                  ),
                ],
              ),
            ],
            if (_done) ...[
              const SizedBox(height: AppSpacing.xl),
              if (generated.length > 1 ||
                  (generated.length == 1 && doc.summary.isEmpty)) ...[
                Text('Generated for you', style: AppTypography.headline),
                const SizedBox(height: AppSpacing.sm),
                AppSection(
                  margin: EdgeInsets.zero,
                  children: [
                    for (final g in generated) AppRow(icon: g.$1, title: g.$2),
                  ],
                ),
                const SizedBox(height: AppSpacing.standard),
              ],
              if (doc.summary.isNotEmpty) ...[
                Text('Summary', style: AppTypography.headline),
                const SizedBox(height: 4),
                Text(doc.summary, style: AppTypography.bodySecondary),
                const SizedBox(height: AppSpacing.standard),
              ],
              if (doc.topics.isNotEmpty) ...[
                Text('Key topics', style: AppTypography.headline),
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final t in doc.topics)
                      AppPill(t, tone: AppTone.success),
                  ],
                ),
              ],
            ],
            const SizedBox(height: AppSpacing.standard),
            Text(
              'Demo: processing is simulated. “${doc.title}” is already in your library.',
              style: AppTypography.caption,
            ),
          ],
        ),
      ),
    );
  }
}

enum _StepState { done, active, pending, failed }

/// The auto practice quiz could not be made. The material itself was added,
/// so this only offers another try.
class _QuizErrorCard extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;

  const _QuizErrorCard({required this.message, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      radius: AppRadius.lg,
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                CupertinoIcons.exclamationmark_triangle_fill,
                size: 20,
                color: AppColors.error,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Practice quiz not ready',
                      style: AppTypography.headline.copyWith(
                        fontSize: 15,
                        color: AppColors.errorText,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(message, style: AppTypography.bodySecondary),
                  ],
                ),
              ),
            ],
          ),
          if (onRetry != null) ...[
            const SizedBox(height: AppSpacing.md),
            AppButton(
              label: 'Try again',
              icon: CupertinoIcons.arrow_clockwise,
              style: AppButtonStyle.tinted,
              height: 44,
              onPressed: onRetry,
            ),
          ],
        ],
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  final String title;
  final String subtitle;
  final _StepState state;

  const _StepRow({
    required this.title,
    required this.subtitle,
    required this.state,
  });

  @override
  Widget build(BuildContext context) {
    final Widget icon = switch (state) {
      _StepState.done => const Icon(
        CupertinoIcons.checkmark_circle_fill,
        size: 24,
        color: AppColors.primary,
      ),
      _StepState.active => const SizedBox(
        width: 24,
        height: 24,
        child: AppSpinner(size: 22),
      ),
      _StepState.pending => Icon(
        CupertinoIcons.circle,
        size: 24,
        color: AppColors.textMuted,
      ),
      _StepState.failed => Icon(
        CupertinoIcons.exclamationmark_circle_fill,
        size: 24,
        color: AppColors.error,
      ),
    };
    return Semantics(
      label: '$title, ${state.name}',
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.standard,
          vertical: AppSpacing.md,
        ),
        child: Row(
          children: [
            icon,
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTypography.body.copyWith(
                      fontSize: 16,
                      fontWeight: state == _StepState.active
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: state == _StepState.pending
                          ? AppColors.textMuted
                          : AppColors.textPrimary,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: AppTypography.bodySecondary.copyWith(fontSize: 13),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
