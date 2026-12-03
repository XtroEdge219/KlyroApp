import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';
import 'package:studybuddy/core/state/app_state.dart';

import 'test_helpers.dart';

void main() {
  testWidgets('foundation widgets render without layout errors', (
    tester,
  ) async {
    final state = await pumpApp(
      tester,
      AppPage(
        title: 'Settings',
        children: [
          AppSection(
            header: 'General',
            children: [
              AppRow(
                icon: CupertinoIcons.bell,
                title: 'Notifications',
                chevron: true,
                onTap: () {},
              ),
              AppSwitchRow(title: 'Haptics', value: true, onChanged: (_) {}),
            ],
          ),
          const AppButton(label: 'Continue', onPressed: null),
          AppSegmented<int>(
            options: const {0: 'A', 1: 'B', 2: 'C'},
            value: 0,
            onChanged: (_) {},
          ),
        ],
      ),
    );
    expect(find.text('Notifications'), findsOneWidget);
    expect(state.classes.length, 3);
    expect(AppState().exams.first.submissions.isNotEmpty, true);
  });
}
