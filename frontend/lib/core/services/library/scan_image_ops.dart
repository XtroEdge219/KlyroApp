
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// The photo could not be opened or turned into a page. The message is safe to
/// show as-is.
class ScanImageException implements Exception {
  final String message;
  const ScanImageException(this.message);

  @override
  String toString() => 'ScanImageException: $message';
}

/// What the user did to a photo in the page editor. Crop edges are fractions of
/// the photo *after* it has been rotated, so the editor can draw them on what
/// it shows.
@immutable
class ScanEdit {
  /// Clockwise quarter turns, 0–3.
  final int quarterTurns;
  final double left;
  final double top;
  final double right;
  final double bottom;

  /// −0.5…0.5; 0 leaves the photo alone.
  final double brightness;

  /// −0.5…0.5; 0 leaves the photo alone.
  final double contrast;

  /// Black-and-white "paper" look: greys the page and stretches the levels.
  final bool document;

  const ScanEdit({
    this.quarterTurns = 0,
    this.left = 0,
    this.top = 0,
    this.right = 1,
    this.bottom = 1,
    this.brightness = 0,
    this.contrast = 0,
    this.document = false,
  });

  static const none = ScanEdit();

  /// Smallest side a crop may shrink to, as a fraction of the photo.
  static const minCrop = 0.12;

  bool get hasCrop =>
      left > 0.002 || top > 0.002 || right < 0.998 || bottom < 0.998;
  bool get hasColor => brightness != 0 || contrast != 0 || document;
  bool get isIdentity => quarterTurns % 4 == 0 && !hasCrop && !hasColor;

  /// Multiplier on every colour channel (1 = unchanged).
  double get brightnessFactor => 1 + brightness;

  /// Push away from mid-grey (1 = unchanged).
  double get contrastFactor => 1 + contrast;

  ScanEdit copyWith({
    int? quarterTurns,
    double? left,
    double? top,
    double? right,
    double? bottom,
    double? brightness,
    double? contrast,
    bool? document,
  }) => ScanEdit(
    quarterTurns: quarterTurns ?? this.quarterTurns,
    left: left ?? this.left,
    top: top ?? this.top,
    right: right ?? this.right,
    bottom: bottom ?? this.bottom,
    brightness: brightness ?? this.brightness,
    contrast: contrast ?? this.contrast,
    document: document ?? this.document,
  );

  /// Turning the photo invalidates the crop, which was drawn on the old view.
  ScanEdit rotated(int delta) => ScanEdit(
    quarterTurns: (quarterTurns + delta) % 4,
    brightness: brightness,
    contrast: contrast,
    document: document,
  );
}

enum ScanProblem { tooDark, blank }

/// A quick look at a photo, to warn before it is sent for reading.
class ScanQuality {
  final int width;
  final int height;

  /// Average brightness, 0–255.
  final double mean;

  /// How much the brightness varies; near 0 means a flat, empty picture.
  final double spread;

  const ScanQuality({
    required this.width,
    required this.height,
    required this.mean,
    required this.spread,
  });

  ScanProblem? get problem {
    if (spread < 9) return mean < 70 ? ScanProblem.tooDark : ScanProblem.blank;
    if (mean < 38) return ScanProblem.tooDark;
    return null;
  }

  String? get warning => switch (problem) {
    ScanProblem.tooDark =>
      'This photo is very dark, so the text may not be readable. '
          'Retake it in better light, or raise the brightness.',
    ScanProblem.blank =>
      'This photo looks empty. Make sure the page fills the frame, '
          'then retake it if needed.',
    null => null,
  };
}

/// Pure-Dart picture work for scanned pages: look, rotate, crop, adjust and
/// re-encode as a JPEG that is small enough to upload. Heavy parts run in a
/// background isolate.
class ScanImageOps {
  ScanImageOps._();

  /// Longest side of a stored page. Plenty for reading text, small enough that
  /// a page stays well under the server's body limit.
  static const int maxSide = 1800;
  static const int jpegQuality = 82;

  /// Tests turn this off: real isolates do not mix with fake-async widget tests.
  @visibleForTesting
  static bool useIsolates = true;

  static Future<ScanQuality> inspect(Uint8List bytes) => useIsolates
      ? compute(_inspectJob, bytes)
      : Future.sync(() => _inspectJob(bytes));

  /// Applies [edit] and returns a JPEG no larger than [maxSide] on its longest
  /// side. Throws [ScanImageException] when the bytes are not a readable image.
  static Future<Uint8List> process(
    Uint8List bytes,
    ScanEdit edit, {
    int maxSide = ScanImageOps.maxSide,
    int quality = ScanImageOps.jpegQuality,
  }) {
    final job = _Job(bytes, edit, maxSide, quality);
    return useIsolates
        ? compute(_processJob, job)
        : Future.sync(() => _processJob(job));
  }

  /// Same as [process], without the isolate.
  static Uint8List processSync(
    Uint8List bytes,
    ScanEdit edit, {
    int maxSide = ScanImageOps.maxSide,
    int quality = ScanImageOps.jpegQuality,
  }) => _processJob(_Job(bytes, edit, maxSide, quality));

  static ScanQuality inspectSync(Uint8List bytes) => _inspectJob(bytes);
}

class _Job {
  final Uint8List bytes;
  final ScanEdit edit;
  final int maxSide;
  final int quality;
  const _Job(this.bytes, this.edit, this.maxSide, this.quality);
}

img.Image _decode(Uint8List bytes) {
  if (bytes.isEmpty) {
    throw const ScanImageException('The photo is empty.');
  }
  img.Image? im;
  try {
    im = img.decodeImage(bytes);
  } catch (_) {
    im = null;
  }
  if (im == null || im.width < 2 || im.height < 2) {
    throw const ScanImageException(
      'This photo could not be opened. Try taking it again, or use a JPG or PNG.',
    );
  }
  return img.bakeOrientation(im);
}

ScanQuality _inspectJob(Uint8List bytes) {
  final full = _decode(bytes);
  final small = img.copyResize(
    full,
    width: full.width >= full.height ? 96 : null,
    height: full.height > full.width ? 96 : null,
    interpolation: img.Interpolation.average,
  );
  var sum = 0.0;
  var sumSq = 0.0;
  var n = 0;
  for (final p in small) {
    final l = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
    sum += l;
    sumSq += l * l;
    n++;
  }
  final mean = n == 0 ? 0.0 : sum / n;
  final variance = n == 0 ? 0.0 : (sumSq / n) - mean * mean;
  return ScanQuality(
    width: full.width,
    height: full.height,
    mean: mean,
    spread: variance <= 0 ? 0 : _sqrt(variance),
  );
}

double _sqrt(double v) {
  var x = v;
  for (var i = 0; i < 24; i++) {
    x = 0.5 * (x + v / (x == 0 ? 1 : x));
  }
  return x;
}

Uint8List _processJob(_Job job) {
  var im = _decode(job.bytes);
  final edit = job.edit;

  final turns = edit.quarterTurns % 4;
  if (turns != 0) im = img.copyRotate(im, angle: 90.0 * turns);

  if (edit.hasCrop) {
    final x = (edit.left.clamp(0.0, 1.0) * im.width).round();
    final y = (edit.top.clamp(0.0, 1.0) * im.height).round();
    final w = ((edit.right.clamp(0.0, 1.0) * im.width).round() - x).clamp(
      1,
      im.width - x,
    );
    final h = ((edit.bottom.clamp(0.0, 1.0) * im.height).round() - y).clamp(
      1,
      im.height - y,
    );
    im = img.copyCrop(im, x: x, y: y, width: w, height: h);
  }

  final longest = im.width > im.height ? im.width : im.height;
  if (longest > job.maxSide) {
    final scale = job.maxSide / longest;
    im = img.copyResize(
      im,
      width: (im.width * scale).round().clamp(1, job.maxSide),
      height: (im.height * scale).round().clamp(1, job.maxSide),
      interpolation: img.Interpolation.average,
    );
  }

  if (edit.hasColor) im = _applyColor(im, edit);

  return Uint8List.fromList(
    img.encodeJpg(im, quality: job.quality),
  );
}

/// Brightness, contrast and the document look, through a lookup table so a
/// 3-megapixel page costs one pass.
img.Image _applyColor(img.Image src, ScanEdit edit) {
  final rgb = src.convert(format: img.Format.uint8, numChannels: 3);
  final bytes = rgb.getBytes(order: img.ChannelOrder.rgb);

  final b = edit.brightnessFactor;
  final c = edit.contrastFactor;
  final tone = Uint8List(256);
  for (var v = 0; v < 256; v++) {
    tone[v] = ((v * b - 128) * c + 128).round().clamp(0, 255);
  }

  if (edit.document) {
    // Grey, then stretch so the paper turns white and the ink dark.
    final hist = List<int>.filled(256, 0);
    for (var i = 0; i < bytes.length; i += 3) {
      final g = (bytes[i] * 77 + bytes[i + 1] * 151 + bytes[i + 2] * 28) >> 8;
      bytes[i] = g;
      hist[g]++;
    }
    final total = bytes.length ~/ 3;
    var lo = 0;
    var hi = 255;
    var acc = 0;
    for (var v = 0; v < 256; v++) {
      acc += hist[v];
      if (acc >= total * 0.02) {
        lo = v;
        break;
      }
    }
    acc = 0;
    for (var v = 255; v >= 0; v--) {
      acc += hist[v];
      if (acc >= total * 0.30) {
        hi = v;
        break;
      }
    }
    // A flat page has nothing to stretch.
    final stretch = hi - lo >= 32;
    for (var i = 0; i < bytes.length; i += 3) {
      var g = bytes[i];
      if (stretch) g = ((g - lo) * 255 ~/ (hi - lo)).clamp(0, 255);
      final t = tone[g];
      bytes[i] = t;
      bytes[i + 1] = t;
      bytes[i + 2] = t;
    }
  } else {
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = tone[bytes[i]];
    }
  }
  return img.Image.fromBytes(
    width: rgb.width,
    height: rgb.height,
    bytes: bytes.buffer,
    numChannels: 3,
  );
}
