import 'package:flutter/widgets.dart';

/// Lets any screen inside a tab shell switch tabs:
/// `TabNav.of(context).goTo(1)`.
class TabNav extends InheritedWidget {
  final int currentIndex;
  final ValueChanged<int> goTo;

  const TabNav({
    super.key,
    required this.currentIndex,
    required this.goTo,
    required super.child,
  });

  static TabNav? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TabNav>();

  /// Returns the nearest [TabNav]; no-ops when used outside a tab shell
  /// (for example in widget tests or the screen catalog).
  static TabNav of(BuildContext context) =>
      maybeOf(context) ??
      TabNav(currentIndex: 0, goTo: (_) {}, child: const SizedBox.shrink());

  @override
  bool updateShouldNotify(TabNav oldWidget) =>
      currentIndex != oldWidget.currentIndex;
}
