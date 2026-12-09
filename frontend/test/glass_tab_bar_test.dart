import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/widgets/glass.dart';

const _items = [
  GlassTabItem('Home', CupertinoIcons.house, CupertinoIcons.house_fill),
  GlassTabItem('Library', CupertinoIcons.book, CupertinoIcons.book_fill),
  GlassTabItem('Solver', CupertinoIcons.function, CupertinoIcons.function),
  GlassTabItem(
    'Practice',
    CupertinoIcons.checkmark_circle,
    CupertinoIcons.checkmark_circle_fill,
  ),
  GlassTabItem(
    'Profile',
    CupertinoIcons.person_crop_circle,
    CupertinoIcons.person_crop_circle_fill,
  ),
];

Future<void> _pumpBar(WidgetTester tester, double width, int index) async {
  tester.view.physicalSize = Size(width, 200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    CupertinoApp(
      home: Align(
        alignment: Alignment.bottomCenter,
        child: GlassTabBar(items: _items, currentIndex: index, onTap: (_) {}),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final width in [320.0, 390.0]) {
    testWidgets('the open tab is a full-height capsule at $width pt', (
      tester,
    ) async {
      await _pumpBar(tester, width, 2);
      // The pill is 64 tall with 6 of padding: every tab, open or not, fills
      // the 52 between, so the open one is round instead of a thin strip.
      for (final item in _items) {
        final size = tester.getSize(find.byKey(ValueKey('tab:${item.label}')));
        expect(size.height, GlassTabBar.height - 12, reason: item.label);
      }
      final open = tester.getSize(find.byKey(const ValueKey('tab:Solver')));
      final closed = tester.getSize(find.byKey(const ValueKey('tab:Home')));
      expect(open.width, greaterThan(closed.width));
      expect(find.text('Solver'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [320.0, 390.0]) {
    testWidgets(
      'each open capsule hugs its label with even sides at $width pt',
      (tester) async {
        for (var i = 0; i < _items.length; i++) {
          await _pumpBar(tester, width, i);
          final label = _items[i].label;
          final tab = tester.getRect(find.byKey(ValueKey('tab:$label')));
          final icon = tester.getRect(find.byIcon(_items[i].activeIcon));
          final text = tester.getRect(find.text(label));
          // The whole label fits: none of it is faded out at the end. (The
          // test font is far wider than Inter, so at 320 pt it hits the cap.)
          if (width >= 390) {
            final paragraph = tester.renderObject<RenderParagraph>(
              find.text(label),
            );
            expect(
              paragraph.getMaxIntrinsicWidth(double.infinity),
              lessThanOrEqualTo(paragraph.size.width),
              reason: label,
            );
          }
          final left = icon.left - tab.left;
          final right = tab.right - text.right;
          // Equal room before the icon and after the label, and not much of it.
          expect(left, closeTo(right, 1), reason: label);
          expect(left, inInclusiveRange(10, 18), reason: label);
          // The bar's own 6 pt inset keeps the first/last capsule off the rim.
          if (i == 0) expect(tab.left, 16 + 6);
          if (i == _items.length - 1) expect(tab.right, width - 16 - 6);
          expect(tester.takeException(), isNull);
        }
      },
    );
  }

  testWidgets('screen readers can switch tabs', (tester) async {
    final handle = tester.ensureSemantics();
    int? tapped;
    await tester.pumpWidget(
      CupertinoApp(
        home: Align(
          alignment: Alignment.bottomCenter,
          child: GlassTabBar(
            items: _items,
            currentIndex: 0,
            onTap: (i) => tapped = i,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester.semantics.tap(find.semantics.byLabel('Solver'));
    expect(tapped, 2);
    handle.dispose();
  });
}
