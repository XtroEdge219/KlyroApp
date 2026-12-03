import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';

/// Why a chosen picture can't be used. [message] is safe to show.
class AvatarException implements Exception {
  final String message;
  const AvatarException(this.message);

  @override
  String toString() => message;
}

/// Opens the system chooser for a profile picture. Swappable so tests don't
/// need a platform dialog.
abstract class AvatarPicker {
  /// Null when the user cancels.
  Future<Uint8List?> pick();

  static AvatarPicker instance = const PlatformAvatarPicker();
}

class PlatformAvatarPicker implements AvatarPicker {
  const PlatformAvatarPicker();

  @override
  Future<Uint8List?> pick() async {
    final picked = await FilePicker.pickFiles(
      dialogTitle: 'Choose a profile photo',
      type: FileType.custom,
      allowedExtensions: AvatarLimits.extensions,
    );
    if (picked.isEmpty) return null;
    final file = picked.first;
    int? size;
    try {
      size = await file.length();
    } catch (_) {
      size = null; // unknown up front; the decoder will still refuse junk
    }
    if (size != null && size > AvatarLimits.maxSourceBytes) {
      throw const AvatarException(
        'That photo is too large. Choose one under 15 MB.',
      );
    }
    return file.readAsBytes();
  }
}

class AvatarLimits {
  AvatarLimits._();

  static const extensions = ['png', 'jpg', 'jpeg', 'webp'];
  static const maxSourceBytes = 15 * 1024 * 1024;

  /// The server refuses anything above this.
  static const maxUploadBytes = 1024 * 1024;
}

/// Turns any picked photo into a square PNG that is small enough to upload:
/// centre-cropped, then scaled down (never up) to 512 px, or 384 px if that
/// still doesn't fit the upload limit.
Future<Uint8List> prepareAvatar(Uint8List source) async {
  if (source.isEmpty) throw const AvatarException('That file is empty.');
  ui.Image image;
  try {
    final codec = await ui.instantiateImageCodec(source);
    image = (await codec.getNextFrame()).image;
  } catch (_) {
    throw const AvatarException(
      'That file isn’t a photo we can read. Use a PNG, JPEG or WebP.',
    );
  }
  try {
    for (final edge in const [512, 384, 256]) {
      final png = await _squarePng(image, edge);
      if (png.length <= AvatarLimits.maxUploadBytes) return png;
    }
    throw const AvatarException(
      'That photo is too detailed to upload. Try another one.',
    );
  } finally {
    image.dispose();
  }
}

Future<Uint8List> _squarePng(ui.Image image, int maxEdge) async {
  final side = image.width < image.height ? image.width : image.height;
  final out = side < maxEdge ? side : maxEdge;
  final src = ui.Rect.fromLTWH(
    (image.width - side) / 2,
    (image.height - side) / 2,
    side.toDouble(),
    side.toDouble(),
  );
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(
    image,
    src,
    ui.Rect.fromLTWH(0, 0, out.toDouble(), out.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.high,
  );
  final picture = recorder.endRecording();
  final scaled = await picture.toImage(out, out);
  picture.dispose();
  final data = await scaled.toByteData(format: ui.ImageByteFormat.png);
  scaled.dispose();
  if (data == null) throw const AvatarException('Couldn’t process that photo.');
  return data.buffer.asUint8List();
}
