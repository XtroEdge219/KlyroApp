import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/services/perf/render_budget.dart';
import 'package:studybuddy/core/widgets/glass.dart';

void main() {
  tearDown(RenderBudget.reset);

  test('page routes slide normally and change instantly in lite mode', () {
    final route = AppPageRoute<void>(builder: (_) => const SizedBox());
    expect(route.transitionDuration, isNot(Duration.zero));
    RenderBudget.lite = true;
    expect(route.transitionDuration, Duration.zero);
    expect(route.reverseTransitionDuration, Duration.zero);
  });

  testWidgets('glass drops the backdrop blur in lite mode', (tester) async {
    Future<void> pump() => tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: GlassSurface(child: SizedBox(width: 40, height: 40)),
      ),
    );
    await pump();
    expect(find.byType(BackdropFilter), findsOneWidget);

    RenderBudget.lite = true;
    await tester.pumpWidget(const SizedBox());
    await pump();
    expect(find.byType(BackdropFilter), findsNothing);
  });
}
