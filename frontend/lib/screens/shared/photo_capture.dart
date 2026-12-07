import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';

import '../../core/services/library/scan_camera.dart';
import '../../core/services/library/scan_image_ops.dart';
import '../../core/services/permissions/device_permissions.dart';
import '../../core/services/quiz/quiz_source_file.dart';
import '../../core/widgets/ios_widgets.dart';
import '../student/scan_review_screen.dart';
import 'permission_prompts.dart';

/// Takes (or chooses) ONE photo and lets the user straighten, crop and clean it
/// up in the page editor. Returns a JPEG named [fileName], small enough for the
/// vision model, or null when the user cancelled or something failed (they
/// have already been told why).
///
/// Used where a single photo is read by AI: the Solver's "Scan photo" and Study
/// Chat's camera / photo attachments. The library's multi-page scan has its own
/// flow in `UploadMaterialScreen`.
Future<PickedQuizFile?> captureEditedPhoto(
  BuildContext context, {
  required ScanCamera camera,
  required ScanSource source,
  required String title,
  required String confirmLabel,
  String fileName = 'Photo.jpg',
  String afterwards = 'try again',
}) async {
  final fromCamera = source == ScanSource.camera;
  // Ask first, so a refusal is explained here instead of failing inside the
  // camera app. Browsers show their own prompt when the camera opens.
  if (fromCamera && !kIsWeb) {
    final allowed = await askForPermission(
      context,
      DevicePermission.camera,
      announce: false,
      afterwards: afterwards,
    );
    if (!allowed || !context.mounted) return null;
  }

  while (context.mounted) {
    PickedQuizFile? shot;
    try {
      if (fromCamera) {
        shot = await camera.capture(page: 1, source: ScanSource.camera);
      } else {
        final picked = await camera.pickFromGallery(firstPage: 1, limit: 1);
        shot = picked.isEmpty ? null : picked.first;
      }
    } on ScanCameraException catch (e) {
      if (!context.mounted) return null;
      if (e.needsSettings) {
        await showPermissionBlocked(
          context,
          title: e.problem == ScanCameraProblem.cameraDenied
              ? 'Camera is off'
              : 'Photos are off',
          reason: e.message,
          afterwards: afterwards,
        );
      } else {
        AppToast.show(
          context,
          fromCamera
              ? '${e.message} You can choose a photo instead.'
              : e.message,
        );
      }
      return null;
    } catch (_) {
      if (context.mounted) {
        AppToast.show(
          context,
          fromCamera
              ? 'The camera could not be opened. Try choosing a photo instead.'
              : 'Your photos could not be opened. Please try again.',
        );
      }
      return null;
    }
    // Cancelling the camera or the chooser simply leaves the user where they were.
    if (shot == null || !context.mounted) return null;

    Uint8List? raw;
    try {
      raw = await shot.read();
    } catch (_) {
      raw = null;
    }
    if (!context.mounted) return null;
    if (raw == null || raw.isEmpty) {
      AppToast.show(context, 'That photo was empty. Please try again.');
      return null;
    }

    final photo = raw;
    final result = await Navigator.of(context).push<ScanReviewResult>(
      CupertinoPageRoute<ScanReviewResult>(
        builder: (_) => ScanReviewScreen(
          photo: photo,
          title: title,
          confirmLabel: confirmLabel,
          retakeLabel: fromCamera ? 'Retake' : 'Choose another',
        ),
      ),
    );
    if (result == null) return null;
    if (result.action == ScanReviewAction.retake) continue;
    return PickedQuizFile.memory(fileName, result.bytes!);
  }
  return null;
}

/// Re-encodes a picture as a JPEG of at most [ScanImageOps.maxSide] px, so a
/// 12 MP phone photo fits through the AI request (Vercel stops request bodies
/// at 4.5 MB). PDFs, and pictures that can't be decoded, come back unchanged.
Future<QuizSourceFile> shrinkForAi(QuizSourceFile file) async {
  if (file.kind != QuizFileKind.image) return file;
  try {
    final bytes = await ScanImageOps.process(file.bytes, ScanEdit.none);
    if (bytes.length >= file.bytes.length && file.mimeType == 'image/jpeg') {
      return file;
    }
    return QuizSourceFile(
      name: file.name,
      bytes: bytes,
      kind: QuizFileKind.image,
      mimeType: 'image/jpeg',
    );
  } catch (_) {
    return file;
  }
}
