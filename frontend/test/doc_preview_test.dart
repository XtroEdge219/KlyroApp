import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:studybuddy/core/services/api/api_client.dart';
import 'package:studybuddy/core/state/app_state.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';
import 'package:studybuddy/models/models.dart';

Uint8List _photo() {
  final image = img.Image(width: 60, height: 80);
  for (var y = 0; y < 80; y++) {
    for (var x = 0; x < 60; x++) {
      final v = ((x ~/ 6 + y ~/ 8) % 2 == 0) ? 40 : 215;
      image.setPixelRgb(x, y, v, v, v);
    }
  }
  return Uint8List.fromList(img.encodeJpg(image));
}

/// A signed-in state whose server answers picture downloads with [picture].
Future<(AppState, List<String>)> _state(
  Future<http.Response> Function(int call) picture,
) async {
  final downloads = <String>[];
  final api = ApiClient(
    baseUrl: 'http://test',
    client: MockClient((req) async {
      if (req.method == 'GET' && req.url.path.endsWith('/scans/1')) {
        downloads.add(req.url.path);
        return picture(downloads.length);
      }
      return http.Response('{}', 200, headers: {'content-type': 'application/json'});
    }),
    tokenStore: MemoryTokenStore(),
  );
  await api.setSession('access', 'refresh');
  return (AppState(seed: false, api: api), downloads);
}

Future<void> _settle() async {
  for (var i = 0; i < 50; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppState.previewRetryDelay = Duration.zero;
  });

  group('library picture previews', () {
    test('a dropped connection is retried and the preview still appears', () async {
      final (state, downloads) = await _state((call) async {
        if (call == 1) throw http.ClientException('connection reset');
        return http.Response.bytes(_photo(), 200, headers: {'content-type': 'image/jpeg'});
      });
      final doc = state.addDoc(title: 'Cell diagram', subject: 'Biology', pages: 1, kind: DocKind.image);

      expect(state.docPreview(doc), isNull);
      await _settle();
      expect(downloads, hasLength(2));
      expect(state.docPreview(doc), isNotNull);
    });

    test('an item with no stored picture keeps its icon and is not asked again', () async {
      final (state, downloads) = await _state(
        (_) async => http.Response('{"error":{"code":"not_found","message":"Not found."}}', 404,
            headers: {'content-type': 'application/json'}),
      );
      final doc = state.addDoc(title: 'Old screenshot', subject: 'Economics', pages: 1, kind: DocKind.image);

      state.docPreview(doc);
      await _settle();
      expect(state.docPreview(doc), isNull);
      await _settle();
      expect(downloads, hasLength(1));
    });

    test('after three failed tries the next visit tries again', () async {
      final (state, downloads) = await _state((call) async {
        if (call <= 3) throw http.ClientException('offline');
        return http.Response.bytes(_photo(), 200, headers: {'content-type': 'image/jpeg'});
      });
      final doc = state.addDoc(title: 'Notes photo', subject: 'Physics', pages: 1, kind: DocKind.image);

      state.docPreview(doc);
      await _settle();
      expect(downloads, hasLength(3));
      expect(state.docPreview(doc), isNull); // starts the next round
      await _settle();
      expect(downloads, hasLength(4));
      expect(state.docPreview(doc), isNotNull);
    });
  });

  testWidgets('a long row title stops at two lines with an ellipsis', (tester) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    tester.view.physicalSize = const Size(390 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    const long = 'Practice: Screenshot 20261117 161651 com linkedin android MainActivity '
        'with an even longer file name that keeps going';
    await tester.pumpWidget(
      CupertinoApp(
        theme: appCupertinoTheme,
        home: CupertinoPageScaffold(
          child: ListView(
            children: [
              AppSection(
                children: [
                  AppRow(
                    icon: CupertinoIcons.pencil_circle_fill,
                    title: long,
                    subtitle: 'Practice · 3/5 correct · 2 days ago',
                    trailing: const AppPill('60%'),
                    chevron: true,
                    onTap: () {},
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    final title = tester.widget<Text>(find.text(long));
    expect(title.maxLines, 2);
    expect(title.overflow, TextOverflow.ellipsis);
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: find.text(long), matching: find.byType(RichText)),
    );
    expect(paragraph.didExceedMaxLines, isTrue);
    expect(tester.takeException(), isNull);
  });
}
