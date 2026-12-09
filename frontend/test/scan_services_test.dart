import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:studybuddy/core/services/library/scan_image_ops.dart';
import 'package:studybuddy/core/services/library/scan_session.dart';
import 'package:studybuddy/core/services/quiz/image_shrink.dart';
import 'package:studybuddy/core/services/quiz/quiz_source_file.dart';

/// A [w]×[h] JPEG: left half white, right half black.
Uint8List _halves(int w, int h) {
  final im = img.Image(width: w, height: h);
  for (final p in im) {
    final v = p.x < w ~/ 2 ? 255 : 0;
    p
      ..r = v
      ..g = v
      ..b = v;
  }
  return Uint8List.fromList(img.encodeJpg(im, quality: 95));
}

Uint8List _flat(int w, int h, int v) {
  final im = img.Image(width: w, height: h);
  img.fill(im, color: img.ColorRgb8(v, v, v));
  return Uint8List.fromList(img.encodeJpg(im));
}

img.Image _read(Uint8List bytes) => img.decodeJpg(bytes)!;

double _lum(img.Image im, int x, int y) => im.getPixel(x, y).r.toDouble();

void main() {
  group('ScanImageOps', () {
    test('rotating a quarter turn swaps the sides', () {
      final out = _read(
        ScanImageOps.processSync(
          _halves(120, 80),
          const ScanEdit(quarterTurns: 1),
        ),
      );
      expect(out.width, 80);
      expect(out.height, 120);
      // Clockwise: the white left half ends up on top.
      expect(_lum(out, 40, 10), greaterThan(200));
      expect(_lum(out, 40, 110), lessThan(50));
    });

    test('a crop keeps only the chosen part', () {
      final out = _read(
        ScanImageOps.processSync(
          _halves(200, 100),
          const ScanEdit(right: 0.4),
        ),
      );
      expect(out.width, 80);
      expect(out.height, 100);
      expect(_lum(out, 70, 50), greaterThan(200), reason: 'only white is left');
    });

    test('big photos are scaled down to the stored size', () {
      final out = _read(
        ScanImageOps.processSync(
          _halves(400, 300),
          ScanEdit.none,
          maxSide: 100,
        ),
      );
      expect(out.width, 100);
      expect(out.height, 75);
    });

    test('brightness lifts a dark page and contrast spreads the tones', () {
      final dark = _flat(40, 40, 80);
      final brighter = _read(
        ScanImageOps.processSync(dark, const ScanEdit(brightness: 0.5)),
      );
      expect(_lum(brighter, 20, 20), greaterThan(100));
      final doc = _read(
        ScanImageOps.processSync(
          _halves(60, 40),
          const ScanEdit(filter: ScanFilter.document),
        ),
      );
      expect(_lum(doc, 5, 20), greaterThan(230));
      expect(_lum(doc, 55, 20), lessThan(25));
    });

    test('grayscale drops the colour and keeps the tones', () {
      final im = img.Image(width: 20, height: 20);
      img.fill(im, color: img.ColorRgb8(220, 40, 40));
      final out = _read(
        ScanImageOps.processSync(
          Uint8List.fromList(img.encodeJpg(im, quality: 95)),
          const ScanEdit(filter: ScanFilter.grayscale),
        ),
      );
      final p = out.getPixel(10, 10);
      expect((p.r - p.g).abs(), lessThan(6));
      expect((p.g - p.b).abs(), lessThan(6));
      expect(p.r, inInclusiveRange(80, 110));
    });

    test('B&W keeps ink black and paper white under uneven light', () {
      // Paper fading from bright to dim, with a dark stroke across the middle.
      final im = img.Image(width: 160, height: 120);
      for (final p in im) {
        final paper = 245 - p.x; // 245 → 86 from left to right
        final v = (p.y >= 58 && p.y <= 62) ? (paper * 0.3).round() : paper;
        p
          ..r = v
          ..g = v
          ..b = v;
      }
      final out = _read(
        ScanImageOps.processSync(
          Uint8List.fromList(img.encodeJpg(im, quality: 95)),
          const ScanEdit(filter: ScanFilter.blackWhite),
        ),
      );
      // The dim right side is still paper, not a black patch.
      expect(_lum(out, 150, 20), greaterThan(200));
      expect(_lum(out, 10, 20), greaterThan(200));
      expect(_lum(out, 150, 60), lessThan(60));
      expect(_lum(out, 10, 60), lessThan(60));
    });

    test('rotating turns the crop with the photo', () {
      const e = ScanEdit(left: 0.2, brightness: 0.1);
      final r = e.rotated(1);
      expect(r.quarterTurns, 1);
      // The cut-off left strip is now along the top.
      expect(r.crop, const ScanRect(0, 0.2, 1, 1));
      expect(r.brightness, 0.1);
      expect(e.rotated(3).rotated(1), e);
      expect(e.rotated(1).rotated(1).rotated(1).rotated(1), e);
      expect(ScanEdit.none.isIdentity, isTrue);
    });

    test('a light page on a dark table is found', () {
      final im = img.Image(width: 200, height: 150);
      for (final p in im) {
        final onPage = p.x >= 40 && p.x < 160 && p.y >= 20 && p.y < 130;
        // A few lines of "text" on the page.
        final ink = onPage && p.y % 12 == 0 && p.x > 50 && p.x < 150;
        final v = !onPage ? 45 : (ink ? 30 : 235);
        p
          ..r = v
          ..g = v
          ..b = v;
      }
      final r = ScanImageOps.detectPage(im)!;
      expect(r.left, closeTo(0.2, 0.02));
      expect(r.right, closeTo(0.8, 0.02));
      expect(r.top, closeTo(20 / 150, 0.02));
      expect(r.bottom, closeTo(130 / 150, 0.02));

      final flat = img.Image(width: 100, height: 100);
      img.fill(flat, color: img.ColorRgb8(240, 240, 240));
      expect(ScanImageOps.detectPage(flat), isNull);
    });

    test('empty or broken bytes are refused with a readable message', () {
      expect(
        () => ScanImageOps.processSync(Uint8List(0), ScanEdit.none),
        throwsA(isA<ScanImageException>()),
      );
      expect(
        () => ScanImageOps.inspectSync(Uint8List.fromList([1, 2, 3, 4])),
        throwsA(
          isA<ScanImageException>().having(
            (e) => e.message,
            'message',
            contains('could not be opened'),
          ),
        ),
      );
    });

    test('dark and empty pictures get a warning, a real page does not', () {
      expect(
        ScanImageOps.inspectSync(_flat(50, 50, 10)).problem,
        ScanProblem.tooDark,
      );
      expect(
        ScanImageOps.inspectSync(_flat(50, 50, 240)).problem,
        ScanProblem.blank,
      );
      final page = ScanImageOps.inspectSync(_halves(80, 60));
      expect(page.problem, isNull);
      expect(page.warning, isNull);
      expect(page.width, 80);
    });
  });

  group('shrinkForAi', () {
    QuizSourceFile file(Uint8List bytes, String mime) => QuizSourceFile(
      name: 'shot.png',
      bytes: bytes,
      kind: QuizFileKind.image,
      mimeType: mime,
    );

    test('a big PNG screenshot is sent as a small JPEG within maxSide', () async {
      // Noise does not compress, so this PNG is well over the threshold.
      final im = img.Image(width: 1080, height: 2400);
      var seed = 7;
      for (final p in im) {
        seed = (seed * 1103515245 + 12345) & 0x7fffffff;
        p
          ..r = seed & 255
          ..g = (seed >> 8) & 255
          ..b = (seed >> 16) & 255;
      }
      final png = Uint8List.fromList(img.encodePng(im));
      expect(png.length, greaterThan(kShrinkAboveBytes));

      final out = await shrinkForAi(file(png, 'image/png'));
      expect(out.mimeType, 'image/jpeg');
      expect(out.bytes.length, lessThan(png.length));
      final small = _read(out.bytes);
      expect(small.height, ScanImageOps.maxSide);
      expect(small.width, 810);
    });

    test('small pictures and PDFs are left alone', () async {
      final small = file(_halves(80, 60), 'image/jpeg');
      expect(identical(await shrinkForAi(small), small), isTrue);
      final pdf = QuizSourceFile(
        name: 'notes.pdf',
        bytes: Uint8List(kShrinkAboveBytes + 1),
        kind: QuizFileKind.pdf,
        mimeType: 'application/pdf',
      );
      expect(identical(await shrinkForAi(pdf), pdf), isTrue);
    });
  });

  group('ScanSessionStore', () {
    setUp(() => ScanSessionStore.memory = {});

    test('a camera that never answered is noticed for the same account', () async {
      expect(await ScanSessionStore.wasInterrupted('a@x.io'), isFalse);
      await ScanSessionStore.markCapturing('a@x.io');
      expect(await ScanSessionStore.wasInterrupted('a@x.io'), isTrue);
      expect(await ScanSessionStore.wasInterrupted('b@x.io'), isFalse);
      await ScanSessionStore.clearMarker();
      expect(await ScanSessionStore.wasInterrupted('a@x.io'), isFalse);
    });

    test('an old marker is a leftover, not a lost photo', () async {
      await ScanSessionStore.markCapturing('a@x.io');
      final later = DateTime.now().add(
        ScanSessionStore.markerLife + const Duration(minutes: 1),
      );
      expect(
        await ScanSessionStore.wasInterrupted('a@x.io', now: later),
        isFalse,
      );
    });

    test('confirmed pages survive and belong to their account', () async {
      final pages = [
        Uint8List.fromList([1, 2, 3]),
        Uint8List.fromList([4, 5]),
      ];
      expect(await ScanSessionStore.saveDraft('a@x.io', pages), isTrue);
      final back = await ScanSessionStore.loadDraft('a@x.io');
      expect(back.map((b) => b.toList()), [
        [1, 2, 3],
        [4, 5],
      ]);
      expect(await ScanSessionStore.loadDraft('b@x.io'), isEmpty);
      await ScanSessionStore.saveDraft('a@x.io', const []);
      expect(await ScanSessionStore.loadDraft('a@x.io'), isEmpty);
    });

    test('a draft too big to keep is refused, and clearAll forgets everything', () async {
      final huge = Uint8List(ScanSessionStore.maxDraftBytes + 1);
      expect(await ScanSessionStore.saveDraft('a@x.io', [huge]), isFalse);
      await ScanSessionStore.saveDraft('a@x.io', [Uint8List.fromList([9])]);
      await ScanSessionStore.markCapturing('a@x.io');
      await ScanSessionStore.clearAll();
      expect(await ScanSessionStore.loadDraft('a@x.io'), isEmpty);
      expect(await ScanSessionStore.wasInterrupted('a@x.io'), isFalse);
    });
  });
}
