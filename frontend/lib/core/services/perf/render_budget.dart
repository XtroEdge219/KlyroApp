import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'software_rendering.dart';

/// Keeps the app usable on machines that draw in software (no GPU: remote
/// desktops, VMs, old laptops running the web build).
///
/// Backdrop blurs and long slide transitions are cheap on a phone but can take
/// seconds per frame on the CPU, which makes a tap look like it did nothing.
/// When frames are consistently slow we drop to "lite": no backdrop blur and
/// instant page changes. Phones never trip it.
///
/// Dev switch for the web build: `/?lite=1` forces it on, `/?lite=0` off.
class RenderBudget {
  RenderBudget._();

  static bool lite = false;

  static const _slowFrame = Duration(milliseconds: 120);
  static const _window = 6;
  static const _slowNeeded = 4;

  static final List<bool> _recent = [];
  static bool _watching = false;

  /// Starts watching frame times (web only). Safe to call more than once.
  static void watch() {
    if (!kIsWeb || _watching) return;
    final forced = Uri.base.queryParameters['lite'];
    if (forced == '0') return;
    _watching = true;
    if (forced == '1' || softwareRendering()) {
      _enter();
      return;
    }
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  static void _onTimings(List<FrameTiming> timings) {
    if (lite) return;
    for (final t in timings) {
      _recent.add(t.totalSpan > _slowFrame);
      if (_recent.length > _window) _recent.removeAt(0);
    }
    if (_recent.length == _window &&
        _recent.where((slow) => slow).length >= _slowNeeded) {
      _enter();
    }
  }

  static void _enter() {
    if (lite) return;
    lite = true;
    // Blur is decided while building, so every widget has to rebuild once.
    WidgetsBinding.instance.reassembleApplication();
  }

  /// Tests only.
  @visibleForTesting
  static void reset() {
    lite = false;
    _recent.clear();
  }
}

/// The standard iOS page route; in lite mode it changes page instantly instead
/// of sliding.
class AppPageRoute<T> extends CupertinoPageRoute<T> {
  AppPageRoute({required super.builder, super.fullscreenDialog});

  @override
  Duration get transitionDuration =>
      RenderBudget.lite ? Duration.zero : super.transitionDuration;

  @override
  Duration get reverseTransitionDuration =>
      RenderBudget.lite ? Duration.zero : super.reverseTransitionDuration;
}
