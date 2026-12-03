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

/// Floating, pill-shaped glass tab bar (iOS 26 style). The selected item sits
/// in an emerald-tinted capsule.
class GlassTabBar extends StatelessWidget {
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
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.standard),
      child: GlassSurface(
        radius: height / 2,
        blur: 30,
        tint: AppColors.glassStrong,
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Row(
              children: [
                for (var i = 0; i < items.length; i++)
                  Expanded(
                    child: _GlassTab(
                      item: items[i],
                      selected: i == currentIndex,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        onTap(i);
                      },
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

class _GlassTab extends StatelessWidget {
  final GlassTabItem item;
  final bool selected;
  final VoidCallback onTap;

  const _GlassTab({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.primaryDark : AppColors.textSecondary;
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: selected
                ? AppColors.primary.withValues(
                    alpha: AppColors.dark ? 0.26 : 0.16,
                  )
                : const Color(0x00000000),
            borderRadius: BorderRadius.circular(GlassTabBar.height / 2),
            border: Border.all(
              color: selected
                  ? AppColors.glassRimBright.withValues(alpha: 0.5)
                  : const Color(0x00000000),
              width: 1,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedScale(
                scale: selected ? 1.08 : 1,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutBack,
                child: Icon(
                  selected ? item.activeIcon : item.icon,
                  size: 24,
                  color: color,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: AppTypography.caption.copyWith(
                  fontSize: 10.5,
                  height: 1.1,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
              ),
            ],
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
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed ?? () => Navigator.of(context).maybePop(),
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
