import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:studybuddy/core/services/api/api_client.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/screens/shared/legal.dart';

import 'test_helpers.dart';

class _Opener extends StatelessWidget {
  final LegalDoc doc;
  const _Opener(this.doc);

  @override
  Widget build(BuildContext context) => CupertinoPageScaffold(
    child: Center(
      child: CupertinoButton(
        onPressed: () => showLegal(context, doc),
        child: const Text('Open'),
      ),
    ),
  );
}

AppState _server() => AppState(
  seed: false,
  api: ApiClient(
    baseUrl: 'https://api.studybuddy.test/',
    client: MockClient((_) async => http.Response('{}', 404)),
    tokenStore: MemoryTokenStore(),
  ),
);

void main() {
  test('legal pages are hosted by the server', () {
    expect(
      _server().legalUri('privacy').toString(),
      'https://api.studybuddy.test/privacy',
    );
    expect(AppState(seed: false).legalUri('terms'), isNull);
  });

  testWidgets('with a server the summary links to the full text', (
    tester,
  ) async {
    await pumpApp(tester, const _Opener(LegalDoc.privacy), state: _server());
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Privacy Policy'), findsOneWidget);
    expect(find.text('Read the full Privacy Policy'), findsOneWidget);
  });

  testWidgets('offline there is no link to a page that cannot exist', (
    tester,
  ) async {
    await pumpApp(tester, const _Opener(LegalDoc.terms));
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Terms of Service'), findsOneWidget);
    expect(find.textContaining('Read the full'), findsNothing);
  });
}
