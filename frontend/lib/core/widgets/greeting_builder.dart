import 'dart:async';

import 'package:flutter/widgets.dart';

import '../services/greeting.dart';

/// Rebuilds [builder] when the greeting changes (05:00, 12:00, 17:00) and at
/// midnight, and when the app comes back to the front, so a Home screen left
/// open since the morning says "Good evening" by the evening.
class GreetingBuilder extends StatefulWidget {
  final Widget Function(BuildContext context, DateTime now) builder;

  const GreetingBuilder({super.key, required this.builder});

  /// Swappable in tests.
  static DateTime Function() clock = DateTime.now;

  @override
  State<GreetingBuilder> createState() => _GreetingBuilderState();
}

class _GreetingBuilderState extends State<GreetingBuilder>
    with WidgetsBindingObserver {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    final now = GreetingBuilder.clock();
    // A second late so the clock is safely past the boundary.
    final wait =
        nextGreetingChange(now).difference(now) + const Duration(seconds: 1);
    _timer = Timer(wait, _tick);
  }

  void _tick() {
    if (!mounted) return;
    setState(() {});
    _schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Timers don't run while the phone sleeps the app.
    if (state == AppLifecycleState.resumed) _tick();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, GreetingBuilder.clock());
}
