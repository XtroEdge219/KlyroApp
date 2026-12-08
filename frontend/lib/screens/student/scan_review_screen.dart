import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';

import 'package:studybuddy/core/services/library/scan_image_ops.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/core/widgets/app_loader.dart';
import 'package:studybuddy/core/widgets/glass.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';

enum ScanReviewAction { confirm, retake }

/// How the page editor was left. Closing it without a choice pops null.
class ScanReviewResult {
  final ScanReviewAction action;

  /// The edited page as a JPEG (only for [ScanReviewAction.confirm]).
  final Uint8List? bytes;

  const ScanReviewResult.confirm(Uint8List this.bytes)
    : action = ScanReviewAction.confirm;
  const ScanReviewResult.retake() : action = ScanReviewAction.retake, bytes = null;
}

enum _Tool { crop, filters, adjust }

/// Shown right after a photo is taken: the picture stays on screen with Retake
/// and Use this page, plus rotate, crop (with page auto-detect), colour filters,
/// brightness / contrast and undo. Nothing here leaves the screen until the
/// user chooses.
class ScanReviewScreen extends StatefulWidget {
  final Uint8List photo;

  /// 1-based number of the page being added.
  final int page;

  /// "Retake" for a camera shot, "Choose another" for a gallery picture.
  final String retakeLabel;

  /// Replaces "Page N" for one-off photos (a chat attachment, a problem).
  final String? title;

  final String confirmLabel;

  const ScanReviewScreen({
    super.key,
    required this.photo,
    this.page = 1,
    this.retakeLabel = 'Retake',
    this.title,
    this.confirmLabel = 'Use this page',
  });

  @override
  State<ScanReviewScreen> createState() => _ScanReviewScreenState();
}

class _ScanReviewScreenState extends State<ScanReviewScreen> {
  /// A normalised copy of the photo (upright, no EXIF, ≤ 2400 px) that the
  /// preview and the final crop both work from, so they always agree.
  Uint8List? _base;
  ScanQuality? _quality;
  String? _loadError;

  ScanEdit _edit = ScanEdit.none;
  _Tool _tool = _Tool.crop;
  bool _busy = false;

  /// Earlier edits, newest last, for Undo.
  final List<ScanEdit> _history = [];
  static const _maxHistory = 30;

  /// B&W can't be faked with a colour matrix (it thresholds against the local
  /// light), so the preview shows the real result once it is ready.
  Timer? _bwTimer;
  Uint8List? _bwImage;
  ScanEdit? _bwFor;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void dispose() {
    _bwTimer?.cancel();
    super.dispose();
  }

  Future<void> _prepare() async {
    setState(() {
      _loadError = null;
      _base = null;
    });
    try {
      final base = await ScanImageOps.process(
        widget.photo,
        ScanEdit.none,
        maxSide: 2400,
        quality: 92,
      );
      final quality = await ScanImageOps.inspect(base);
      if (!mounted) return;
      setState(() {
        _base = base;
        _quality = quality;
      });
      _refreshBw();
    } on ScanImageException catch (e) {
      if (mounted) setState(() => _loadError = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _loadError = 'This photo could not be opened.');
      }
    }
  }

  bool get _edited => !_edit.isIdentity;
  bool get _canUndo => !_busy && _history.any((e) => e != _edit);

  /// Size of the picture as shown: the photo turned by the chosen rotation.
  Size get _shown {
    final q = _quality!;
    final odd = _edit.quarterTurns.isOdd;
    return Size(
      (odd ? q.height : q.width).toDouble(),
      (odd ? q.width : q.height).toDouble(),
    );
  }

  void _remember() {
    if (_history.isNotEmpty && _history.last == _edit) return;
    _history.add(_edit);
    if (_history.length > _maxHistory) _history.removeAt(0);
  }

  /// A one-step change (rotate, filter, auto-crop, reset): undoable on its own.
  void _change(ScanEdit next) {
    if (_busy || next == _edit) return;
    _remember();
    setState(() => _edit = next);
    _refreshBw();
  }

  /// A live change while a finger is down; the gesture start was remembered.
  void _drag(ScanEdit next) {
    setState(() => _edit = next);
    _refreshBw();
  }

  void _undo() {
    while (_history.isNotEmpty) {
      final prev = _history.removeLast();
      if (prev != _edit) {
        setState(() => _edit = prev);
        _refreshBw();
        return;
      }
    }
    setState(() {});
  }

  ScanEdit get _bwKey => ScanEdit(
    filter: ScanFilter.blackWhite,
    brightness: _edit.brightness,
    contrast: _edit.contrast,
  );

  void _refreshBw() {
    _bwTimer?.cancel();
    final base = _base;
    if (base == null || _edit.filter != ScanFilter.blackWhite) return;
    final key = _bwKey;
    if (key == _bwFor) return;
    _bwTimer = Timer(const Duration(milliseconds: 200), () async {
      try {
        final out = await ScanImageOps.process(
          base,
          key,
          maxSide: 1200,
          quality: 85,
        );
        if (!mounted || _bwKey != key) return;
        setState(() {
          _bwImage = out;
          _bwFor = key;
        });
      } catch (_) {
        // The approximation stays on screen; the saved page is still exact.
      }
    });
  }

  void _autoCrop() {
    final page = _quality?.page;
    if (page == null) {
      AppToast.show(
        context,
        'No page edges found. Drag the corners instead.',
        icon: CupertinoIcons.info_circle_fill,
      );
      return;
    }
    _change(_edit.withCrop(page.turned(_edit.quarterTurns)));
  }

  Future<void> _confirm() async {
    if (_busy || _base == null) return;
    setState(() => _busy = true);
    try {
      final bytes = await ScanImageOps.process(_base!, _edit);
      if (!mounted) return;
      Navigator.of(context).pop(ScanReviewResult.confirm(bytes));
    } on ScanImageException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      await showAppAlert(context, title: 'Couldn’t prepare this page', message: e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      await showAppAlert(
        context,
        title: 'Couldn’t prepare this page',
        message: 'Something went wrong while editing the photo. Try again, or retake it.',
      );
    }
  }

  void _retake() {
    if (_busy) return;
    Navigator.of(context).pop(const ScanReviewResult.retake());
  }

  Future<void> _leave() async {
    if (_busy) return;
    final discard = await showAppConfirm(
      context,
      title: 'Discard this photo?',
      message: widget.title == null
          ? 'The photo of page ${widget.page} won’t be added.'
          : 'This photo won’t be used.',
      confirmLabel: 'Discard',
      cancelLabel: 'Keep editing',
      destructive: true,
    );
    if (discard && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: AppFlowPage(
        title: widget.title ?? 'Page ${widget.page}',
        leading: GlassBackButton(
          icon: CupertinoIcons.xmark,
          label: 'Discard photo',
          onPressed: _leave,
        ),
        trailing: _edited && !_busy
            ? AppNavTextButton(
                label: 'Reset',
                onPressed: () => _change(ScanEdit.none),
              )
            : null,
        bottom: _buildActions(),
        child: _buildBody(),
      ),
    );
  }

  Widget _buildActions() {
    final ready = _base != null && !_busy;
    final retake = AppButton(
      label: widget.retakeLabel,
      icon: CupertinoIcons.camera_rotate,
      style: AppButtonStyle.tinted,
      expand: false,
      onPressed: _busy ? null : _retake,
    );
    // A photo that can't be opened can only be replaced.
    if (_loadError != null) {
      return SizedBox(width: double.infinity, child: retake);
    }
    final confirm = AppButton(
      label: _busy ? 'Preparing…' : widget.confirmLabel,
      icon: CupertinoIcons.checkmark_alt,
      loading: _busy,
      onPressed: ready ? _confirm : null,
    );
    return LayoutBuilder(
      builder: (context, box) {
        // Width a button needs for its whole label: text + icon + padding.
        double need(String label, double padding) {
          final tp = TextPainter(
            text: TextSpan(text: label, style: AppTypography.button),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1,
          )..layout();
          final w = tp.width;
          tp.dispose();
          return (w + 19 + 8 + 2 * padding + 2).ceilToDouble();
        }

        final retakeWidth = need(widget.retakeLabel, 20);
        final confirmWidth = need(widget.confirmLabel, AppSpacing.md);
        // With large text or long labels they don't fit side by side: stack
        // them so neither is cut off.
        if (retakeWidth + AppSpacing.md + confirmWidth > box.maxWidth) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              confirm,
              const SizedBox(height: AppSpacing.sm),
              SizedBox(width: double.infinity, child: retake),
            ],
          );
        }
        return Row(
          children: [
            SizedBox(width: retakeWidth, child: retake),
            const SizedBox(width: AppSpacing.md),
            Expanded(child: confirm),
          ],
        );
      },
    );
  }

  Widget _buildBody() {
    if (_loadError != null) {
      return AppEmptyState(
        icon: CupertinoIcons.exclamationmark_triangle,
        title: 'Can’t show this photo',
        message: _loadError!,
        actionLabel: 'Try again',
        onAction: _prepare,
      );
    }
    if (_base == null) {
      return const AppLoader(label: 'Opening photo…');
    }
    final warning = _quality!.warning;
    final exact = _edit.filter == ScanFilter.blackWhite && _bwFor == _bwKey
        ? _bwImage
        : null;
    return Column(
      children: [
        if (warning != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.standard,
              AppSpacing.sm,
              AppSpacing.standard,
              0,
            ),
            child: _Notice(text: warning),
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.standard),
            child: Center(
              child: _Preview(
                key: const ValueKey('scan-preview'),
                bytes: exact ?? _base!,
                exact: exact != null,
                shown: _shown,
                edit: _edit,
                cropping: _tool == _Tool.crop && !_busy,
                onCropStart: _remember,
                onCrop: _drag,
              ),
            ),
          ),
        ),
        _buildTools(),
      ],
    );
  }

  Widget _buildTools() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        0,
        AppSpacing.standard,
        AppSpacing.sm,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: switch (_tool) {
                _Tool.crop => _buildCropPanel(),
                _Tool.filters => _buildFilterPanel(),
                _Tool.adjust => _buildAdjustPanel(),
              },
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 2),
            decoration: BoxDecoration(
              color: AppColors.glass,
              borderRadius: BorderRadius.circular(AppRadius.card),
              border: Border.all(color: AppColors.glassEdge),
            ),
            child: Row(
              children: [
                _ToolButton(
                  label: 'Rotate',
                  semantics: 'Rotate right',
                  icon: CupertinoIcons.rotate_right,
                  onTap: _busy ? null : () => _change(_edit.rotated(1)),
                ),
                _ToolButton(
                  label: 'Crop',
                  icon: CupertinoIcons.crop,
                  selected: _tool == _Tool.crop,
                  onTap: () => setState(() => _tool = _Tool.crop),
                ),
                _ToolButton(
                  label: 'Filters',
                  icon: CupertinoIcons.color_filter,
                  selected: _tool == _Tool.filters,
                  onTap: () => setState(() => _tool = _Tool.filters),
                ),
                _ToolButton(
                  label: 'Adjust',
                  icon: CupertinoIcons.slider_horizontal_3,
                  selected: _tool == _Tool.adjust,
                  onTap: () => setState(() => _tool = _Tool.adjust),
                ),
                _ToolButton(
                  label: 'Undo',
                  icon: CupertinoIcons.arrow_uturn_left,
                  onTap: _canUndo ? _undo : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCropPanel() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Drag the corners or edges to fit the page.',
          textAlign: TextAlign.center,
          style: AppTypography.footnote.copyWith(
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            _PillButton(
              label: 'Auto-detect page',
              icon: CupertinoIcons.viewfinder,
              onTap: _busy ? null : _autoCrop,
            ),
            if (_edit.hasCrop)
              _PillButton(
                label: 'Full photo',
                icon: CupertinoIcons.fullscreen,
                onTap: _busy
                    ? null
                    : () => _change(_edit.withCrop(const ScanRect(0, 0, 1, 1))),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildFilterPanel() {
    return Row(
      children: [
        for (final f in ScanFilter.values) ...[
          if (f != ScanFilter.values.first) const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: _FilterTile(
              filter: f,
              bytes: _base!,
              quarterTurns: _edit.quarterTurns,
              colorFilter: _matrixFor(f, _edit.brightness, _edit.contrast),
              selected: _edit.filter == f,
              onTap: _busy ? null : () => _change(_edit.copyWith(filter: f)),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildAdjustPanel() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _AdjustSlider(
          label: 'Brightness',
          icon: CupertinoIcons.sun_max,
          value: _edit.brightness,
          onStart: _remember,
          onChanged: (v) => _drag(_edit.copyWith(brightness: v)),
        ),
        _AdjustSlider(
          label: 'Contrast',
          icon: CupertinoIcons.circle_lefthalf_fill,
          value: _edit.contrast,
          onStart: _remember,
          onChanged: (v) => _drag(_edit.copyWith(contrast: v)),
        ),
      ],
    );
  }
}

/// The tone curve the saved page gets (see `_applyColor`), as a colour matrix
/// for the live preview. B&W is only a stand-in until the real one is ready.
ColorFilter? _matrixFor(ScanFilter filter, double brightness, double contrast) {
  final cf = 1 + contrast;
  final s = (1 + brightness) * cf;
  final o = 128 * (1 - cf);
  switch (filter) {
    case ScanFilter.original:
      if (brightness == 0 && contrast == 0) return null;
      return ColorFilter.matrix([
        s, 0, 0, 0, o, //
        0, s, 0, 0, o, //
        0, 0, s, 0, o, //
        0, 0, 0, 1, 0,
      ]);
    case ScanFilter.grayscale:
      return _grey(s, o);
    case ScanFilter.document:
      // Close to the saved result: grey, then a stronger stretch for the paper.
      const k = 1.5;
      return _grey(s * k, o * k - 128 * (k - 1) - 20);
    case ScanFilter.blackWhite:
      const k = 3.0;
      return _grey(s * k, o * k - 128 * (k - 1) - 30);
  }
}

ColorFilter _grey(double m, double offset) => ColorFilter.matrix([
  0.299 * m, 0.587 * m, 0.114 * m, 0, offset, //
  0.299 * m, 0.587 * m, 0.114 * m, 0, offset, //
  0.299 * m, 0.587 * m, 0.114 * m, 0, offset, //
  0, 0, 0, 1, 0,
]);

class _Notice extends StatelessWidget {
  final String text;
  const _Notice({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.warningBg,
        borderRadius: BorderRadius.circular(AppRadius.input),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            CupertinoIcons.exclamationmark_triangle_fill,
            size: 18,
            color: AppColors.amberBadgeText,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              text,
              style: AppTypography.footnote.copyWith(
                color: AppColors.amberBadgeText,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  final String label;
  final String? semantics;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  const _ToolButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.semantics,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = onTap == null
        ? AppColors.textMuted
        : selected
        ? AppColors.primary
        : AppColors.textPrimary;
    return Expanded(
      child: Semantics(
        button: true,
        enabled: onTap != null,
        selected: selected,
        label: semantics ?? label,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            height: 56,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? AppColors.primary.withValues(alpha: 0.14)
                        : const Color(0x00000000),
                    borderRadius: BorderRadius.circular(AppRadius.full),
                  ),
                  child: Icon(icon, size: 21, color: color),
                ),
                const SizedBox(height: 2),
                // Long words and big system fonts shrink instead of clipping.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Text(
                      label,
                      maxLines: 1,
                      style: AppTypography.caption.copyWith(
                        color: color,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      ),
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
}

class _PillButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback? onTap;

  const _PillButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = onTap == null ? AppColors.textMuted : AppColors.primaryDark;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      excludeSemantics: true,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: const Size(44, 36),
        pressedOpacity: 0.7,
        onPressed: onTap,
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(AppRadius.full),
            border: Border.all(color: AppColors.primary.withValues(alpha: 0.22)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.footnote.copyWith(
                    color: color,
                    fontWeight: FontWeight.w600,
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

class _FilterTile extends StatelessWidget {
  final ScanFilter filter;
  final Uint8List bytes;
  final int quarterTurns;
  final ColorFilter? colorFilter;
  final bool selected;
  final VoidCallback? onTap;

  const _FilterTile({
    required this.filter,
    required this.bytes,
    required this.quarterTurns,
    required this.colorFilter,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    Widget thumb = RotatedBox(
      quarterTurns: quarterTurns % 4,
      child: Image.memory(
        bytes,
        cacheWidth: 160,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      ),
    );
    final cf = colorFilter;
    if (cf != null) thumb = ColorFiltered(colorFilter: cf, child: thumb);
    return Semantics(
      button: true,
      selected: selected,
      label: '${filter.label} filter',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              height: 64,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadius.sm + 2),
                border: Border.all(
                  color: selected ? AppColors.primary : AppColors.glassEdge,
                  width: selected ? 2 : 1,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: SizedBox.expand(child: thumb),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                filter.label,
                maxLines: 1,
                style: AppTypography.caption.copyWith(
                  color: selected ? AppColors.primary : AppColors.textSecondary,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AdjustSlider extends StatelessWidget {
  final String label;
  final IconData icon;
  final double value;
  final VoidCallback onStart;
  final ValueChanged<double> onChanged;

  const _AdjustSlider({
    required this.label,
    required this.icon,
    required this.value,
    required this.onStart,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final percent = (value * 200).round();
    return Row(
      children: [
        Icon(icon, size: 18, color: AppColors.textSecondary),
        const SizedBox(width: AppSpacing.sm),
        SizedBox(
          width: 84,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              label,
              style: AppTypography.bodySecondary.copyWith(
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ),
        Expanded(
          child: Semantics(
            label: label,
            child: CupertinoSlider(
              value: value,
              min: -0.5,
              max: 0.5,
              activeColor: AppColors.primary,
              onChangeStart: (_) => onStart(),
              onChanged: onChanged,
            ),
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(
            percent > 0 ? '+$percent' : '$percent',
            textAlign: TextAlign.end,
            style: AppTypography.footnote.copyWith(
              color: AppColors.textSecondary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

/// The picture with the chosen rotation and colour applied, and the crop frame
/// on top while cropping.
class _Preview extends StatelessWidget {
  final Uint8List bytes;

  /// [bytes] already carry the colour (the real B&W result), so no matrix.
  final bool exact;
  final Size shown;
  final ScanEdit edit;
  final bool cropping;
  final VoidCallback onCropStart;
  final ValueChanged<ScanEdit> onCrop;

  const _Preview({
    super.key,
    required this.bytes,
    required this.exact,
    required this.shown,
    required this.edit,
    required this.cropping,
    required this.onCropStart,
    required this.onCrop,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final scale = _fit(shown, box.biggest);
        final w = shown.width * scale;
        final h = shown.height * scale;
        final odd = edit.quarterTurns.isOdd;
        Widget image = Image.memory(
          bytes,
          width: odd ? h : w,
          height: odd ? w : h,
          fit: BoxFit.fill,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        );
        if (edit.quarterTurns % 4 != 0) {
          image = RotatedBox(quarterTurns: edit.quarterTurns % 4, child: image);
        }
        final filter = exact
            ? null
            : _matrixFor(edit.filter, edit.brightness, edit.contrast);
        if (filter != null) {
          image = ColorFiltered(colorFilter: filter, child: image);
        }
        return SizedBox(
          width: w,
          height: h,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Stack(
              fit: StackFit.expand,
              children: [
                image,
                _CropFrame(
                  edit: edit,
                  active: cropping,
                  onStart: onCropStart,
                  onChanged: onCrop,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static double _fit(Size content, Size available) {
    if (content.isEmpty || !available.isFinite) return 1;
    final sx = available.width / content.width;
    final sy = available.height / content.height;
    return sx < sy ? sx : sy;
  }
}

/// Dims what the crop leaves out; while [active] it also has four draggable
/// corners and four edges, and can be moved as a whole.
class _CropFrame extends StatefulWidget {
  final ScanEdit edit;
  final bool active;
  final VoidCallback onStart;
  final ValueChanged<ScanEdit> onChanged;

  const _CropFrame({
    required this.edit,
    required this.active,
    required this.onStart,
    required this.onChanged,
  });

  @override
  State<_CropFrame> createState() => _CropFrameState();
}

enum _Grab {
  none,
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  left,
  top,
  right,
  bottom,
  move,
}

class _CropFrameState extends State<_CropFrame> {
  static const _hit = 30.0;
  static const _edgeHit = 20.0;
  _Grab _grab = _Grab.none;

  Rect _rect(Size s) => Rect.fromLTRB(
    widget.edit.left * s.width,
    widget.edit.top * s.height,
    widget.edit.right * s.width,
    widget.edit.bottom * s.height,
  );

  _Grab _pick(Offset p, Rect r) {
    bool near(Offset c) => (p - c).distance <= _hit;
    if (near(r.topLeft)) return _Grab.topLeft;
    if (near(r.topRight)) return _Grab.topRight;
    if (near(r.bottomLeft)) return _Grab.bottomLeft;
    if (near(r.bottomRight)) return _Grab.bottomRight;
    final withinX = p.dx >= r.left && p.dx <= r.right;
    final withinY = p.dy >= r.top && p.dy <= r.bottom;
    if (withinY && (p.dx - r.left).abs() <= _edgeHit) return _Grab.left;
    if (withinY && (p.dx - r.right).abs() <= _edgeHit) return _Grab.right;
    if (withinX && (p.dy - r.top).abs() <= _edgeHit) return _Grab.top;
    if (withinX && (p.dy - r.bottom).abs() <= _edgeHit) return _Grab.bottom;
    if (r.contains(p)) return _Grab.move;
    return _Grab.none;
  }

  void _drag(Offset delta, Size s) {
    final e = widget.edit;
    final dx = delta.dx / s.width;
    final dy = delta.dy / s.height;
    const min = ScanEdit.minCrop;
    var l = e.left, t = e.top, r = e.right, b = e.bottom;
    double moveLeft() => (l + dx).clamp(0.0, r - min);
    double moveRight() => (r + dx).clamp(l + min, 1.0);
    double moveTop() => (t + dy).clamp(0.0, b - min);
    double moveBottom() => (b + dy).clamp(t + min, 1.0);
    switch (_grab) {
      case _Grab.topLeft:
        l = moveLeft();
        t = moveTop();
      case _Grab.topRight:
        r = moveRight();
        t = moveTop();
      case _Grab.bottomLeft:
        l = moveLeft();
        b = moveBottom();
      case _Grab.bottomRight:
        r = moveRight();
        b = moveBottom();
      case _Grab.left:
        l = moveLeft();
      case _Grab.right:
        r = moveRight();
      case _Grab.top:
        t = moveTop();
      case _Grab.bottom:
        b = moveBottom();
      case _Grab.move:
        final w = r - l;
        final h = b - t;
        l = (l + dx).clamp(0.0, 1.0 - w);
        t = (t + dy).clamp(0.0, 1.0 - h);
        r = l + w;
        b = t + h;
      case _Grab.none:
        return;
    }
    widget.onChanged(e.withCrop(ScanRect(l, t, r, b)));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        final rect = _rect(size);
        final frame = IgnorePointer(
          child: CustomPaint(
            size: size,
            painter: _FramePainter(rect: rect, handles: widget.active),
          ),
        );
        if (!widget.active) return frame;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) {
            _grab = _pick(d.localPosition, rect);
            if (_grab != _Grab.none) widget.onStart();
          },
          onPanUpdate: (d) => _drag(d.delta, size),
          onPanEnd: (_) => _grab = _Grab.none,
          onPanCancel: () => _grab = _Grab.none,
          child: frame,
        );
      },
    );
  }
}

class _FramePainter extends CustomPainter {
  final Rect rect;
  final bool handles;
  const _FramePainter({required this.rect, required this.handles});

  @override
  void paint(Canvas canvas, Size size) {
    final whole = Offset.zero & size;
    if (rect != whole) {
      final dim = Path()
        ..addRect(whole)
        ..addRect(rect)
        ..fillType = PathFillType.evenOdd;
      canvas.drawPath(dim, Paint()..color = const Color(0x99000000));
    }
    final line = Paint()
      ..color = AppColors.primary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawRect(rect, line);
    if (!handles) return;
    final grid = Paint()
      ..color = const Color(0x66FFFFFF)
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      final x = rect.left + rect.width * i / 3;
      final y = rect.top + rect.height * i / 3;
      canvas.drawLine(Offset(x, rect.top), Offset(x, rect.bottom), grid);
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), grid);
    }
    // Edge grips: short bars in the middle of each side.
    final bar = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    final c = rect.center;
    const half = 12.0;
    canvas.drawLine(
      Offset(c.dx - half, rect.top),
      Offset(c.dx + half, rect.top),
      bar,
    );
    canvas.drawLine(
      Offset(c.dx - half, rect.bottom),
      Offset(c.dx + half, rect.bottom),
      bar,
    );
    canvas.drawLine(
      Offset(rect.left, c.dy - half),
      Offset(rect.left, c.dy + half),
      bar,
    );
    canvas.drawLine(
      Offset(rect.right, c.dy - half),
      Offset(rect.right, c.dy + half),
      bar,
    );
    final fill = Paint()..color = const Color(0xFFFFFFFF);
    for (final c in [
      rect.topLeft,
      rect.topRight,
      rect.bottomLeft,
      rect.bottomRight,
    ]) {
      canvas.drawCircle(c, 9, fill);
      canvas.drawCircle(c, 9, line);
    }
  }

  @override
  bool shouldRepaint(_FramePainter old) =>
      old.rect != rect || old.handles != handles;
}
