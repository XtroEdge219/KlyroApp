import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../quiz/quiz_source_file.dart';

/// Where a scanned page comes from.
enum ScanSource { camera, gallery }

enum ScanCameraProblem {
  /// The user refused (or has blocked) camera access.
  cameraDenied,

  /// The user refused (or has blocked) access to their photos.
  photosDenied,

  /// No camera, or the system could not open one.
  unavailable,
}

/// Why a photo could not be taken or chosen. [message] is safe to show.
class ScanCameraException implements Exception {
  final ScanCameraProblem problem;
  final String message;
  const ScanCameraException(this.problem, this.message);

  /// Settings can fix it.
  bool get needsSettings =>
      problem == ScanCameraProblem.cameraDenied ||
      problem == ScanCameraProblem.photosDenied;

  @override
  String toString() => 'ScanCameraException($problem): $message';
}

/// Takes or chooses photos of pages. Swappable so tests don't need a camera.
abstract class ScanCamera {
  /// One photo from the camera or the gallery; null when the user cancels.
  /// [page] is 1-based and only names the file. Throws [ScanCameraException].
  Future<PickedQuizFile?> capture({
    required int page,
    ScanSource source = ScanSource.camera,
  });

  /// Several photos from the gallery at once (at most [limit]); empty when the
  /// user cancels. Throws [ScanCameraException].
  Future<List<PickedQuizFile>> pickFromGallery({
    required int firstPage,
    required int limit,
  });

  /// A photo whose result was lost because Android ended the app while the
  /// camera was open (it frees memory for the camera app). Null when there is
  /// none, and everywhere except Android.
  Future<PickedQuizFile?> recoverLost({int page = 1});
}

/// The device camera on phones; browsers and desktops open their photo chooser
/// instead (image_picker's own fallback).
class PlatformScanCamera implements ScanCamera {
  const PlatformScanCamera();

  // Plenty for OCR, and keeps a page well under the plan's photo cap.
  static const double _maxWidth = 2400;
  static const int _quality = 88;

  @override
  Future<PickedQuizFile?> capture({
    required int page,
    ScanSource source = ScanSource.camera,
  }) async {
    final XFile? shot;
    try {
      shot = await ImagePicker().pickImage(
        source: source == ScanSource.camera
            ? ImageSource.camera
            : ImageSource.gallery,
        maxWidth: _maxWidth,
        imageQuality: _quality,
        // Reading photo metadata would ask for photo-library access on iOS even
        // when only the camera is used.
        requestFullMetadata: false,
      );
    } on PlatformException catch (e) {
      throw _map(e, source);
    }
    return shot == null ? null : _wrap(shot, page);
  }

  @override
  Future<List<PickedQuizFile>> pickFromGallery({
    required int firstPage,
    required int limit,
  }) async {
    if (limit <= 0) return const [];
    final List<XFile> shots;
    try {
      shots = await ImagePicker().pickMultiImage(
        maxWidth: _maxWidth,
        imageQuality: _quality,
        limit: limit < 2 ? null : limit,
        requestFullMetadata: false,
      );
    } on PlatformException catch (e) {
      throw _map(e, ScanSource.gallery);
    }
    return [
      for (var i = 0; i < shots.length && i < limit; i++)
        _wrap(shots[i], firstPage + i),
    ];
  }

  @override
  Future<PickedQuizFile?> recoverLost({int page = 1}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final lost = await ImagePicker().retrieveLostData();
      if (lost.isEmpty) return null;
      final files = lost.files ?? [if (lost.file != null) lost.file!];
      return files.isEmpty ? null : _wrap(files.first, page);
    } catch (_) {
      return null;
    }
  }

  ScanCameraException _map(PlatformException e, ScanSource source) {
    switch (e.code) {
      case 'camera_access_denied':
        return const ScanCameraException(
          ScanCameraProblem.cameraDenied,
          'StudyBuddy needs the camera to scan pages.',
        );
      case 'photo_access_denied':
        return const ScanCameraException(
          ScanCameraProblem.photosDenied,
          'StudyBuddy needs access to your photos to add a picture.',
        );
      default:
        return ScanCameraException(
          ScanCameraProblem.unavailable,
          source == ScanSource.camera
              ? 'The camera could not be opened on this device.'
              : 'Your photos could not be opened.',
        );
    }
  }

  PickedQuizFile _wrap(XFile shot, int page) {
    // The chooser on desktop/web can hand back a PNG; keep its real extension.
    final dot = shot.name.lastIndexOf('.');
    final named = dot < 0 ? '' : shot.name.substring(dot + 1).toLowerCase();
    final ext = QuizFileLimits.extensions.contains(named) && named != 'pdf'
        ? named
        : 'jpg';
    return PickedQuizFile(
      name: 'Scan page $page.$ext',
      // The length is only known after reading; the validator measures bytes.
      size: null,
      read: shot.readAsBytes,
    );
  }
}
