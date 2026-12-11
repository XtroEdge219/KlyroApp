import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// Saves a generated PDF where the user chooses (a download on the web).
/// Swappable so tests can capture files instead of opening a dialog.
class PdfSaver {
  const PdfSaver();

  static PdfSaver instance = const PdfSaver();

  /// True once saved, false when the user cancelled the save dialog.
  Future<bool> save(String fileName, Uint8List bytes) async {
    final where = await FilePicker.saveFile(
      dialogTitle: 'Save PDF',
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/pdf',
    );
    return where != null;
  }
}
