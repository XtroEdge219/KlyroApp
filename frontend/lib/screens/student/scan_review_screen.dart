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

enum _Tool { crop, adjust }

/// Shown right after a photo is taken: the picture stays on screen with Retake
/// and Use this page, plus rotate, crop and brightness / contrast / document
/// look. Nothing here leaves the screen until the user chooses.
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

  @override
  void initState() {
    super.initState();
    _prepare();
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
    } on ScanImageException catch (e) {
      if (mounted) setState(() => _loadError = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _loadError = 'This photo could not be opened.');
      }
    }
  }

  bool get _edited => !_edit.isIdentity;

  /// Size of the picture as shown: the photo turned by the chosen rotation.
  Size get _shown {
    final q = _quality!;
    final odd = _edit.quarterTurns.isOdd;
    return Size(
      (odd ? q.height : q.width).toDouble(),
      (odd ? q.width : q.height).toDouble(),
    );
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
                onPressed: () => setState(() => _edit = ScanEdit.none),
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
      onPressed: _busy ? null : _retake,
    );
    // A photo that can't be opened can only be replaced.
    if (_loadError != null) return retake;
    return Row(
      children: [
        Expanded(child: retake),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          flex: 2,
          child: AppButton(
            label: _busy ? 'Preparing…' : widget.confirmLabel,
            icon: CupertinoIcons.checkmark_alt,
            loading: _busy,
            onPressed: ready ? _confirm : null,
          ),
        ),
      ],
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
                bytes: _base!,
                shown: _shown,
                edit: _edit,
                cropping: _tool == _Tool.crop,
                onCrop: (e) => setState(() => _edit = e),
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
          if (_tool == _Tool.adjust) ...[
            _AdjustSlider(
              label: 'Brightness',
              value: _edit.brightness,
              onChanged: (v) =>
                  setState(() => _edit = _edit.copyWith(brightness: v)),
            ),
            _AdjustSlider(
              label: 'Contrast',
              value: _edit.contrast,
              onChanged: (v) =>
                  setState(() => _edit = _edit.copyWith(contrast: v)),
            ),
          ] else
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Text(
                'Drag the corners to crop to the page.',
                style: AppTypography.footnote.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _ToolButton(
                label: 'Rotate',
                icon: CupertinoIcons.rotate_left,
                onTap: _busy
                    ? null
                    : () => setState(() => _edit = _edit.rotated(3)),
              ),
              _ToolButton(
                label: 'Rotate',
                icon: CupertinoIcons.rotate_right,
                onTap: _busy
                    ? null
                    : () => setState(() => _edit = _edit.rotated(1)),
              ),
              _ToolButton(
                label: 'Crop',
                icon: CupertinoIcons.crop,
                selected: _tool == _Tool.crop,
                onTap: () => setState(() => _tool = _Tool.crop),
              ),
              _ToolButton(
                label: 'Adjust',
                icon: CupertinoIcons.slider_horizontal_3,
                selected: _tool == _Tool.adjust,
                onTap: () => setState(() => _tool = _Tool.adjust),
              ),
              _ToolButton(
                label: 'Document',
                icon: CupertinoIcons.doc_text,
                selected: _edit.document,
                onTap: () => setState(
                  () => _edit = _edit.copyWith(document: !_edit.document),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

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
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  const _ToolButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = onTap == null
        ? AppColors.textMuted
        : selected
        ? AppColors.primary
        : AppColors.textPrimary;
    return Semantics(
      button: true,
      selected: selected,
      label: icon == CupertinoIcons.rotate_left
          ? 'Rotate left'
          : icon == CupertinoIcons.rotate_right
          ? 'Rotate right'
          : label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 60,
          height: 52,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 24, color: color),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                style: AppTypography.caption.copyWith(
                  color: color,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AdjustSlider extends StatelessWidget {
  final String label;
  final double value;
  final ValueChanged<double> onChanged;

  const _AdjustSlider({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 84,
          child: Text(
            label,
            style: AppTypography.bodySecondary.copyWith(
              color: AppColors.textPrimary,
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
              onChanged: onChanged,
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
  final Size shown;
  final ScanEdit edit;
  final bool cropping;
  final ValueChanged<ScanEdit> onCrop;

  const _Preview({
    super.key,
    required this.bytes,
    required this.shown,
    required this.edit,
    required this.cropping,
    required this.onCrop,
  });

  /// The same tone curve the saved page gets (see `_applyColor`), as a matrix.
  ColorFilter? get _filter {
    if (!edit.hasColor) return null;
    final s = edit.brightnessFactor * edit.contrastFactor;
    final o = 128 * (1 - edit.contrastFactor);
    if (!edit.document) {
      return ColorFilter.matrix([
        s, 0, 0, 0, o, //
        0, s, 0, 0, o, //
        0, 0, s, 0, o, //
        0, 0, 0, 1, 0,
      ]);
    }
    // Close to the saved result: grey, then a stronger stretch for the paper.
    const k = 1.5;
    final m = s * k;
    final off = o * k - 128 * (k - 1) - 20;
    return ColorFilter.matrix([
      0.299 * m, 0.587 * m, 0.114 * m, 0, off, //
      0.299 * m, 0.587 * m, 0.114 * m, 0, off, //
      0.299 * m, 0.587 * m, 0.114 * m, 0, off, //
      0, 0, 0, 1, 0,
    ]);
  }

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
        final filter = _filter;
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
                _CropFrame(edit: edit, active: cropping, onChanged: onCrop),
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
/// corners and can be moved as a whole.
class _CropFrame extends StatefulWidget {
  final ScanEdit edit;
  final bool active;
  final ValueChanged<ScanEdit> onChanged;

  const _CropFrame({
    required this.edit,
    required this.active,
    required this.onChanged,
  });

  @override
  State<_CropFrame> createState() => _CropFrameState();
}

enum _Grab { none, topLeft, topRight, bottomLeft, bottomRight, move }

class _CropFrameState extends State<_CropFrame> {
  static const _hit = 30.0;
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
    if (r.contains(p)) return _Grab.move;
    return _Grab.none;
  }

  void _drag(Offset delta, Size s) {
    final e = widget.edit;
    final dx = delta.dx / s.width;
    final dy = delta.dy / s.height;
    const min = ScanEdit.minCrop;
    var l = e.left, t = e.top, r = e.right, b = e.bottom;
    switch (_grab) {
      case _Grab.topLeft:
        l = (l + dx).clamp(0.0, r - min);
        t = (t + dy).clamp(0.0, b - min);
      case _Grab.topRight:
        r = (r + dx).clamp(l + min, 1.0);
        t = (t + dy).clamp(0.0, b - min);
      case _Grab.bottomLeft:
        l = (l + dx).clamp(0.0, r - min);
        b = (b + dy).clamp(t + min, 1.0);
      case _Grab.bottomRight:
        r = (r + dx).clamp(l + min, 1.0);
        b = (b + dy).clamp(t + min, 1.0);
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
    widget.onChanged(
      e.copyWith(left: l, top: t, right: r, bottom: b),
    );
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
          onPanStart: (d) => _grab = _pick(d.localPosition, rect),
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

