import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../services/perf/render_budget.dart';
import '../theme/app_theme.dart';

/// A [BackdropFilter] that is skipped on machines that draw in software
/// (see [RenderBudget]); the translucent fill still reads as glass.
Widget backdropBlur({required ImageFilter filter, required Widget child}) =>
    RenderBudget.lite ? child : BackdropFilter(filter: filter, child: child);

/// App-wide backdrop. Frosted surfaces blur whatever scrolls beneath them,
/// so this gives them something to pick up: a pale sky-to-mint wash topped by
/// an asymmetric-curve header layer blending sky blue into emerald.
class AppBackdrop extends StatelessWidget {
  final Widget child;
  const AppBackdrop({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AppColors.backdropTop,
            AppColors.backdropMid,
            AppColors.backdropBottom,
          ],
          stops: const [0.0, 0.38, 1.0],
        ),
      ),
      child: CustomPaint(painter: _BackdropShapesPainter(), child: child),
    );
  }
}

class _BackdropShapesPainter extends CustomPainter {
  final bool dark = AppColors.dark;
  final Color sky = AppColors.backdropShapeSky;
  final Color mint = AppColors.backdropShapeMint;
  final Color teal = AppColors.backdropShapeTeal;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;
    final a = dark ? 0.9 : 1.0;
    final bh = (h * 0.36).clamp(260.0, 340.0);

    // "Curve asymmetrical" header layer: flat top, bottom edge sweeping from a
    // rounded, deeper left corner up towards the right.
    void layer(double depth, Color from, Color to, double alpha) {
      final d = bh * depth;
      final path = Path()
        ..moveTo(0, 0)
        ..lineTo(w, 0)
        ..lineTo(w, d * 0.78)
        ..cubicTo(w * 0.80, d * 0.96, w * 0.45, d * 1.02, w * 0.14, d * 0.96)
        ..quadraticBezierTo(0, d * 0.92, 0, d * 0.64)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [
              from.withValues(alpha: alpha),
              to.withValues(alpha: alpha),
            ],
          ).createShader(Rect.fromLTWH(0, 0, w, d)),
      );
    }

    // A taller, fainter layer behind gives the stacked "opacity" depth.
    layer(1.16, mint, teal, a * 0.55);
    layer(1.0, sky, mint, a);
  }

  @override
  bool shouldRepaint(_BackdropShapesPainter old) =>
      old.dark != dark ||
      old.sky != sky ||
      old.mint != mint ||
      old.teal != teal;
}

/// Frosted "liquid glass" panel: backdrop blur with a slight saturation lift,
/// translucent fill, a specular rim that is brightest on the top-left and
/// bottom-right edges, and a soft layered lift. Use for cards, grouped lists
/// and floating bars.
class GlassSurface extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double radius;

  /// Overrides [radius] for panels with uneven corners (chat bubbles).
  final BorderRadius? borderRadius;
  final double blur;
  final Color? tint;
  final bool shadow;

  /// Optional outer sizing, so a glass card can replace a plain `Container`.
  final double? width;
  final BoxConstraints? constraints;
  final EdgeInsetsGeometry? margin;

  const GlassSurface({
    super.key,
    required this.child,
    this.padding,
    this.radius = AppRadius.card,
    this.borderRadius,
    this.blur = 18,
    this.tint,
    this.shadow = true,
    this.width,
    this.constraints,
    this.margin,
  });

  /// Blur plus a mild saturation boost so the wash behind glass stays vivid
  /// instead of going grey, like UIKit's material.
  static ImageFilter filter(double blur) => ImageFilter.compose(
    outer: const ColorFilter.matrix(<double>[
      1.18, -0.09, -0.09, 0, 0, //
      -0.09, 1.18, -0.09, 0, 0, //
      -0.09, -0.09, 1.18, 0, 0, //
      0, 0, 0, 1, 0,
    ]),
    inner: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
  );

  @override
  Widget build(BuildContext context) {
    final r = borderRadius ?? BorderRadius.circular(radius);
    final base = tint ?? AppColors.glass;
    final glass = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: shadow ? AppShadows.glass : null,
      ),
      child: ClipRRect(
        borderRadius: r,
        child: backdropBlur(
          filter: filter(blur),
          child: CustomPaint(
            foregroundPainter: _GlassRimPainter(r),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: r,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    base,
                    base.withValues(alpha: base.a * 0.78),
                  ],
                ),
              ),
              child: padding == null
                  ? child
                  : Padding(padding: padding!, child: child),
            ),
          ),
        ),
      ),
    );
    if (width == null && constraints == null && margin == null) return glass;
    return Container(
      width: width,
      constraints: constraints,
      margin: margin,
      child: glass,
    );
  }
}

/// Paints the sheen and specular rim of a [GlassSurface].
class _GlassRimPainter extends CustomPainter {
  final BorderRadius radius;
  final bool dark = AppColors.dark;
  final Color bright = AppColors.glassRimBright;
  final Color dim = AppColors.glassRimDim;

  _GlassRimPainter(this.radius);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = radius.toRRect(rect).deflate(0.6);
    // Soft light falling from the top edge.
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.fromRGBO(255, 255, 255, dark ? 0.07 : 0.28),
            const Color(0x00FFFFFF),
          ],
          stops: const [0, 0.55],
        ).createShader(rect),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            bright,
            dim,
            dim,
            bright.withValues(alpha: bright.a * 0.6),
          ],
          stops: const [0, 0.32, 0.68, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_GlassRimPainter old) =>
      old.radius != radius || old.dark != dark;
}

class GlassTabItem {
  final String label;
  final IconData icon;
  final IconData activeIcon;
  const GlassTabItem(this.label, this.icon, this.activeIcon);
}

/// Floating, pill-shaped glass tab bar (iOS 26 style). Only the selected tab
/// shows its name: it opens into an emerald-tinted capsule (icon + label) while
/// the others shrink to their icons. Every tab keeps its name for VoiceOver,
/// and each one has the key `ValueKey('tab:<label>')`.
class GlassTabBar extends StatefulWidget {
  final List<GlassTabItem> items;
  final int currentIndex;
  final ValueChanged<int> onTap;

  /// Height of the pill itself.
  static const double height = 64;

  /// Gap between the pill and the bottom safe area.
  static const double gap = 10;

  const GlassTabBar({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onTap,
  });

  @override
  State<GlassTabBar> createState() => _GlassTabBarState();
}

class _GlassTabBarState extends State<GlassTabBar>
    with SingleTickerProviderStateMixin {
  /// A closed tab never gets narrower than this (its tap target).
  static const double _minClosed = 40;

  late final AnimationController _move = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    value: 1,
  );

  /// The tab that was open before the last change (closes as [_move] runs).
  late int _from = widget.currentIndex;

  @override
  void didUpdateWidget(GlassTabBar old) {
    super.didUpdateWidget(old);
    if (old.currentIndex == widget.currentIndex) return;
    _from = old.currentIndex;
    if (MediaQuery.disableAnimationsOf(context)) {
      _move.value = 1;
    } else {
      _move.forward(from: 0);
    }
  }

  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
  }

  /// Inter arrives after the first frame (google_fonts), so labels measured
  /// with the fallback font are measured again, else "Home" shows as "Hom".
  void _fontsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_fontsChanged);
    _move.dispose();
    super.dispose();
  }

  /// 0 = icon only, 1 = fully open capsule.
  double _open(int i) {
    final t = Curves.easeOutCubic.transform(_move.value);
    if (i == widget.currentIndex) return i == _from ? 1 : t;
    if (i == _from) return 1 - t;
    return 0;
  }

  /// Width of tab [i] as an open capsule: icon + gap + label + equal padding
  /// left and right, capped so the closed tabs keep [_minClosed].
  double _capsuleWidth(BuildContext context, int i, double total) {
    final label = TextPainter(
      text: TextSpan(
        text: widget.items[i].label,
        style: _GlassTab.labelStyle(AppColors.primaryDark),
      ),
      textScaler: _GlassTab.labelScaler(context),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final width =
        label.width.ceilToDouble() +
        _GlassTab.iconSize +
        _GlassTab.labelGap +
        2 * (_GlassTab.capsulePadding + _GlassTab.rim);
    label.dispose();
    final cap = total - (widget.items.length - 1) * _minClosed;
    return width.clamp(_minClosed, math.max(_minClosed, cap)).toDouble();
  }

  /// Tab widths: an open tab is as wide as its capsule, the closed ones share
  /// what is left equally (also while a tab opens and another closes).
  List<double> _widths(BuildContext context, double total) {
    final n = widget.items.length;
    var opened = 0.0, capsules = 0.0;
    final open = [for (var i = 0; i < n; i++) _open(i)];
    final caps = [
      for (var i = 0; i < n; i++)
        open[i] > 0 ? _capsuleWidth(context, i, total) : 0.0,
    ];
    for (var i = 0; i < n; i++) {
      opened += open[i];
      capsules += open[i] * caps[i];
    }
    final closed = (total - capsules) / (n - opened);
    return [for (var i = 0; i < n; i++) closed + (caps[i] - closed) * open[i]];
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.standard),
      child: GlassSurface(
        radius: GlassTabBar.height / 2,
        blur: 30,
        tint: AppColors.glassStrong,
        child: SizedBox(
          height: GlassTabBar.height,
          child: Padding(
            // Same inset on every side, so the capsule's curve runs parallel
            // to the pill's.
            padding: const EdgeInsets.all(6),
            child: LayoutBuilder(
              builder: (context, box) => AnimatedBuilder(
                animation: _move,
                builder: (context, _) {
                  final widths = _widths(context, box.maxWidth);
                  return Row(
                    // Full height, so the open tab is a round capsule, not a
                    // strip hugging the icon.
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < widget.items.length; i++)
                        SizedBox(
                          width: widths[i],
                          child: _GlassTab(
                            key: ValueKey('tab:${widget.items[i].label}'),
                            item: widget.items[i],
                            selected: i == widget.currentIndex,
                            open: _open(i),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              widget.onTap(i);
                            },
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlassTab extends StatelessWidget {
  final GlassTabItem item;
  final bool selected;

  /// 0 = icon only, 1 = capsule with the label (animated in between).
  final double open;
  final VoidCallback onTap;

  const _GlassTab({
    super.key,
    required this.item,
    required this.selected,
    required this.open,
    required this.onTap,
  });

  static const double iconSize = 23;
  static const double labelGap = 6;

  /// Space between the capsule's edge and its icon / label, left and right.
  static const double capsulePadding = 14;

  /// The capsule's border; a bordered Container pads its child by this too.
  static const double rim = 1;

  static TextStyle labelStyle(Color color) => AppTypography.caption.copyWith(
    fontSize: 13.5,
    height: 1.1,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.1,
    color: color,
  );

  static TextScaler labelScaler(BuildContext context) =>
      MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.25);

  @override
  Widget build(BuildContext context) {
    final color = Color.lerp(
      AppColors.textSecondary,
      AppColors.primaryDark,
      open,
    )!;
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      excludeSemantics: true,
      // excludeSemantics drops the detector's tap action; screen readers
      // need this one.
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          // Glass lens: a lighter top over an emerald tint, a bright rim and a
          // soft lift, all faded in with [open].
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                AppColors.primary.withValues(
                  alpha: (AppColors.dark ? 0.30 : 0.14) * open,
                ),
                AppColors.primary.withValues(
                  alpha: (AppColors.dark ? 0.22 : 0.22) * open,
                ),
              ],
            ),
            borderRadius: BorderRadius.circular(GlassTabBar.height / 2),
            border: Border.all(
              color: AppColors.glassRimBright.withValues(
                alpha: (AppColors.dark ? 0.45 : 0.9) * open,
              ),
              width: rim,
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.primaryDark.withValues(
                  alpha: (AppColors.dark ? 0.30 : 0.14) * open,
                ),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          padding: EdgeInsets.symmetric(horizontal: capsulePadding * open),
          child: ClipRect(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  selected ? item.activeIcon : item.icon,
                  size: iconSize,
                  color: color,
                ),
                if (open > 0) ...[
                  SizedBox(width: labelGap * open),
                  Flexible(
                    child: Opacity(
                      opacity: open,
                      child: Text(
                        item.label,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.fade,
                        textScaler: labelScaler(context),
                        style: labelStyle(color),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Page scaffold that paints its own [AppBackdrop]. Cupertino page routes
/// dim whatever sits behind them with a barrier, so a transparent page would
/// look grey; owning an opaque backdrop keeps every route at full brightness
/// and lets the backdrop slide with the page during pushes.
class GlassScaffold extends StatelessWidget {
  final ObstructingPreferredSizeWidget? navigationBar;
  final Widget child;
  const GlassScaffold({super.key, this.navigationBar, required this.child});

  @override
  Widget build(BuildContext context) {
    return AppBackdrop(
      child: CupertinoPageScaffold(
        backgroundColor: const Color(0x00000000),
        navigationBar: navigationBar,
        child: child,
      ),
    );
  }
}

/// Glass toggle: frosted track that fills with emerald when on, and a
/// glossy white thumb that glides across. Same 51x31 footprint as UISwitch.
class GlassSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  const GlassSwitch({super.key, required this.value, this.onChanged});

  static const double width = 42;
  static const double height = 26;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    return Semantics(
      toggled: value,
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () {
                HapticFeedback.selectionClick();
                onChanged!(!value);
              }
            : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.5,
          child: SizedBox(
            width: width,
            height: height,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.all(2),
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(height / 2),
                gradient: value
                    ? const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xFF2CC067), AppColors.primary],
                      )
                    : LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [AppColors.inkTrack, AppColors.inkTrackEnd],
                      ),
                border: Border.all(
                  color: value
                      ? const Color(0x59FFFFFF)
                      : AppColors.glassBorder,
                  width: 1,
                ),
                boxShadow: value
                    ? const [
                        BoxShadow(
                          color: Color(0x3316A34A),
                          blurRadius: 10,
                          offset: Offset(0, 3),
                        ),
                      ]
                    : null,
              ),
              child: Container(
                width: 20,
                height: 20,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xFFFFFFFF), Color(0xFFEDF3EF)],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x33052E1A),
                      blurRadius: 5,
                      offset: Offset(0, 2),
                    ),
                    BoxShadow(
                      color: Color(0x14052E1A),
                      blurRadius: 1,
                      offset: Offset(0, 0.5),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Frosted circular back button used as the leading item of every pushed
/// page. Pops the nearest navigator.
class GlassBackButton extends StatelessWidget {
  final VoidCallback? onPressed;

  /// Defaults to the brand-coloured chevron. Tab roots use a plain arrow.
  final IconData icon;
  final Color? color;

  /// Spoken label; a close button on a modal flow says so.
  final String label;
  const GlassBackButton({
    super.key,
    this.onPressed,
    this.icon = CupertinoIcons.chevron_back,
    this.color,
    this.label = 'Back',
  });

  @override
  Widget build(BuildContext context) {
    final tap = onPressed ?? () => Navigator.of(context).maybePop();
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: tap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: AppColors.glassShadow,
                    offset: Offset(0, 3),
                    blurRadius: 10,
                  ),
                ],
              ),
              child: ClipOval(
                child: backdropBlur(
                  filter: GlassSurface.filter(14),
                  child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.glassStrong,
                      border: Border.all(color: AppColors.glassBorder),
                    ),
                    // Nudge left so the chevron looks optically centred.
                    padding: EdgeInsets.only(
                      right: icon == CupertinoIcons.chevron_back ? 2 : 0,
                    ),
                    child: Icon(
                      icon,
                      size: 20,
                      color: color ?? AppColors.primary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The leading widget for a navigation bar: [custom] if given, otherwise a
/// [GlassBackButton] when this page can pop.
Widget? glassLeading(BuildContext context, Widget? custom, bool showBack) {
  if (custom != null) return custom;
  if (showBack && (ModalRoute.of(context)?.canPop ?? false)) {
    return const GlassBackButton();
  }
  return null;
}
