import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/models/models.dart';

/// Pumps [home] inside the same wrappers the real app uses (AppScope +
/// CupertinoApp + phone-sized surface). Returns the state so tests can poke it.
Future<AppState> pumpApp(
  WidgetTester tester,
  Widget home, {
  UserRole role = UserRole.student,
  Size size = const Size(390, 844),
  AppState? state,
}) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  final s = state ?? AppState();
  if (!s.signedIn) {
    s.signIn(
      role == UserRole.teacher
          ? const UserProfile(
              name: 'Prof. Marcus Vance',
              email: 'marcus@northfield.edu',
              role: UserRole.teacher,
              affiliation: 'Physics Dept',
              institution: 'Northfield Academy',
            )
          : const UserProfile(
              name: 'Jane Doe',
              email: 'jane.doe@oxford.edu',
              role: UserRole.student,
              affiliation: 'Undergraduate · Year 2',
              institution: 'Oxford',
            ),
    );
  }
  await tester.pumpWidget(
    AppScope(
      state: s,
      child: CupertinoApp(
        debugShowCheckedModeBanner: false,
        theme: appCupertinoTheme,
        home: home,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
  return s;
}
