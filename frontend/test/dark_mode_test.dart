import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/navigation/tab_scaffolds.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';
import 'package:studybuddy/models/models.dart';

import 'test_helpers.dart';

void main() {
  setUp(() => AppColors.dark = true);
  tearDown(() => AppColors.dark = false);

  test('colours resolve against the active brightness', () {
    AppColors.dark = false;
    final light = AppColors.background;
    AppColors.dark = true;
    expect(AppColors.background, isNot(light));
    expect(appCupertinoTheme.brightness, Brightness.dark);
    AppColors.dark = false;
    expect(appCupertinoTheme.brightness, Brightness.light);
  });

  for (final size in const [Size(390, 844), Size(320, 568)]) {
    for (final role in UserRole.values) {
      testWidgets(
        '${role.name} shell renders in dark at ${size.width.toInt()}',
        (tester) async {
          await pumpApp(
            tester,
            role == UserRole.teacher
                ? const TeacherMainTabScaffold()
                : const StudentMainTabScaffold(),
            role: role,
            size: size,
          );
          final tabs = role == UserRole.teacher
              ? ['Classes', 'Lessons', 'Assess', 'Analytics', 'Profile']
              : ['Library', 'Solver', 'Practice', 'Profile', 'Home'];
          for (final t in tabs) {
            final f = find.text(t);
            if (f.evaluate().isEmpty) continue;
            await tester.tap(f.last);
            await tester.pump(const Duration(milliseconds: 500));
            expect(tester.takeException(), isNull, reason: t);
          }
          await tester.pump(const Duration(seconds: 3));
        },
      );
    }
  }

  testWidgets('appearance row stores the chosen mode', (tester) async {
    final state = await pumpApp(
      tester,
      const CupertinoPageScaffold(child: SafeArea(child: AppearanceRow())),
    );
    expect(state.settings.appearance, AppearanceMode.system);
    expect(find.text('System'), findsOneWidget);
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(state.settings.appearance, AppearanceMode.dark);
    await tester.pump(const Duration(seconds: 3));
  });
}
