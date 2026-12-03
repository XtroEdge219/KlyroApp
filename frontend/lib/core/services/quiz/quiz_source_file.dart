import 'dart:typed_data';

import '../subscription/plan_catalog.dart';

enum QuizFileKind { pdf, image }

/// A validated file the user chose to build a quiz from.
class QuizSourceFile {
  final String name;
  final Uint8List bytes;
  final QuizFileKind kind;
  final String mimeType;

  const QuizSourceFile({
    required this.name,
    required this.bytes,
    required this.kind,
    required this.mimeType,
  });

  int get size => bytes.length;
}

/// A file as handed over by the picker: contents are read lazily so oversized
/// files can be refused without loading them.
class PickedQuizFile {
  final String name;

  /// Size in bytes when the picker knows it up front.
  final int? size;
  final Future<Uint8List?> Function() read;

  const PickedQuizFile({required this.name, this.size, required this.read});

  /// Convenience for tests and in-memory data.
  factory PickedQuizFile.memory(String name, Uint8List bytes) =>
      PickedQuizFile(name: name, size: bytes.length, read: () async => bytes);
}

class QuizFileLimits {
  QuizFileLimits._();

  static const int maxPdfBytes = 20 * 1024 * 1024;
  static const int maxImageBytes = 10 * 1024 * 1024;
  static const int maxFiles = 5;
  static const List<String> extensions = ['pdf', 'png', 'jpg', 'jpeg', 'webp'];
}

/// Upload caps for one quiz. The plan decides them; [standard] is what the app
/// falls back to when it has no plan to ask.
class UploadLimits {
  final int maxFiles;
  final int maxPdfBytes;
  final int maxImageBytes;

  /// Appended to size/count refusals to point at the plan that allows more.
  final String? upgradeHint;

  const UploadLimits({
    required this.maxFiles,
    required this.maxPdfBytes,
    required this.maxImageBytes,
    this.upgradeHint,
  });

  static const standard = UploadLimits(
    maxFiles: QuizFileLimits.maxFiles,
    maxPdfBytes: QuizFileLimits.maxPdfBytes,
    maxImageBytes: QuizFileLimits.maxImageBytes,
  );

  factory UploadLimits.forPlan(PlanId plan) {
    final l = limitsFor(plan);
    final next = plan.isPaid
        ? (plan == PlanId.pro ? PlanId.max : null)
        : PlanId.pro;
    final up = next == null ? null : limitsFor(next);
    final nextLabel = next?.label;
    return UploadLimits(
      maxFiles: l.maxFilesPerQuiz,
      maxPdfBytes: l.maxPdfBytes,
      maxImageBytes: l.maxImageBytes,
      upgradeHint: up == null
          ? null
          : '$nextLabel allows ${up.maxFilesPerQuiz} files, PDFs up to ${up.maxPdfMb} MB and images up to ${up.maxImageMb} MB.',
    );
  }

  /// Same caps as the plan reports (use the server's numbers when known).
  factory UploadLimits.fromPlanLimits(PlanId plan, PlanLimits l) {
    final base = UploadLimits.forPlan(plan);
    return UploadLimits(
      maxFiles: l.maxFilesPerQuiz,
      maxPdfBytes: l.maxPdfBytes,
      maxImageBytes: l.maxImageBytes,
      upgradeHint: base.upgradeHint,
    );
  }

  String _hint() => upgradeHint == null ? '' : ' $upgradeHint';
}

class FileRejection {
  final String name;
  final String reason;
  const FileRejection(this.name, this.reason);
}

class QuizFileBatch {
  final List<QuizSourceFile> accepted;
  final List<FileRejection> rejected;
  const QuizFileBatch(this.accepted, this.rejected);
}

/// Checks a picked file by extension, size and magic bytes (a renamed `.txt`
/// must not get through as a PDF).
class QuizFileValidator {
  QuizFileValidator._();

  static String _ext(String name) {
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  static bool _startsWith(Uint8List b, List<int> sig, [int offset = 0]) {
    if (b.length < offset + sig.length) return false;
    for (var i = 0; i < sig.length; i++) {
      if (b[offset + i] != sig[i]) return false;
    }
    return true;
  }

  static bool _looksLikePdf(Uint8List b) {
    // The header may be preceded by a little junk, but must be near the start.
    final end = b.length < 1024 ? b.length : 1024;
    const sig = [0x25, 0x50, 0x44, 0x46, 0x2D]; // %PDF-
    for (var i = 0; i + sig.length <= end; i++) {
      if (_startsWith(b, sig, i)) return true;
    }
    return false;
  }

  static String? _imageMime(Uint8List b) {
    if (_startsWith(b, const [0x89, 0x50, 0x4E, 0x47])) return 'image/png';
    if (_startsWith(b, const [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
    if (_startsWith(b, const [0x52, 0x49, 0x46, 0x46]) &&
        _startsWith(b, const [0x57, 0x45, 0x42, 0x50], 8)) {
      return 'image/webp';
    }
    return null;
  }

  /// Cheap checks that need no file contents: type and size. Lets the app
  /// refuse a huge file before reading it into memory.
  static String? precheck(
    String name,
    int? size, {
    UploadLimits limits = UploadLimits.standard,
  }) {
    final ext = _ext(name);
    if (ext == 'heic' || ext == 'heif') {
      return 'HEIC photos are not supported. Export the photo as JPG or PNG.';
    }
    if (!QuizFileLimits.extensions.contains(ext)) {
      return 'Unsupported file type. Use a PDF, PNG, JPG or WEBP.';
    }
    if (size == 0) return 'The file is empty.';
    if (size != null) {
      final limit = ext == 'pdf' ? limits.maxPdfBytes : limits.maxImageBytes;
      if (size > limit) {
        return '${ext == 'pdf' ? 'PDF' : 'Image'} is ${formatSize(size)}. '
            'The limit is ${formatSize(limit)}.${limits._hint()}';
      }
    }
    return null;
  }

  /// Returns the accepted file, or the reason it was refused.
  static ({QuizSourceFile? file, String? error}) validate(
    String name,
    Uint8List? bytes, {
    UploadLimits limits = UploadLimits.standard,
  }) {
    if (bytes == null || bytes.isEmpty) {
      return (file: null, error: 'The file is empty or could not be read.');
    }
    final early = precheck(name, bytes.length, limits: limits);
    if (early != null) return (file: null, error: early);

    final ext = _ext(name);
    if (ext == 'pdf') {
      if (!_looksLikePdf(bytes)) {
        return (file: null, error: 'This does not look like a valid PDF file.');
      }
      return (
        file: QuizSourceFile(
          name: name,
          bytes: bytes,
          kind: QuizFileKind.pdf,
          mimeType: 'application/pdf',
        ),
        error: null,
      );
    }
    final mime = _imageMime(bytes);
    if (mime == null) {
      return (
        file: null,
        error: 'This does not look like a valid PNG, JPG or WEBP image.',
      );
    }
    return (
      file: QuizSourceFile(
        name: name,
        bytes: bytes,
        kind: QuizFileKind.image,
        mimeType: mime,
      ),
      error: null,
    );
  }

  /// Validates [incoming] against the files already chosen: per-file rules,
  /// duplicates and the overall file count.
  static Future<QuizFileBatch> validateBatch(
    List<QuizSourceFile> existing,
    List<PickedQuizFile> incoming, {
    UploadLimits limits = UploadLimits.standard,
  }) async {
    final accepted = <QuizSourceFile>[];
    final rejected = <FileRejection>[];
    for (final f in incoming) {
      if (existing.length + accepted.length >= limits.maxFiles) {
        rejected.add(
          FileRejection(
            f.name,
            'You can add up to ${limits.maxFiles} file${limits.maxFiles == 1 ? '' : 's'} at a time.${limits._hint()}',
          ),
        );
        continue;
      }
      final early = precheck(f.name, f.size, limits: limits);
      if (early != null) {
        rejected.add(FileRejection(f.name, early));
        continue;
      }
      Uint8List? bytes;
      try {
        bytes = await f.read();
      } catch (_) {
        bytes = null;
      }
      final r = validate(f.name, bytes, limits: limits);
      if (r.file == null) {
        rejected.add(FileRejection(f.name, r.error!));
        continue;
      }
      final file = r.file!;
      final dup = [
        ...existing,
        ...accepted,
      ].any((e) => e.name == file.name && e.size == file.size);
      if (dup) {
        rejected.add(FileRejection(f.name, 'This file is already added.'));
        continue;
      }
      accepted.add(file);
    }
    return QuizFileBatch(accepted, rejected);
  }

  static String formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
