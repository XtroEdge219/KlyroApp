import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api/api_client.dart';

/// Sends uncaught errors to the server (`POST /api/client-errors`) so crashes in
/// the field can be seen. Best effort by design: a report that cannot be sent
/// is dropped, and reporting itself can never throw or loop.
///
/// Only the error text and stack trace leave the device; no screen contents or
/// personal data are attached. A short per-session budget and de-duplication
/// keep a render loop from flooding the server.
class ErrorReporter {
  /// Matches `version:` in pubspec.yaml.
  static const appVersion = '1.4.5+10';

  final Future<void> Function(Map<String, Object?> report) _send;
  final String platform;
  final int budget;
  final _seen = <String>{};
  var _sent = 0;

  ErrorReporter(this._send, {String? platform, this.budget = 10})
    : platform = platform ?? _platformName();

  /// Hooks Flutter's framework and platform error callbacks. Existing handlers
  /// still run, so errors keep printing to the console in debug builds.
  static ErrorReporter install(ApiClient api) {
    final reporter = ErrorReporter(
      (report) => api.post('/api/client-errors', report),
    );
    final previousFlutter = FlutterError.onError;
    FlutterError.onError = (details) {
      reporter.report(
        details.exception,
        details.stack,
        context: details.library ?? 'flutter',
      );
      (previousFlutter ?? FlutterError.presentError)(details);
    };
    final previousPlatform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      reporter.report(error, stack, context: 'platform');
      return previousPlatform?.call(error, stack) ?? false;
    };
    return reporter;
  }

  /// Queues one report. Returns whether it was sent (false when it was a repeat
  /// or the session budget is used up).
  Future<bool> report(Object error, StackTrace? stack, {String? context}) async {
    if (_sent >= budget) return false;
    final message = '$error';
    final key = '$message|${(stack ?? StackTrace.empty).toString().split('\n').take(3).join()}';
    if (!_seen.add(key)) return false;
    _sent++;
    try {
      await _send({
        'message': message,
        'stack': stack?.toString() ?? '',
        'platform': platform,
        'appVersion': appVersion,
        'context': context ?? '',
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  static String _platformName() => kIsWeb ? 'web' : defaultTargetPlatform.name;
}
