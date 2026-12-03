import 'package:image_picker/image_picker.dart';

import '../quiz/quiz_source_file.dart';

/// Takes one photo of a page. Swappable so tests don't need a camera.
abstract class ScanCamera {
  /// Null when the user cancels. [page] is 1-based and only names the file.
  Future<PickedQuizFile?> capture({required int page});
}

/// The device camera on phones; browsers and desktops open their photo chooser
/// instead (image_picker's own fallback).
class PlatformScanCamera implements ScanCamera {
  const PlatformScanCamera();

  @override
  Future<PickedQuizFile?> capture({required int page}) async {
    final shot = await ImagePicker().pickImage(
      source: ImageSource.camera,
      // Plenty for OCR, and keeps a page well under the plan's photo cap.
      maxWidth: 2200,
      imageQuality: 85,
    );
    if (shot == null) return null;
    // The chooser on desktop/web can hand back a PNG; keep its real extension.
    final dot = shot.name.lastIndexOf('.');
    final named = dot < 0 ? '' : shot.name.substring(dot + 1).toLowerCase();
    final ext = QuizFileLimits.extensions.contains(named) && named != 'pdf'
        ? named
        : 'jpg';
    int? size;
    try {
      size = await shot.length();
    } catch (_) {
      size = null;
    }
    return PickedQuizFile(
      name: 'Scan page $page.$ext',
      size: size,
      read: shot.readAsBytes,
    );
  }
}
