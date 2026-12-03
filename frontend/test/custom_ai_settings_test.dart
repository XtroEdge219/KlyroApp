import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:studybuddy/core/services/api/api_client.dart';
import 'package:studybuddy/core/services/quiz/ai_settings.dart';
import 'package:studybuddy/core/services/quiz/quiz_services.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/core/widgets/glass.dart';
import 'package:studybuddy/screens/student/ai_quiz/ai_settings_sheet.dart';

const _empty = AiSettings(baseUrl: '', apiKey: '', model: '');

Future<QuizServices> _pump(
  WidgetTester tester, {
  required bool signedIn,
}) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390, 1000) * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  ApiClient? api;
  if (signedIn) {
    api = ApiClient(
      baseUrl: 'http://test',
      client: MockClient((_) async => http.Response('{}', 200)),
      tokenStore: MemoryTokenStore(),
    );
    await api.setSession('access', 'refresh');
  }
  final services = QuizServices(
    api: api,
    aiSettings: AiSettingsController(initial: _empty),
  );
  await tester.pumpWidget(
    AppScope(
      state: AppState(seed: false),
      child: QuizServicesScope(
        services: services,
        child: CupertinoApp(
          debugShowCheckedModeBanner: false,
          theme: appCupertinoTheme,
          home: const CupertinoPageScaffold(child: SafeArea(child: CustomAiRow())),
        ),
      ),
    ),
  );
  await tester.pump();
  return services;
}

void main() {
  testWidgets('a signed-in account sees the model as off, with no fields', (
    tester,
  ) async {
    await _pump(tester, signedIn: true);
    expect(find.text('Custom AI model'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);

    await tester.tap(find.text('Custom AI model'));
    await tester.pumpAndSettle();
    expect(find.text('Use my own AI model'), findsOneWidget);
    expect(find.byType(CupertinoTextField), findsNothing);
    expect(find.text('Test connection'), findsNothing);
  });

  testWidgets('turning it on reveals the fields and saving keeps the choice', (
    tester,
  ) async {
    final services = await _pump(tester, signedIn: true);
    await tester.tap(find.text('Custom AI model'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(GlassSwitch).first);
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoTextField), findsWidgets);
    expect(find.text('Test connection'), findsOneWidget);

    // Incomplete details are refused instead of silently breaking AI.
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('switch this off'), findsOneWidget);
    expect(services.aiSettings.useCustom, isFalse);

    // Switching back off saves without needing any details.
    await tester.tap(find.byType(GlassSwitch).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(services.usesBuiltIn, isTrue);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('offline demo shows the fields straight away', (tester) async {
    await _pump(tester, signedIn: false);
    expect(find.text('Not set'), findsOneWidget);
    await tester.tap(find.text('Custom AI model'));
    await tester.pumpAndSettle();
    expect(find.text('Use my own AI model'), findsNothing);
    expect(find.byType(CupertinoTextField), findsWidgets);
  });
}
