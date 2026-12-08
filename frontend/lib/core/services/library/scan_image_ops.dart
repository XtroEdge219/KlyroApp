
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

/// The colour look of a scanned page.
enum ScanFilter {
  original('Original'),
  grayscale('Grayscale'),

  /// Greys the page and stretches the levels so the paper turns white.
  document('Document'),

  /// Pure black ink on white, thresholded against the local light so shadows
  /// across the page don't turn into black patches.
  blackWhite('B&W');

  const ScanFilter(this.label);
  final String label;
}

/// Part of a picture, as fractions of its width and height.
@immutable
class ScanRect {
  final double left;
  final double top;
  final double right;
  final double bottom;

  const ScanRect(this.left, this.top, this.right, this.bottom);

  /// The same area once the picture is turned [quarterTurns] clockwise.
  ScanRect turned(int quarterTurns) {
    var r = this;
    for (var i = 0; i < quarterTurns % 4; i++) {
      r = ScanRect(_snap(1 - r.bottom), r.left, _snap(1 - r.top), r.right);
    }
    return r;
  }

  /// Rounds away float noise so four turns land exactly where they started.
  static double _snap(double v) => (v * 1e9).round() / 1e9;

  @override
  bool operator ==(Object other) =>
      other is ScanRect &&
      other.left == left &&
      other.top == top &&
      other.right == right &&
      other.bottom == bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);

  @override
  String toString() => 'ScanRect($left, $top, $right, $bottom)';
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

  final ScanFilter filter;

  const ScanEdit({
    this.quarterTurns = 0,
    this.left = 0,
    this.top = 0,
    this.right = 1,
    this.bottom = 1,
    this.brightness = 0,
    this.contrast = 0,
    this.filter = ScanFilter.original,
  });

  static const none = ScanEdit();

  /// Smallest side a crop may shrink to, as a fraction of the photo.
  static const minCrop = 0.12;

  bool get hasCrop =>
      left > 0.002 || top > 0.002 || right < 0.998 || bottom < 0.998;
  bool get hasColor =>
      brightness != 0 || contrast != 0 || filter != ScanFilter.original;
  bool get isIdentity => quarterTurns % 4 == 0 && !hasCrop && !hasColor;

  ScanRect get crop => ScanRect(left, top, right, bottom);

  ScanEdit withCrop(ScanRect r) =>
      copyWith(left: r.left, top: r.top, right: r.right, bottom: r.bottom);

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
    ScanFilter? filter,
  }) => ScanEdit(
    quarterTurns: quarterTurns ?? this.quarterTurns,
    left: left ?? this.left,
    top: top ?? this.top,
    right: right ?? this.right,
    bottom: bottom ?? this.bottom,
    brightness: brightness ?? this.brightness,
    contrast: contrast ?? this.contrast,
    filter: filter ?? this.filter,
  );

  /// Turning the photo turns the crop with it, so it still frames the page.
  ScanEdit rotated(int delta) {
    final turns = (quarterTurns + delta) % 4;
    return withCrop(crop.turned((delta % 4 + 4) % 4)).copyWith(
      quarterTurns: turns,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ScanEdit &&
      other.quarterTurns == quarterTurns &&
      other.crop == crop &&
      other.brightness == brightness &&
      other.contrast == contrast &&
      other.filter == filter;

  @override
  int get hashCode =>
      Object.hash(quarterTurns, crop, brightness, contrast, filter);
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

  /// Where a light sheet of paper seems to sit on a darker background, in the
  /// unrotated photo. Null when no clear page edge stands out.
  final ScanRect? page;

  const ScanQuality({
    required this.width,
    required this.height,
    required this.mean,
    required this.spread,
    this.page,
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

  /// Finds a light page on a darker background (see [ScanQuality.page]).
  @visibleForTesting
  static ScanRect? detectPage(img.Image im) => _detectPage(im);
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
  final edges = img.copyResize(
    full,
    width: full.width >= full.height ? 200 : null,
    height: full.height > full.width ? 200 : null,
    interpolation: img.Interpolation.average,
  );
  return ScanQuality(
    width: full.width,
    height: full.height,
    mean: mean,
    spread: variance <= 0 ? 0 : _sqrt(variance),
    page: _detectPage(edges),
  );
}

/// Splits the picture into light and dark with Otsu's threshold, then takes
/// the largest block of light rows and columns as the page.
ScanRect? _detectPage(img.Image im) {
  final w = im.width;
  final h = im.height;
  if (w < 8 || h < 8) return null;
  final lum = Uint8List(w * h);
  final hist = List<int>.filled(256, 0);
  var i = 0;
  for (final p in im) {
    final l = (0.299 * p.r + 0.587 * p.g + 0.114 * p.b).round().clamp(0, 255);
    lum[i++] = l;
    hist[l]++;
  }
  final total = w * h;

  // Otsu: the cut that best separates the two groups of brightness.
  var sumAll = 0.0;
  for (var v = 0; v < 256; v++) {
    sumAll += v * hist[v];
  }
  var bestT = -1;
  var bestVar = -1.0;
  var wDark = 0;
  var sumDark = 0.0;
  for (var t = 0; t < 255; t++) {
    wDark += hist[t];
    sumDark += t * hist[t];
    final wLight = total - wDark;
    if (wDark == 0 || wLight == 0) continue;
    final mDark = sumDark / wDark;
    final mLight = (sumAll - sumDark) / wLight;
    final between = wDark * wLight * (mLight - mDark) * (mLight - mDark);
    if (between > bestVar) {
      bestVar = between;
      bestT = t;
    }
  }
  if (bestT < 0) return null;
  var nDark = 0;
  var sDark = 0.0;
  for (var v = 0; v <= bestT; v++) {
    nDark += hist[v];
    sDark += v * hist[v];
  }
  final nLight = total - nDark;
  if (nDark == 0 || nLight == 0) return null;
  final gap = (sumAll - sDark) / nLight - sDark / nDark;
  if (gap < 40 || nLight > total * 0.95) return null;

  bool light(int x, int y) => lum[y * w + x] > bestT;

  List<double> rowFill(int x0, int x1) => [
    for (var y = 0; y < h; y++)
      () {
        var c = 0;
        for (var x = x0; x <= x1; x++) {
          if (light(x, y)) c++;
        }
        return c / (x1 - x0 + 1);
      }(),
  ];
  List<double> colFill(int y0, int y1) => [
    for (var x = 0; x < w; x++)
      () {
        var c = 0;
        for (var y = y0; y <= y1; y++) {
          if (light(x, y)) c++;
        }
        return c / (y1 - y0 + 1);
      }(),
  ];

  var rows = _longestRun(rowFill(0, w - 1), 0.35, (h * 0.02).ceil());
  if (rows == null) return null;
  var cols = _longestRun(colFill(rows.$1, rows.$2), 0.35, (w * 0.02).ceil());
  if (cols == null) return null;
  rows = _longestRun(rowFill(cols.$1, cols.$2), 0.5, (h * 0.02).ceil());
  if (rows == null) return null;
  cols = _longestRun(colFill(rows.$1, rows.$2), 0.5, (w * 0.02).ceil());
  if (cols == null) return null;

  final r = ScanRect(
    cols.$1 / w,
    rows.$1 / h,
    (cols.$2 + 1) / w,
    (rows.$2 + 1) / h,
  );
  if (r.right - r.left < 0.2 || r.bottom - r.top < 0.2) return null;
  if (r.left < 0.02 && r.top < 0.02 && r.right > 0.98 && r.bottom > 0.98) {
    return null;
  }
  return r;
}

/// First and last index of the longest stretch where [fill] ≥ [min], letting
/// short dips of up to [gap] entries (a line of text) pass.
(int, int)? _longestRun(List<double> fill, double min, int gap) {
  int? bestStart;
  var bestEnd = -1;
  int? start;
  var last = -1 << 30;
  for (var i = 0; i < fill.length; i++) {
    if (fill[i] < min) continue;
    if (start == null || i - last - 1 > gap) start = i;
    last = i;
    if (bestStart == null || last - start > bestEnd - bestStart) {
      bestStart = start;
      bestEnd = last;
    }
  }
  return bestStart == null ? null : (bestStart, bestEnd);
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

/// Brightness, contrast and the filter, through a lookup table so a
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

  if (edit.filter == ScanFilter.grayscale ||
      edit.filter == ScanFilter.blackWhite) {
    final grey = Uint8List(bytes.length ~/ 3);
    for (var i = 0, j = 0; i < bytes.length; i += 3, j++) {
      grey[j] =
          tone[(bytes[i] * 77 + bytes[i + 1] * 151 + bytes[i + 2] * 28) >> 8];
    }
    final out = edit.filter == ScanFilter.blackWhite
        ? _threshold(grey, rgb.width, rgb.height)
        : grey;
    for (var i = 0, j = 0; i < bytes.length; i += 3, j++) {
      bytes[i] = out[j];
      bytes[i + 1] = out[j];
      bytes[i + 2] = out[j];
    }
  } else if (edit.filter == ScanFilter.document) {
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

/// Bradley's adaptive threshold: a pixel is ink when it is clearly darker than
/// the average of its neighbourhood, so uneven light doesn't black out a
/// corner of the page.
Uint8List _threshold(Uint8List grey, int w, int h) {
  final stride = w + 1;
  final sums = Float64List(stride * (h + 1));
  for (var y = 0; y < h; y++) {
    var row = 0.0;
    for (var x = 0; x < w; x++) {
      row += grey[y * w + x];
      sums[(y + 1) * stride + x + 1] = sums[y * stride + x + 1] + row;
    }
  }
  final half = ((w > h ? w : h) ~/ 32).clamp(4, 200);
  final out = Uint8List(grey.length);
  for (var y = 0; y < h; y++) {
    final y0 = (y - half).clamp(0, h - 1);
    final y1 = (y + half).clamp(0, h - 1);
    for (var x = 0; x < w; x++) {
      final x0 = (x - half).clamp(0, w - 1);
      final x1 = (x + half).clamp(0, w - 1);
      final count = (x1 - x0 + 1) * (y1 - y0 + 1);
      final sum = sums[(y1 + 1) * stride + x1 + 1] -
          sums[y0 * stride + x1 + 1] -
          sums[(y1 + 1) * stride + x0] +
          sums[y0 * stride + x0];
      out[y * w + x] = grey[y * w + x] * count <= sum * 0.88 ? 0 : 255;
    }
  }
  return out;
}
