import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'glass.dart';
import 'app_loader.dart';

/// iOS-style Primary Emerald Button with subtle bounce and haptic feel
class AppPrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isLoading;
  final bool isSecondary;
  final bool isOutline;
  final double? width;
  final double height;
  final double? fontSize;

  const AppPrimaryButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.isLoading = false,
    this.isSecondary = false,
    this.isOutline = false,
    this.width,
    this.height = 52.0,
    this.fontSize,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveBg = isOutline
        ? Colors.transparent
        : isSecondary
        ? AppColors.surface
        : AppColors.primary;

    final effectiveFg = isOutline
        ? AppColors.primary
        : isSecondary
        ? AppColors.textPrimary
        : Colors.white;

    final border = isOutline
        ? Border.all(color: AppColors.primary, width: 1.5)
        : isSecondary
        ? Border.all(color: AppColors.border, width: 1.0)
        : null;

    return SizedBox(
      width: width ?? double.infinity,
      height: height,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        onPressed: isLoading ? null : onPressed,
        borderRadius: BorderRadius.circular(AppRadius.button),
        color: effectiveBg,
        disabledColor: isSecondary
            ? AppColors.surface.withValues(alpha: 0.5)
            : AppColors.primary.withValues(alpha: 0.5),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.button),
            border: border,
            boxShadow: (!isOutline && !isSecondary && onPressed != null)
                ? AppShadows.primaryGlow
                : null,
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          child: isLoading
              ? AppSpinner(size: 20, color: effectiveFg)
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (icon != null) ...[
                      Icon(icon, size: 18, color: effectiveFg),
                      const SizedBox(width: AppSpacing.sm),
                    ],
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          label,
                          maxLines: 1,
                          style: AppTypography.button.copyWith(
                            color: effectiveFg,
                            fontSize: fontSize,
                          ),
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

/// Frosted Navigation Bar matching Apple HIG UIBlurEffect
class AppFrostedHeader extends StatelessWidget implements PreferredSizeWidget {
  final String? title;
  final Widget? titleWidget;
  final Widget? leading;
  final List<Widget>? actions;
  final bool showBottomBorder;

  const AppFrostedHeader({
    super.key,
    this.title,
    this.titleWidget,
    this.leading,
    this.actions,
    this.showBottomBorder = true,
  });

  @override
  Size get preferredSize => const Size.fromHeight(50.0);

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.background.withValues(alpha: 0.85),
            border: showBottomBorder
                ? Border(
                    bottom: BorderSide(color: AppColors.border, width: 0.8),
                  )
                : null,
          ),
          child: SafeArea(
            bottom: false,
            child: SizedBox(
              height: 50.0,
              child: NavigationToolbar(
                leading: leading != null
                    ? Padding(
                        padding: const EdgeInsets.only(left: 8.0),
                        child: leading,
                      )
                    : (ModalRoute.of(context)?.canPop ?? false)
                    ? CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: () => Navigator.of(context).maybePop(),
                        child: Icon(
                          CupertinoIcons.back,
                          color: AppColors.textPrimary,
                          size: 24,
                        ),
                      )
                    : null,
                middle:
                    titleWidget ??
                    (title != null
                        ? Text(
                            title!,
                            style: AppTypography.headline.copyWith(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          )
                        : null),
                trailing: actions != null
                    ? Row(mainAxisSize: MainAxisSize.min, children: actions!)
                    : null,
                centerMiddle: true,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Interactive Grounded Citation Chip linking back to textbook pages
class AppCitationChip extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final IconData icon;

  const AppCitationChip({
    super.key,
    required this.label,
    this.onTap,
    this.icon = CupertinoIcons.book,
  });

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: EdgeInsets.zero,
      onPressed: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: AppColors.citationBg,
          borderRadius: BorderRadius.circular(AppRadius.full),
          border: Border.all(color: AppColors.citationBorder, width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: AppColors.citationText),
            const SizedBox(width: 5),
            Text(
              label,
              style: AppTypography.footnote.copyWith(
                color: AppColors.citationText,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              CupertinoIcons.arrow_up_right,
              size: 11,
              color: AppColors.citationText.withValues(alpha: 0.7),
            ),
          ],
        ),
      ),
    );
  }
}

/// Verified Grounded / AI Source Badge
enum SourceBadgeType {
  fromUploadedNotes,
  generalAiKnowledge,
  notFoundInNotes,
  syllabusActive,
}

class AppSourceBadge extends StatelessWidget {
  final SourceBadgeType type;
  final String? customText;

  const AppSourceBadge({super.key, required this.type, this.customText});

  @override
  Widget build(BuildContext context) {
    Color bg;
    Color fg;
    Color border;
    IconData icon;
    String text;

    switch (type) {
      case SourceBadgeType.fromUploadedNotes:
        bg = AppColors.softMint;
        fg = AppColors.primary;
        border = AppColors.primary.withValues(alpha: 0.25);
        icon = CupertinoIcons.checkmark_seal_fill;
        text = customText ?? "From Uploaded Notes";
        break;
      case SourceBadgeType.generalAiKnowledge:
        bg = AppColors.blueBadgeBg;
        fg = AppColors.blueBadgeText;
        border = AppColors.blueBadgeBorder;
        icon = CupertinoIcons.globe;
        text = customText ?? "General AI Knowledge";
        break;
      case SourceBadgeType.notFoundInNotes:
        bg = AppColors.amberBadgeBg;
        fg = AppColors.amberBadgeText;
        border = AppColors.amberBadgeBorder;
        icon = CupertinoIcons.exclamationmark_triangle_fill;
        text = customText ?? "Not Found in Notes";
        break;
      case SourceBadgeType.syllabusActive:
        bg = AppColors.softMint;
        fg = AppColors.primary;
        border = AppColors.primary.withValues(alpha: 0.2);
        icon = CupertinoIcons.sparkles;
        text = customText ?? "Syllabus Grounded";
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.full),
        border: Border.all(color: border, width: 0.9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 4),
          Text(
            text,
            style: AppTypography.footnote.copyWith(
              color: fg,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Elevated Card Container with iOS soft shadow & hairline border
class AppCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;
  final Color? backgroundColor;
  final double radius;
  final Border? border;

  const AppCard({
    super.key,
    required this.child,
    this.padding,
    this.onTap,
    this.backgroundColor,
    this.radius = AppRadius.card,
    this.border,
  });

  @override
  Widget build(BuildContext context) {
    final content = GlassSurface(
      radius: radius,
      tint: backgroundColor,
      padding: padding ?? const EdgeInsets.all(AppSpacing.standard),
      child: child,
    );

    if (onTap != null) {
      return _PressableOpacity(onTap: onTap!, child: content);
    }
    return content;
  }
}

/// iOS-style tap feedback (opacity dip) that, unlike CupertinoButton,
/// keeps the child's full available width.
class _PressableOpacity extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;

  const _PressableOpacity({required this.child, required this.onTap});

  @override
  State<_PressableOpacity> createState() => _PressableOpacityState();
}

class _PressableOpacityState extends State<_PressableOpacity> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      onTap: widget.onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: (_) => _setPressed(true),
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        child: AnimatedOpacity(
          opacity: _pressed ? 0.6 : 1.0,
          duration: const Duration(milliseconds: 120),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Official StudyBuddy logo: a glossy emerald-to-teal tile with an open book
/// and a spark ([showBadge]) drawn as vectors, so it stays crisp at any size.
class AppLogoWidget extends StatelessWidget {
  final double size;
  final bool showBadge;

  const AppLogoWidget({super.key, this.size = 80, this.showBadge = true});

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.26);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF3DD68C), Color(0xFF16A34A), Color(0xFF0B7A5A)],
          stops: [0.0, 0.5, 1.0],
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF16A34A).withValues(alpha: 0.38),
            blurRadius: size * 0.3,
            offset: Offset(0, size * 0.12),
            spreadRadius: -size * 0.02,
          ),
          BoxShadow(
            color: const Color(0xFF053D2E).withValues(alpha: 0.22),
            blurRadius: size * 0.06,
            offset: Offset(0, size * 0.02),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Soft light pooling in the top-left, deeper tone at the base.
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.7, -0.8),
                  radius: 1.0,
                  colors: [
                    Colors.white.withValues(alpha: 0.30),
                    Colors.white.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.center,
                  end: Alignment.bottomCenter,
                  colors: [
                    const Color(0x00000000),
                    const Color(0xFF053D2E).withValues(alpha: 0.22),
                  ],
                ),
              ),
            ),
            CustomPaint(painter: _LogoMarkPainter(showBadge)),
            // Hairline glass rim, brightest at the top edge.
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.35),
                  width: size >= 64 ? 1.2 : 1,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Paints the open-book mark and spark of [AppLogoWidget] in a unit box.
class _LogoMarkPainter extends CustomPainter {
  final bool showBadge;
  const _LogoMarkPainter(this.showBadge);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    Offset p(double x, double y) => Offset(x * s, y * s);

    Path page({required bool right}) {
      double x(double v) => right ? 1 - v : v;
      // Page edge sits just off the spine so the two pages read as a gutter.
      final spine = right ? 0.515 : 0.485;
      return Path()
        ..moveTo(p(spine, 0.45).dx, p(spine, 0.45).dy)
        ..cubicTo(
          p(x(0.41), 0.385).dx,
          p(x(0.41), 0.385).dy,
          p(x(0.29), 0.365).dx,
          p(x(0.29), 0.365).dy,
          p(x(0.19), 0.385).dx,
          p(x(0.19), 0.385).dy,
        )
        ..lineTo(p(x(0.19), 0.69).dx, p(x(0.19), 0.69).dy)
        ..cubicTo(
          p(x(0.29), 0.67).dx,
          p(x(0.29), 0.67).dy,
          p(x(0.41), 0.69).dx,
          p(x(0.41), 0.69).dy,
          p(spine, 0.755).dx,
          p(spine, 0.755).dy,
        )
        ..close();
    }

    final left = page(right: false);
    final rightPage = page(right: true);

    // Soft contact shadow under the book.
    final shadow = Paint()
      ..color = const Color(0xFF053D2E).withValues(alpha: 0.32)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, s * 0.03);
    canvas.save();
    canvas.translate(0, s * 0.03);
    canvas.drawPath(left, shadow);
    canvas.drawPath(rightPage, shadow);
    canvas.restore();

    final fill = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFFFFFFFF), Color(0xFFD9F7E6)],
      ).createShader(Rect.fromLTWH(0, s * 0.36, s, s * 0.4));
    canvas.drawPath(left, fill);
    canvas.drawPath(rightPage, fill);

    if (showBadge) {
      // Four-point spark above the right page.
      final c = p(0.72, 0.25);
      final r = s * 0.10;
      final k = r * 0.24;
      final spark = Path()
        ..moveTo(c.dx, c.dy - r)
        ..quadraticBezierTo(c.dx + k, c.dy - k, c.dx + r, c.dy)
        ..quadraticBezierTo(c.dx + k, c.dy + k, c.dx, c.dy + r)
        ..quadraticBezierTo(c.dx - k, c.dy + k, c.dx - r, c.dy)
        ..quadraticBezierTo(c.dx - k, c.dy - k, c.dx, c.dy - r)
        ..close();
      canvas.drawPath(spark, Paint()..color = const Color(0xFFD9F7E6));
    }
  }

  @override
  bool shouldRepaint(_LogoMarkPainter old) => old.showBadge != showBadge;
}

/// Native Apple iOS HIG Sign Out Confirmation Popup Dialog / Action Sheet
class AppSignOutDialog {
  AppSignOutDialog._();

  /// Shows an iOS-style Cupertino Action Sheet / Modal confirmation for signing out
  static Future<bool> show(
    BuildContext context, {
    required VoidCallback onConfirmSignOut,
    String userName = 'Jane Doe',
    String email = 'jane.doe@oxford.edu',
  }) async {
    final result = await showCupertinoModalPopup<bool>(
      context: context,
      barrierDismissible: true,
      builder: (BuildContext dialogContext) {
        return CupertinoActionSheet(
          title: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  CupertinoIcons.arrow_right_square_fill,
                  size: 18,
                  color: AppColors.primaryDark,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'Sign Out of StudyBuddy',
                style: AppTypography.headline.copyWith(
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          message: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Are you sure you want to sign out as $userName ($email)?\nYour local offline notes and citation history will remain saved safely in your account.',
              style: AppTypography.caption.copyWith(
                color: AppColors.textSecondary,
                height: 1.4,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          actions: [
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () {
                Navigator.of(dialogContext).pop(true);
                onConfirmSignOut();
              },
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    CupertinoIcons.square_arrow_right,
                    size: 18,
                    color: CupertinoColors.destructiveRed,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Sign Out',
                    style: AppTypography.headline.copyWith(
                      color: CupertinoColors.destructiveRed,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
          cancelButton: CupertinoActionSheetAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(
              'Cancel',
              style: AppTypography.headline.copyWith(
                color: AppColors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        );
      },
    );

    return result ?? false;
  }
}
