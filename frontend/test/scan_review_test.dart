import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:studybuddy/core/services/library/scan_image_ops.dart';
import 'package:studybuddy/screens/student/scan_review_screen.dart';

/// A light 120×90 "page" in the middle of a dark 200×150 table.
Uint8List _pageOnTable() {
  final im = img.Image(width: 200, height: 150);
  for (final p in im) {
    final onPage = p.x >= 40 && p.x < 160 && p.y >= 30 && p.y < 120;
    final v = onPage ? 235 : 40;
    p
      ..r = v
      ..g = v
      ..b = v;
  }
  return Uint8List.fromList(img.encodeJpg(im, quality: 95));
}

class _Host extends StatefulWidget {
  final Uint8List photo;
  final String retakeLabel;
  const _Host({required this.photo, this.retakeLabel = 'Retake'});

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  ScanReviewResult? result;

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      child: Center(
        child: CupertinoButton(
          child: const Text('Open editor'),
          onPressed: () async {
            final r = await Navigator.of(context).push<ScanReviewResult>(
              CupertinoPageRoute(
                builder: (_) => ScanReviewScreen(
                  photo: widget.photo,
                  retakeLabel: widget.retakeLabel,
                ),
              ),
            );
            setState(() => result = r);
          },
        ),
      ),
    );
  }
}

Future<_HostState> _open(
  WidgetTester tester, {
  String retakeLabel = 'Retake',
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
        size: size,
        textScaler: TextScaler.linear(textScale),
      ),
      child: CupertinoApp(
        home: _Host(photo: _pageOnTable(), retakeLabel: retakeLabel),
      ),
    ),
  );
  await tester.tap(find.text('Open editor'));
  await tester.pumpAndSettle();
  return tester.state<_HostState>(find.byType(_Host, skipOffstage: false));
}

bool _enabled(WidgetTester tester, String label) {
  final node = tester.getSemantics(find.bySemanticsLabel(label));
  return isSemantics(isEnabled: true).matches(node, {});
}

void main() {
  testWidgets('the tool row has rotate, crop, filters, adjust and undo', (
    tester,
  ) async {
    await _open(tester);
    for (final label in ['Rotate right', 'Crop', 'Filters', 'Adjust', 'Undo']) {
      expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
    }
    expect(_enabled(tester, 'Undo'), isFalse, reason: 'nothing to undo yet');
    expect(find.text('Auto-detect page'), findsOneWidget);
  });

  testWidgets('a filter can be picked and undone', (tester) async {
    await _open(tester);
    await tester.tap(find.bySemanticsLabel('Filters'));
    await tester.pumpAndSettle();
    for (final f in ScanFilter.values) {
      expect(find.bySemanticsLabel('${f.label} filter'), findsOneWidget);
    }
    await tester.tap(find.bySemanticsLabel('Grayscale filter'));
    await tester.pumpAndSettle();
    expect(find.text('Reset'), findsOneWidget);
    expect(_enabled(tester, 'Undo'), isTrue);

    // B&W swaps in the real thresholded picture shortly after.
    await tester.tap(find.bySemanticsLabel('B&W filter'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('Undo'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Reset'), findsNothing, reason: 'back to the photo as taken');
    expect(_enabled(tester, 'Undo'), isFalse);
  });

  testWidgets('auto-detect crops to the page and the saved page is cropped', (
    tester,
  ) async {
    final host = await _open(tester);
    expect(find.text('Full photo'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Auto-detect page'));
    await tester.pumpAndSettle();
    expect(find.text('Full photo'), findsOneWidget);

    await tester.tap(find.text('Use this page'));
    await tester.pumpAndSettle();
    final out = img.decodeJpg(host.result!.bytes!)!;
    expect(out.width, closeTo(120, 6));
    expect(out.height, closeTo(90, 6));
  });

  testWidgets('rotate keeps the crop on the page', (tester) async {
    final host = await _open(tester);
    await tester.tap(find.bySemanticsLabel('Auto-detect page'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Rotate right'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use this page'));
    await tester.pumpAndSettle();
    final out = img.decodeJpg(host.result!.bytes!)!;
    expect(out.width, closeTo(90, 6));
    expect(out.height, closeTo(120, 6));
  });

  testWidgets('with large text the buttons stack and keep their full labels', (
    tester,
  ) async {
    await _open(
      tester,
      retakeLabel: 'Skip photo',
      size: const Size(360, 780),
      textScale: 1.6,
    );
    expect(tester.takeException(), isNull);
    final confirm = tester.getRect(find.text('Use this page'));
    final retake = tester.getRect(find.text('Skip photo'));
    expect(confirm.top, lessThan(retake.top), reason: 'stacked, confirm first');
    final painter = TextPainter(
      text: TextSpan(
        text: 'Skip photo',
        style: tester.widget<Text>(find.text('Skip photo')).style,
      ),
      textDirection: TextDirection.ltr,
      textScaler: const TextScaler.linear(1.6),
    )..layout();
    expect(retake.width, greaterThanOrEqualTo(painter.width - 0.5));
  });

  testWidgets('with room the buttons sit side by side, labels whole', (
    tester,
  ) async {
    await _open(tester, retakeLabel: 'Skip photo', size: const Size(800, 900));
    final confirm = tester.getRect(find.text('Use this page'));
    final retake = tester.getRect(find.text('Skip photo'));
    expect((confirm.center.dy - retake.center.dy).abs(), lessThan(1));
    expect(retake.left, lessThan(confirm.left));
    final painter = TextPainter(
      text: TextSpan(
        text: 'Skip photo',
        style: tester.widget<Text>(find.text('Skip photo')).style,
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    expect(retake.width, greaterThanOrEqualTo(painter.width - 0.5));
  });
}
