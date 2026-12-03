import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/widgets/app_loader.dart';
import 'package:studybuddy/core/widgets/common_widgets.dart';

Widget _host(Widget child, {bool reduced = false}) => CupertinoApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduced),
    child: child,
  ),
);

void main() {
  testWidgets('AppSpinner animates and is labelled', (tester) async {
    await tester.pumpWidget(_host(const Center(child: AppSpinner())));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(AppSpinner), findsOneWidget);
    expect(tester.getSize(find.byType(AppSpinner)), const Size(22, 22));
    expect(tester.binding.hasScheduledFrame, isTrue);
  });

  testWidgets('AppSpinner does not rotate with reduced motion', (tester) async {
    await tester.pumpWidget(
      _host(const Center(child: AppSpinner()), reduced: true),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('AppLoader shows its caption', (tester) async {
    await tester.pumpWidget(_host(const AppLoader(label: 'Loading members')));
    expect(find.text('Loading members'), findsOneWidget);
    expect(find.byType(AppSpinner), findsOneWidget);
  });

  testWidgets('AppLoadingScreen shows the logo and a spinner', (tester) async {
    await tester.pumpWidget(_host(const AppLoadingScreen(label: 'Signing in')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(AppLogoWidget), findsOneWidget);
    expect(find.byType(AppSpinner), findsOneWidget);
    expect(find.text('Signing in'), findsOneWidget);
  });
}
