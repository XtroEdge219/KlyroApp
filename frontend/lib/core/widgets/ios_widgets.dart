import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart' show Colors, Material, Divider;

import '../../models/models.dart';
import '../services/perf/render_budget.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'glass.dart';
import 'app_loader.dart';

// ──────────────────────────── Navigation helpers ────────────────────────────

/// Pushes [page] on the nearest navigator (stays inside the current tab).
Future<T?> pushPage<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(AppPageRoute<T>(builder: (_) => page));

/// Pushes [page] on the root navigator so it covers the tab bar. Use for
/// immersive flows (taking a test, scanning, grading).
Future<T?> pushFullScreen<T>(
  BuildContext context,
  Widget page, {
  bool fullscreenDialog = false,
}) => Navigator.of(context, rootNavigator: true).push<T>(
  AppPageRoute<T>(builder: (_) => page, fullscreenDialog: fullscreenDialog),
);

// ──────────────────────────── Page scaffolds ────────────────────────────

/// Standard scrolling page with an iOS large-title navigation bar.
///
/// Pass either [children] (laid out in a padded column of slivers) or raw
/// [slivers]. [bottom] is pinned under the scroll view (above the keyboard).
class AppPage extends StatelessWidget {
  final String title;
  final String? previousPageTitle;
  final Widget? leading;
  final Widget? trailing;
  final bool largeTitle;
  final List<Widget> children;
  final List<Widget>? slivers;
  final Widget? bottom;
  final EdgeInsetsGeometry padding;
  final Future<void> Function()? onRefresh;
  final bool showBackButton;

  /// With [largeTitle] off, hides the compact bar too so the page can open
  /// with its own header (the student Home greeting).
  final bool showNavigationBar;

  const AppPage({
    super.key,
    required this.title,
    this.showNavigationBar = true,
    this.previousPageTitle,
    this.leading,
    this.trailing,
    this.largeTitle = true,
    this.children = const [],
    this.slivers,
    this.bottom,
    this.padding = const EdgeInsets.fromLTRB(
      AppSpacing.standard,
      AppSpacing.sm,
      AppSpacing.standard,
      AppSpacing.xl,
    ),
    this.onRefresh,
    this.showBackButton = true,
  });

  @override
  Widget build(BuildContext context) {
    final bar = CupertinoSliverNavigationBar(
      largeTitle: Text(title),
      previousPageTitle: previousPageTitle,
      leading: glassLeading(context, leading, showBackButton),
      trailing: trailing,
      automaticallyImplyLeading: false,
      backgroundColor: AppColors.glass,
      border: Border(
        bottom: BorderSide(color: AppColors.glassEdge, width: 0.5),
      ),
      stretch: false,
    );

    // Builder: the compact bar floats over the content, and only the context
    // *inside* the scaffold knows how tall it is (the spacer below needs that).
    final scroll = Builder(
      builder: (context) => CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: [
          if (largeTitle)
            bar
          else
            SliverToBoxAdapter(
              child: SizedBox(height: MediaQuery.paddingOf(context).top),
            ),
          if (onRefresh != null)
            CupertinoSliverRefreshControl(onRefresh: onRefresh),
          ...?slivers,
          if (children.isNotEmpty)
            SliverPadding(
              padding: padding,
              sliver: SliverList(delegate: SliverChildListDelegate(children)),
            ),
          // Space so the last item never hides behind the tab bar.
          SliverToBoxAdapter(
            child: SizedBox(
              height:
                  AppSpacing.sm +
                  (bottom == null ? MediaQuery.paddingOf(context).bottom : 0),
            ),
          ),
        ],
      ),
    );

    return GlassScaffold(
      navigationBar: largeTitle || !showNavigationBar
          ? null
          : CupertinoNavigationBar(
              middle: Text(title),
              previousPageTitle: previousPageTitle,
              leading: glassLeading(context, leading, showBackButton),
              trailing: trailing,
              automaticallyImplyLeading: false,
              backgroundColor: AppColors.glass,
              border: Border(
                bottom: BorderSide(color: AppColors.glassEdge, width: 0.5),
              ),
            ),
      child: bottom == null
          ? scroll
          : Column(
              children: [
                Expanded(child: scroll),
                AppBottomBar(child: bottom!),
              ],
            ),
    );
  }
}

/// Non-scrolling (or self-scrolling) page with a compact navigation bar.
/// Use for focused flows: test taking, chat, flashcards, grading.
class AppFlowPage extends StatelessWidget {
  final String title;
  final Widget? titleWidget;
  final Widget? leading;
  final Widget? trailing;
  final Widget child;
  final Widget? bottom;
  final String? previousPageTitle;
  final bool showBackButton;

  const AppFlowPage({
    super.key,
    this.title = '',
    this.titleWidget,
    this.leading,
    this.trailing,
    required this.child,
    this.bottom,
    this.previousPageTitle,
    this.showBackButton = true,
  });

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: titleWidget ?? Text(title),
        leading: glassLeading(context, leading, showBackButton),
        trailing: trailing,
        previousPageTitle: previousPageTitle,
        automaticallyImplyLeading: false,
        backgroundColor: AppColors.glass,
        border: Border(
          bottom: BorderSide(color: AppColors.glassEdge, width: 0.5),
        ),
      ),
      child: SafeArea(
        bottom: bottom == null,
        child: Column(
          children: [
            Expanded(child: child),
            if (bottom != null) AppBottomBar(child: bottom!),
          ],
        ),
      ),
    );
  }
}

/// Action area pinned to the bottom of a page. Transparent, so the page
/// background shows through and only the buttons themselves are drawn.
class AppBottomBar extends StatelessWidget {
  final Widget child;
  const AppBottomBar({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        AppSpacing.md,
        AppSpacing.standard,
        AppSpacing.md,
      ),
      child: SafeArea(top: false, child: child),
    );
  }
}

/// Plain navigation bar text button (“Cancel”, “Done”, “Edit”).
class AppNavTextButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool bold;
  final bool destructive;

  const AppNavTextButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.bold = false,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size(44, 44),
      onPressed: onPressed,
      child: Text(
        label,
        style: AppTypography.body.copyWith(
          color: onPressed == null
              ? AppColors.textMuted
              : destructive
              ? AppColors.error
              : AppColors.primary,
          fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
          fontSize: 17,
        ),
      ),
    );
  }
}

/// Icon-only navigation bar button with a 44pt hit target.
class AppNavIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onPressed;
  final String? semanticLabel;
  final Color? color;
  final int badge;

  const AppNavIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.semanticLabel,
    this.color,
    this.badge = 0,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: const Size(44, 44),
        onPressed: onPressed,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(icon, size: 24, color: color ?? AppColors.primary),
            if (badge > 0)
              Positioned(
                right: -4,
                top: -3,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 16),
                  height: 16,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(
                    color: AppColors.error,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.background, width: 1.5),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '$badge',
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                      height: 1.1,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ──────────────────────────── Grouped lists ────────────────────────────

/// iOS inset-grouped section: optional header, rounded container with
/// hairline separators, optional footer.
class AppSection extends StatelessWidget {
  final String? header;
  final String? footer;
  final Widget? headerTrailing;
  final List<Widget> children;
  final EdgeInsetsGeometry margin;

  const AppSection({
    super.key,
    this.header,
    this.footer,
    this.headerTrailing,
    required this.children,
    this.margin = const EdgeInsets.only(bottom: AppSpacing.xl),
  });

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      items.add(children[i]);
      if (i != children.length - 1) {
        items.add(
          Padding(
            padding: EdgeInsets.only(left: AppSpacing.standard),
            child: SizedBox(
              height: 0.5,
              child: ColoredBox(color: AppColors.glassEdge),
            ),
          ),
        );
      }
    }
    return Padding(
      padding: margin,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (header != null || headerTrailing != null)
            Padding(
              padding: const EdgeInsets.only(
                left: 4,
                right: 4,
                bottom: AppSpacing.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      header?.toUpperCase() ?? '',
                      style: AppTypography.caption.copyWith(
                        letterSpacing: 0.4,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  ?headerTrailing,
                ],
              ),
            ),
          // Full width even when the content is narrower (e.g. a chip Wrap).
          SizedBox(
            width: double.infinity,
            child: GlassSurface(child: Column(children: items)),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.only(
                left: 4,
                right: 4,
                top: AppSpacing.sm,
              ),
              child: Text(footer!, style: AppTypography.caption),
            ),
        ],
      ),
    );
  }
}

/// Prominent section title used outside grouped lists ("Recent", "Classes").
class AppSectionTitle extends StatelessWidget {
  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;
  final EdgeInsetsGeometry padding;

  const AppSectionTitle(
    this.title, {
    super.key,
    this.actionLabel,
    this.onAction,
    this.padding = const EdgeInsets.only(
      top: AppSpacing.sm,
      bottom: AppSpacing.md,
    ),
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(child: Text(title, style: AppTypography.title3)),
          if (actionLabel != null)
            CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(44, 32),
              onPressed: onAction,
              child: Text(
                actionLabel!,
                style: AppTypography.bodySecondary.copyWith(
                  color: AppColors.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Rounded-square tinted icon used as a leading glyph in rows and tiles.
class AppIconBadge extends StatelessWidget {
  final IconData icon;
  final Color color;
  final Color? background;
  final double size;

  const AppIconBadge({
    super.key,
    required this.icon,
    this.color = AppColors.primary,
    this.background,
    this.size = 32,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: background ?? color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      child: Icon(icon, size: size * 0.55, color: color),
    );
  }
}

/// A single 44pt+ list row.
class AppRow extends StatefulWidget {
  final IconData? icon;
  final Color iconColor;
  final Widget? leading;
  final String title;
  final String? subtitle;
  final String? value;
  final Widget? trailing;
  final bool chevron;
  final bool destructive;
  final VoidCallback? onTap;
  final int subtitleLines;

  /// Long titles (file names, document titles) end in an ellipsis after this
  /// many lines; null shows the whole title.
  final int? titleLines;

  const AppRow({
    super.key,
    this.icon,
    this.iconColor = AppColors.primary,
    this.leading,
    required this.title,
    this.subtitle,
    this.value,
    this.trailing,
    this.chevron = false,
    this.destructive = false,
    this.onTap,
    this.subtitleLines = 2,
    this.titleLines = 2,
  });

  @override
  State<AppRow> createState() => _AppRowState();
}

class _AppRowState extends State<AppRow> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final lead =
        widget.leading ??
        (widget.icon != null
            ? AppIconBadge(
                icon: widget.icon!,
                color: widget.destructive ? AppColors.error : widget.iconColor,
              )
            : null);

    final content = Container(
      constraints: const BoxConstraints(minHeight: 52),
      color: _down ? AppColors.inkSoft : const Color(0x00000000),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.standard,
        vertical: AppSpacing.md,
      ),
      child: Row(
        children: [
          if (lead != null) ...[lead, const SizedBox(width: AppSpacing.md)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  maxLines: widget.titleLines,
                  overflow: widget.titleLines == null ? null : TextOverflow.ellipsis,
                  style: AppTypography.body.copyWith(
                    fontSize: 16,
                    color: widget.destructive
                        ? AppColors.error
                        : AppColors.textPrimary,
                  ),
                ),
                if (widget.subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    widget.subtitle!,
                    maxLines: widget.subtitleLines,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.bodySecondary.copyWith(fontSize: 13),
                  ),
                ],
              ],
            ),
          ),
          if (widget.value != null) ...[
            const SizedBox(width: AppSpacing.sm),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.4,
              ),
              child: Text(
                widget.value!,
                maxLines: 1,
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.body.copyWith(
                  fontSize: 16,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          ],
          if (widget.trailing != null) ...[
            const SizedBox(width: AppSpacing.sm),
            widget.trailing!,
          ],
          if (widget.chevron) ...[
            const SizedBox(width: AppSpacing.sm),
            Icon(
              CupertinoIcons.chevron_right,
              size: 14,
              color: AppColors.textMuted,
            ),
          ],
        ],
      ),
    );

    if (widget.onTap == null) return content;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      child: content,
    );
  }
}

/// Row with a native-looking switch.
class AppSwitchRow extends StatelessWidget {
  final IconData? icon;
  final Color iconColor;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const AppSwitchRow({
    super.key,
    this.icon,
    this.iconColor = AppColors.primary,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return AppRow(
      icon: icon,
      iconColor: iconColor,
      title: title,
      subtitle: subtitle,
      onTap: () => onChanged(!value),
      trailing: GlassSwitch(value: value, onChanged: onChanged),
    );
  }
}

// ──────────────────────────── Cards & content ────────────────────────────

/// Tappable surface that dips in opacity like native iOS controls.
class AppTap extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double pressedOpacity;

  const AppTap({
    super.key,
    required this.child,
    required this.onTap,
    this.pressedOpacity = 0.6,
  });

  @override
  State<AppTap> createState() => _AppTapState();
}

class _AppTapState extends State<AppTap> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onTapDown: widget.onTap == null
          ? null
          : (_) => setState(() => _down = true),
      onTapUp: widget.onTap == null
          ? null
          : (_) => setState(() => _down = false),
      onTapCancel: widget.onTap == null
          ? null
          : () => setState(() => _down = false),
      child: AnimatedOpacity(
        opacity: _down ? widget.pressedOpacity : 1,
        duration: const Duration(milliseconds: 100),
        child: widget.child,
      ),
    );
  }
}

/// Small filter / choice chip (min 36pt tall, comfortable to tap).
class AppChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final IconData? icon;

  const AppChip({
    super.key,
    required this.label,
    this.selected = false,
    this.onTap,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return AppTap(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        constraints: const BoxConstraints(minHeight: 36),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.glassStrong,
          borderRadius: BorderRadius.circular(AppRadius.full),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.glassBorder,
            width: 1,
          ),
        ),
        child: Center(
          widthFactor: 1,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 15,
                  color: selected ? Colors.white : AppColors.textSecondary,
                ),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label,
                  style: AppTypography.bodySecondary.copyWith(
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.white : AppColors.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Status pill ("GRADED", "Needs review"…). Tone picks the colours.
enum AppTone { success, warning, danger, info, neutral }

class AppPill extends StatelessWidget {
  final String label;
  final AppTone tone;
  final IconData? icon;

  const AppPill(
    this.label, {
    super.key,
    this.tone = AppTone.neutral,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (tone) {
      AppTone.success => (AppColors.successBg, AppColors.citationText),
      AppTone.warning => (AppColors.warningBg, AppColors.amberBadgeText),
      AppTone.danger => (AppColors.errorBg, AppColors.errorText),
      AppTone.info => (AppColors.infoBg, AppColors.blueBadgeText),
      AppTone.neutral => (
        AppColors.surfaceContainerLow,
        AppColors.textSecondary,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.full),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 4),
          ],
          // Long labels (e.g. a topic on a 320 pt phone) end in "…" instead
          // of overflowing; loose fit keeps the pill hugging short labels.
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: fg,
                letterSpacing: 0.1,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AppAvatar extends StatelessWidget {
  final String initials;
  final double size;
  final Color color;

  /// Profile picture; the initials show when there is none, while it is
  /// still [loading], and if the image can't be decoded.
  final ImageProvider? image;

  /// A picture exists but is still being downloaded.
  final bool loading;

  const AppAvatar(
    this.initials, {
    super.key,
    this.size = 40,
    this.color = AppColors.primary,
    this.image,
    this.loading = false,
  });

  @override
  Widget build(BuildContext context) {
    final initialsFace = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        shape: BoxShape.circle,
      ),
      child: Text(
        initials,
        style: TextStyle(
          fontSize: size * 0.38,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
    if (image == null && !loading) return initialsFace;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          initialsFace,
          if (image != null)
            DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.glassBorder, width: 1),
              ),
              child: ClipOval(
                child: Image(
                  image: image!,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  // Corrupt or unreadable bytes fall back to the initials.
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  frameBuilder: (_, child, frame, sync) => sync
                      ? child
                      : AnimatedOpacity(
                          opacity: frame == null ? 0 : 1,
                          duration: const Duration(milliseconds: 180),
                          child: child,
                        ),
                ),
              ),
            )
          else
            Center(
              child: AppSpinner(size: size * 0.4, color: color),
            ),
        ],
      ),
    );
  }
}

class AppProgressBar extends StatelessWidget {
  final double value;
  final double height;
  final Color color;

  const AppProgressBar({
    super.key,
    required this.value,
    this.height = 6,
    this.color = AppColors.primary,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: Stack(
        children: [
          Container(height: height, color: AppColors.surfaceContainer),
          FractionallySizedBox(
            widthFactor: value.clamp(0.0, 1.0),
            child: Container(height: height, color: color),
          ),
        ],
      ),
    );
  }
}

/// Big number + caption used in stat grids.
class AppStat extends StatelessWidget {
  final String value;
  final String label;
  final IconData? icon;
  final Color color;

  const AppStat({
    super.key,
    required this.value,
    required this.label,
    this.icon,
    this.color = AppColors.primary,
  });

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 18, color: color),
            const SizedBox(height: AppSpacing.sm),
          ],
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: AppTypography.title1),
          ),
          const SizedBox(height: 2),
          Text(label, style: AppTypography.caption, maxLines: 2),
        ],
      ),
    );
  }
}

class AppEmptyState extends StatelessWidget {
  final IconData? icon;

  /// Replaces the round [icon] badge with a custom illustration.
  final Widget? art;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  const AppEmptyState({
    super.key,
    this.icon,
    this.art,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  }) : assert(icon != null || art != null);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xl,
        vertical: AppSpacing.section,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          art ??
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 30, color: AppColors.primaryDark),
              ),
          const SizedBox(height: AppSpacing.standard),
          Text(title, style: AppTypography.title3, textAlign: TextAlign.center),
          const SizedBox(height: AppSpacing.xs),
          Text(
            message,
            style: AppTypography.bodySecondary,
            textAlign: TextAlign.center,
          ),
          if (actionLabel != null) ...[
            const SizedBox(height: AppSpacing.xl),
            AppButton(label: actionLabel!, onPressed: onAction, expand: false),
          ],
        ],
      ),
    );
  }
}

// ──────────────────────────── Buttons ────────────────────────────

enum AppButtonStyle { filled, tinted, outline, plain, destructive }

/// 50pt iOS button. [expand] stretches to full width.
class AppButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final AppButtonStyle style;
  final bool loading;
  final bool expand;
  final double height;

  /// Puts [icon] after the label instead of before it.
  final bool iconAfter;

  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.iconAfter = false,
    this.style = AppButtonStyle.filled,
    this.loading = false,
    this.expand = true,
    this.height = 50,
  });

  @override
  Widget build(BuildContext context) {
    final disabled = onPressed == null && !loading;
    final radius = BorderRadius.circular(AppRadius.button);
    final (fg, fill, borderColor, shadow) = switch (style) {
      AppButtonStyle.filled => (
        Colors.white,
        const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF22B358), AppColors.primary],
        ),
        const Color(0x33FFFFFF),
        AppShadows.primaryGlow,
      ),
      AppButtonStyle.tinted => (
        AppColors.primaryDark,
        LinearGradient(
          colors: [
            AppColors.primary.withValues(alpha: 0.16),
            AppColors.primary.withValues(alpha: 0.12),
          ],
        ),
        AppColors.primary.withValues(alpha: 0.2),
        const <BoxShadow>[],
      ),
      AppButtonStyle.outline => (
        AppColors.textPrimary,
        LinearGradient(colors: [AppColors.glassStrong, AppColors.glass]),
        AppColors.glassBorder,
        [
          BoxShadow(
            color: AppColors.inkFaint,
            offset: Offset(0, 2),
            blurRadius: 8,
          ),
        ],
      ),
      AppButtonStyle.plain => (
        AppColors.primary,
        null,
        const Color(0x00000000),
        const <BoxShadow>[],
      ),
      AppButtonStyle.destructive => (
        AppColors.error,
        LinearGradient(
          colors: [
            AppColors.error.withValues(alpha: 0.14),
            AppColors.error.withValues(alpha: 0.10),
          ],
        ),
        AppColors.error.withValues(alpha: 0.18),
        const <BoxShadow>[],
      ),
    };

    final content = loading
        ? AppSpinner(size: 20, color: fg)
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null && !iconAfter) ...[
                Icon(icon, size: 19, color: fg),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.button.copyWith(color: fg),
                ),
              ),
              if (icon != null && iconAfter) ...[
                const SizedBox(width: 8),
                Icon(icon, size: 19, color: fg),
              ],
            ],
          );

    final button = Opacity(
      opacity: disabled ? 0.45 : 1,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: Size(expand ? 0 : 44, height),
        pressedOpacity: 0.7,
        borderRadius: radius,
        onPressed: loading ? null : onPressed,
        child: Container(
          height: height,
          padding: EdgeInsets.symmetric(
            horizontal: expand ? AppSpacing.md : 20,
          ),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            gradient: fill,
            borderRadius: radius,
            border: fill == null
                ? null
                : Border.all(color: borderColor, width: 1),
            boxShadow: disabled ? null : shadow,
          ),
          child: content,
        ),
      ),
    );
    return expand ? SizedBox(width: double.infinity, child: button) : button;
  }
}

// ──────────────────────────── Inputs ────────────────────────────

/// Labelled text field with optional validation message.
class AppTextField extends StatefulWidget {
  final String? label;
  final String? placeholder;
  final TextEditingController? controller;
  final String? errorText;
  final String? helperText;
  final bool obscure;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final int minLines;
  final int maxLines;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final Widget? prefix;
  final Widget? suffix;
  final bool autofocus;
  final TextCapitalization textCapitalization;
  final List<TextInputFormatter>? inputFormatters;
  final FocusNode? focusNode;

  const AppTextField({
    super.key,
    this.label,
    this.placeholder,
    this.controller,
    this.errorText,
    this.helperText,
    this.obscure = false,
    this.keyboardType,
    this.textInputAction,
    this.minLines = 1,
    this.maxLines = 1,
    this.onChanged,
    this.onSubmitted,
    this.prefix,
    this.suffix,
    this.autofocus = false,
    this.textCapitalization = TextCapitalization.none,
    this.inputFormatters,
    this.focusNode,
  });

  @override
  State<AppTextField> createState() => _AppTextFieldState();
}

class _AppTextFieldState extends State<AppTextField> {
  FocusNode? _own;
  FocusNode get _node => widget.focusNode ?? (_own ??= FocusNode());
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _node.addListener(_onFocus);
  }

  @override
  void didUpdateWidget(AppTextField old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      (old.focusNode ?? _own)?.removeListener(_onFocus);
      _node.addListener(_onFocus);
    }
  }

  void _onFocus() {
    if (_focused != _node.hasFocus) setState(() => _focused = _node.hasFocus);
  }

  @override
  void dispose() {
    _node.removeListener(_onFocus);
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final label = w.label;
    final hasError = w.errorText != null;
    final singleLine = w.obscure || w.maxLines == 1;
    // Single-line fields use a tight, evenly split line box so the text and
    // placeholder sit on the same centre line as the prefix/suffix icons
    // (body's 1.45 height pushes Inter's glyphs below centre).
    final fieldText = AppTypography.body.copyWith(
      fontSize: 16,
      height: singleLine ? 1.25 : null,
      leadingDistribution: TextLeadingDistribution.even,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null) ...[
          Text(
            label,
            style: AppTypography.bodySecondary.copyWith(
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
        ],
        AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.input),
            boxShadow: _focused && !hasError
                ? [
                    BoxShadow(
                      color: AppColors.primary.withValues(alpha: 0.22),
                      blurRadius: 0,
                      spreadRadius: 3,
                    ),
                  ]
                : null,
          ),
          child: CupertinoTextField(
            controller: w.controller,
            focusNode: _node,
            placeholder: w.placeholder,
            obscureText: w.obscure,
            keyboardType: w.keyboardType,
            textInputAction: w.textInputAction,
            minLines: w.minLines,
            maxLines: w.obscure ? 1 : w.maxLines,
            autofocus: w.autofocus,
            textCapitalization: w.textCapitalization,
            inputFormatters: w.inputFormatters,
            onChanged: w.onChanged,
            onSubmitted: w.onSubmitted,
            style: fieldText,
            // textMuted is too faint to read as a hint (2.5:1 on the field).
            placeholderStyle: fieldText.copyWith(
              color: AppColors.textSecondary.withValues(alpha: 0.85),
            ),
            cursorColor: AppColors.primary,
            cursorHeight: singleLine ? 20 : null,
            padding: EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: singleLine ? 12 : 13,
            ),
            prefix: w.prefix == null
                ? null
                : Padding(
                    padding: const EdgeInsets.only(left: AppSpacing.md),
                    child: w.prefix,
                  ),
            suffix: w.suffix == null
                ? null
                : Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.sm),
                    child: w.suffix,
                  ),
            decoration: BoxDecoration(
              color: AppColors.dark
                  ? const Color(0x1AFFFFFF)
                  : AppColors.glassStrong,
              borderRadius: BorderRadius.circular(AppRadius.input),
              border: Border.all(
                color: hasError
                    ? AppColors.error
                    : _focused
                    ? AppColors.primary
                    : AppColors.inkMedium,
                width: hasError || _focused ? 1.4 : 1,
              ),
            ),
          ),
        ),
        if (hasError || w.helperText != null) ...[
          const SizedBox(height: 6),
          Text(
            w.errorText ?? w.helperText!,
            style: AppTypography.caption.copyWith(
              color: hasError ? AppColors.error : AppColors.textSecondary,
            ),
          ),
        ],
      ],
    );
  }
}

/// Show/hide eye for a password [AppTextField] (`suffix:`).
class AppPasswordToggle extends StatelessWidget {
  final bool obscured;
  final VoidCallback onTap;
  const AppPasswordToggle({
    super.key,
    required this.obscured,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size(36, 36),
      onPressed: onTap,
      child: Icon(
        obscured ? CupertinoIcons.eye_slash : CupertinoIcons.eye,
        size: 20,
        color: AppColors.textMuted,
        semanticLabel: obscured ? 'Show password' : 'Hide password',
      ),
    );
  }
}

/// Native segmented control (UISegmentedControl look).
class AppSegmented<T extends Object> extends StatelessWidget {
  final Map<T, String> options;
  final T value;
  final ValueChanged<T> onChanged;

  const AppSegmented({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: CupertinoSlidingSegmentedControl<T>(
        groupValue: value,
        backgroundColor: AppColors.inkSoft,
        thumbColor: AppColors.dark
            ? const Color(0xFF41544A)
            : AppColors.surface,
        padding: const EdgeInsets.all(3),
        children: {
          for (final e in options.entries)
            e.key: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 6),
              child: Text(
                e.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.bodySecondary.copyWith(
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
        },
        onValueChanged: (v) {
          if (v != null) onChanged(v);
        },
      ),
    );
  }
}

/// Label + minus / value / plus. 44pt buttons.
class AppStepper extends StatelessWidget {
  final int value;
  final int min;
  final int max;
  final int step;
  final ValueChanged<int> onChanged;
  final String Function(int)? format;

  const AppStepper({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 999,
    this.step = 1,
    this.format,
  });

  @override
  Widget build(BuildContext context) {
    Widget btn(IconData icon, bool enabled, VoidCallback tap, String label) {
      return Semantics(
        button: true,
        label: label,
        child: CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: const Size(44, 44),
          onPressed: enabled ? tap : null,
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: enabled
                  ? AppColors.primaryLight
                  : AppColors.surfaceContainerLow,
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              size: 16,
              color: enabled ? AppColors.primaryDark : AppColors.textMuted,
            ),
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        btn(
          CupertinoIcons.minus,
          value > min,
          () => onChanged((value - step).clamp(min, max)),
          'Decrease',
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 40),
          child: Text(
            format?.call(value) ?? '$value',
            textAlign: TextAlign.center,
            style: AppTypography.headline,
          ),
        ),
        btn(
          CupertinoIcons.plus,
          value < max,
          () => onChanged((value + step).clamp(min, max)),
          'Increase',
        ),
      ],
    );
  }
}

// ──────────────────────────── Overlays ────────────────────────────

/// Keyboard-aware bottom sheet with a grabber, title and “Done” action.
/// Returns whatever the sheet pops with.
Future<T?> showAppSheet<T>(
  BuildContext context, {
  required String title,
  required Widget Function(BuildContext sheetContext) builder,
  String? doneLabel = 'Done',
  VoidCallback? onDone,
  double maxHeightFactor = 0.9,
  bool dismissible = true,
}) {
  return showCupertinoModalPopup<T>(
    context: context,
    barrierDismissible: dismissible,
    builder: (sheetContext) {
      final media = MediaQuery.of(sheetContext);
      final maxHeight = media.size.height * maxHeightFactor;
      return AnimatedPadding(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              child: Material(
                color: Colors.transparent,
                // A floating glass panel, like a native iOS sheet.
                child: GlassSurface(
                  radius: AppRadius.sheet + 6,
                  blur: 30,
                  tint: AppColors.sheetFill,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxHeight),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(height: 8),
                        Container(
                          width: 36,
                          height: 5,
                          decoration: BoxDecoration(
                            color: AppColors.inkMedium,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            AppSpacing.standard,
                            AppSpacing.sm,
                            AppSpacing.sm,
                            AppSpacing.xs,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(title, style: AppTypography.title3),
                              ),
                              if (doneLabel != null)
                                AppNavTextButton(
                                  label: doneLabel,
                                  bold: true,
                                  onPressed:
                                      onDone ??
                                      () => Navigator.of(sheetContext).pop(),
                                ),
                            ],
                          ),
                        ),
                        Container(height: 1, color: AppColors.inkSoft),
                        Flexible(child: builder(sheetContext)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Native confirmation alert. Returns true if the user confirmed.
Future<bool> showAppConfirm(
  BuildContext context, {
  required String title,
  String? message,
  String confirmLabel = 'Confirm',
  String cancelLabel = 'Cancel',
  bool destructive = false,
}) async {
  final result = await showCupertinoDialog<bool>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text(title),
      content: message == null ? null : Text(message),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(cancelLabel),
        ),
        CupertinoDialogAction(
          isDefaultAction: !destructive,
          isDestructiveAction: destructive,
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Single-button information alert.
Future<void> showAppAlert(
  BuildContext context, {
  required String title,
  String? message,
  String button = 'OK',
}) {
  return showCupertinoDialog<void>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text(title),
      content: message == null ? null : Text(message),
      actions: [
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(button),
        ),
      ],
    ),
  );
}

/// Action sheet with a list of choices and a Cancel button.
/// Resolves to the chosen index (null when cancelled).
Future<int?> showAppActionSheet(
  BuildContext context, {
  String? title,
  String? message,
  required List<String> actions,
  Set<int> destructive = const {},
  int? selected,
}) {
  return showCupertinoModalPopup<int>(
    context: context,
    builder: (ctx) => CupertinoActionSheet(
      title: title == null ? null : Text(title),
      message: message == null ? null : Text(message),
      actions: [
        for (var i = 0; i < actions.length; i++)
          CupertinoActionSheetAction(
            isDestructiveAction: destructive.contains(i),
            isDefaultAction: i == selected,
            onPressed: () => Navigator.of(ctx).pop(i),
            child: Text(actions[i]),
          ),
      ],
      cancelButton: CupertinoActionSheetAction(
        onPressed: () => Navigator.of(ctx).pop(),
        child: const Text('Cancel'),
      ),
    ),
  );
}

/// Lightweight non-blocking confirmation toast at the top of the screen.
class AppToast {
  AppToast._();

  static OverlayEntry? _entry;
  static Timer? _timer;

  static void show(
    BuildContext context,
    String message, {
    IconData icon = CupertinoIcons.checkmark_circle_fill,
    Color iconColor = AppColors.accentGreen,
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    _timer?.cancel();
    _entry?.remove();
    // Sits just below the 44 px navigation bar instead of covering its title.
    final top = MediaQuery.of(context).padding.top + 52;
    _entry = OverlayEntry(
      builder: (_) => Positioned(
        top: top,
        left: AppSpacing.standard,
        right: AppSpacing.standard,
        child: IgnorePointer(
          child: Center(
            child: _ToastBody(
              message: message,
              icon: icon,
              iconColor: iconColor,
            ),
          ),
        ),
      ),
    );
    overlay.insert(_entry!);
    _timer = Timer(const Duration(milliseconds: 2200), () {
      _entry?.remove();
      _entry = null;
    });
  }
}

class _ToastBody extends StatelessWidget {
  final String message;
  final IconData icon;
  final Color iconColor;

  const _ToastBody({
    required this.message,
    required this.icon,
    required this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (1 - t) * -12),
          child: child,
        ),
      ),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 360),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          // textPrimary turns light in dark mode, which would put the white
          // text on a pale pill; the toast stays dark with a rim there.
          color: AppColors.dark
              ? const Color(0xF2303433)
              : AppColors.textPrimary.withValues(alpha: 0.94),
          border: AppColors.dark
              ? Border.all(color: const Color(0x33FFFFFF), width: 0.5)
              : null,
          borderRadius: BorderRadius.circular(AppRadius.full),
          boxShadow: AppShadows.float,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: iconColor),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                message,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                  decoration: TextDecoration.none,
                  height: 1.3,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Thin separator for places a bare divider is needed.
class AppHairline extends StatelessWidget {
  const AppHairline({super.key});
  @override
  Widget build(BuildContext context) =>
      Divider(height: 0.5, thickness: 0.5, color: AppColors.border);
}

// ──────────────────────────── Appearance ────────────────────────────

/// Settings row that lets the user pick System / Light / Dark.
class AppearanceRow extends StatelessWidget {
  const AppearanceRow({super.key});

  static const _modes = AppearanceMode.values;

  static String label(AppearanceMode m) => switch (m) {
    AppearanceMode.system => 'System',
    AppearanceMode.light => 'Light',
    AppearanceMode.dark => 'Dark',
  };

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final current = state.settings.appearance;
    return AppRow(
      icon: CupertinoIcons.circle_lefthalf_fill,
      title: 'Appearance',
      value: label(current),
      chevron: true,
      onTap: () async {
        final i = await showAppActionSheet(
          context,
          title: 'Appearance',
          message: 'Choose how StudyBuddy looks',
          selected: _modes.indexOf(current),
          actions: [for (final m in _modes) label(m)],
        );
        if (i == null) return;
        state.updateSettings((s) => s.copyWith(appearance: _modes[i]));
      },
    );
  }
}
