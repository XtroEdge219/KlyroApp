import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/screens/onboarding/onboarding_screens.dart';

import 'auth_screens_test.dart' show pumpAuth, settle;

void main() {
  // A maximised desktop browser window: the studies → permissions step must
  // still open the next screen.
  for (final size in const [Size(2560, 1313), Size(1884, 1367)]) {
    testWidgets('studies → permissions on a ${size.width.toInt()}px window', (
      tester,
    ) async {
      final data = OnboardingData();
      await pumpAuth(
        tester,
        (d) => PersonalizationScreen(data: d),
        size: size,
        data: data,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Continue'));
      await settle(tester, 100);
      expect(tester.takeException(), isNull);
      expect(find.text('Permissions'), findsWidgets);
      expect(find.text('Allow & Continue'), findsOneWidget);
    });
  }
}
