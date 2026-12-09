import 'package:flutter/foundation.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

import 'ai_client.dart';
import 'image_shrink.dart';
import 'quiz_errors.dart';
import 'quiz_source_file.dart';

/// Reads text out of a picture.
abstract class OcrEngine {
  Future<String> recognize(QuizSourceFile image);
}

/// OCR through a vision-capable model on the configured AI endpoint. Works on
/// every platform the app runs on, including the web.
class AiVisionOcrEngine implements OcrEngine {
  final AiClient client;
  AiVisionOcrEngine(this.client);

  static const _prompt =
      'Transcribe all the text in this image exactly as written, in reading '
      'order. Keep headings, lists, formulas and table rows on separate lines. '
      'Do not describe the image, do not summarise and do not add commentary. '
      'If it is a screenshot, skip the phone or app interface around the '
      'content (status bar, clock, battery, buttons, tab bars). '
      'If the image contains no readable text, reply with exactly: NO_TEXT';

  @override
  Future<String> recognize(QuizSourceFile image) async {
    // A full-size photo or PNG screenshot is several MB; most of the wait was
    // uploading it. Text reads just as well at ScanImageOps.maxSide.
    final small = await shrinkForAi(image);
    final String text;
    try {
      text = await client.chat(
        [
          AiMessage.user(
            _prompt,
            images: [AiImage(small.bytes, small.mimeType)],
          ),
        ],
        temperature: 0,
        maxTokens: AiBudget.ocrPage,
      );
    } on AiException catch (e) {
      if (e.isBlocked) {
        throw QuizException(QuizErrorKind.aiBlocked, e.message);
      }
      throw QuizException(
        e.kind == AiErrorKind.notConfigured
            ? QuizErrorKind.aiNotConfigured
            : QuizErrorKind.ocrFailed,
        'Could not read "${image.name}": ${e.message}',
        retryable: e.retryable,
      );
    }
    final cleaned = TextCleaner.clean(text);
    return cleaned == 'NO_TEXT' ? '' : cleaned;
  }
}

/// Text pulled from one uploaded file.
class ExtractedSource {
  final String name;
  final String text;
  final int pages;
  final bool usedOcr;
  const ExtractedSource({
    required this.name,
    required this.text,
    required this.pages,
    required this.usedOcr,
  });
}

class TextCleaner {
  TextCleaner._();

  /// Normalises whitespace and removes control characters and PDF artefacts
  /// without flattening paragraph breaks.
  static String clean(String raw) {
    var t = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll(
          RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]'),
          '',
        )
        .replaceAll(RegExp(r'\u00A0'), ' ')
        // Re-join words hyphenated across a line break.
        .replaceAllMapped(
          RegExp(r'(\p{L})-\n(\p{Ll})', unicode: true),
          (m) => '${m[1]}${m[2]}',
        )
        .replaceAll(RegExp(r'[ \t]+'), ' ')
        .replaceAll(RegExp(r' ?\n ?'), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n');
    t = t.trim();
    return t;
  }
}

class PdfExtraction {
  final String text;
  final int pages;
  const PdfExtraction(this.text, this.pages);
}

/// Top-level so it can run in a background isolate via [compute].
PdfExtraction _extractPdf(Uint8List bytes) {
  final doc = PdfDocument(inputBytes: bytes);
  try {
    final pages = doc.pages.count;
    final text = PdfTextExtractor(doc).extractText();
    return PdfExtraction(text, pages);
  } finally {
    doc.dispose();
  }
}

/// Turns uploaded PDFs (text layer) and images (OCR) into plain text.
class DocumentTextExtractor {
  final OcrEngine? ocr;
  DocumentTextExtractor({this.ocr});

  Future<ExtractedSource> extract(QuizSourceFile file) {
    return switch (file.kind) {
      QuizFileKind.pdf => _pdf(file),
      QuizFileKind.image => _image(file),
    };
  }

  Future<ExtractedSource> _pdf(QuizSourceFile file) async {
    final PdfExtraction r;
    try {
      r = await compute(_extractPdf, file.bytes);
    } catch (e) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('password') || msg.contains('encrypt')) {
        throw QuizException(
          QuizErrorKind.protectedPdf,
          '"${file.name}" is password-protected. Remove the password and upload it again.',
        );
      }
      throw QuizException(
        QuizErrorKind.corruptPdf,
        '"${file.name}" could not be opened. The file may be damaged.',
      );
    }
    final text = TextCleaner.clean(r.text);
    if (text.length < 20) {
      throw QuizException(
        QuizErrorKind.noText,
        '"${file.name}" has no selectable text. It looks like a scan. '
        'Upload photos of its pages instead and the text will be read with OCR.',
      );
    }
    return ExtractedSource(
      name: file.name,
      text: text,
      pages: r.pages,
      usedOcr: false,
    );
  }

  Future<ExtractedSource> _image(QuizSourceFile file) async {
    final engine = ocr;
    if (engine == null) {
      throw const QuizException(
        QuizErrorKind.aiNotConfigured,
        'Reading text from images needs AI, which needs a StudyBuddy account. Upload a PDF instead.',
      );
    }
    final text = await engine.recognize(file);
    if (text.length < 20) {
      throw QuizException(
        QuizErrorKind.noText,
        'No readable text was found in "${file.name}". Try a sharper, well-lit photo.',
      );
    }
    return ExtractedSource(
      name: file.name,
      text: text,
      pages: 1,
      usedOcr: true,
    );
  }
}
