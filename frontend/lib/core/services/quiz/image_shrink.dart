import '../library/scan_image_ops.dart';
import 'quiz_source_file.dart';

/// Pictures at or under this size go to the AI as they are: re-encoding them
/// would cost more time than the upload it saves.
const int kShrinkAboveBytes = 512 * 1024;

/// Re-encodes a picture as a JPEG of at most [ScanImageOps.maxSide] px, so a
/// 12 MP phone photo or a full-size PNG screenshot uploads in a fraction of
/// the time and fits through the AI request (Vercel stops request bodies at
/// 4.5 MB). PDFs, small pictures and pictures that can't be decoded come back
/// unchanged.
Future<QuizSourceFile> shrinkForAi(QuizSourceFile file) async {
  if (file.kind != QuizFileKind.image) return file;
  if (file.bytes.length <= kShrinkAboveBytes) return file;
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
