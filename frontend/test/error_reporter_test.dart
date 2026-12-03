import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/services/error_reporter.dart';

void main() {
  late List<Map<String, Object?>> sent;

  ErrorReporter make({int budget = 10, bool failing = false}) => ErrorReporter(
    (r) async {
      if (failing) throw StateError('offline');
      sent.add(r);
    },
    platform: 'android',
    budget: budget,
  );

  setUp(() => sent = []);

  test('a report carries the message, stack, platform and version', () async {
    final r = make();
    final stack = StackTrace.fromString('#0 main (file:///x.dart:1:1)');
    expect(await r.report(StateError('boom'), stack, context: 'widgets'), isTrue);
    expect(sent.single['message'], contains('boom'));
    expect(sent.single['stack'], contains('x.dart'));
    expect(sent.single['platform'], 'android');
    expect(sent.single['appVersion'], ErrorReporter.appVersion);
    expect(sent.single['context'], 'widgets');
  });

  test('the same error is only sent once', () async {
    final r = make();
    final stack = StackTrace.fromString('#0 a\n#1 b');
    expect(await r.report('same', stack), isTrue);
    expect(await r.report('same', stack), isFalse);
    expect(await r.report('different', stack), isTrue);
    expect(sent.length, 2);
  });

  test('a session has a budget so a render loop cannot flood the server', () async {
    final r = make(budget: 3);
    for (var i = 0; i < 10; i++) {
      await r.report('error $i', null);
    }
    expect(sent.length, 3);
  });

  test('a failing upload is swallowed', () async {
    final r = make(failing: true);
    expect(await r.report('boom', null), isFalse);
  });
}
