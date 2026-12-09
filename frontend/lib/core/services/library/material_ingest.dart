import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../models/models.dart';
import '../quiz/quiz_errors.dart';
import '../quiz/quiz_services.dart';
import '../quiz/quiz_source_file.dart';
import '../quiz/text_extraction.dart';
import '../study_ai.dart';

/// Something went wrong reading a piece of study material. The message is safe
/// to show as-is.
class MaterialException implements Exception {
  final String message;

  /// False when trying again can never work (AI turned off for the account).
  final bool retryable;
  const MaterialException(this.message, {this.retryable = true});

  @override
  String toString() => 'MaterialException: $message';
}

/// The text of one piece of material, plus what could be worked out from it.
class IngestedMaterial {
  /// File name or web address the text came from.
  final String source;
  final String title;
  final String? subject;
  final String text;
  final int pages;
  final DocKind kind;

  const IngestedMaterial({
    required this.source,
    required this.title,
    required this.subject,
    required this.text,
    required this.pages,
    required this.kind,
  });
}

/// Turns files, web pages and pasted text into library material.
class MaterialIngestor {
  final QuizServices services;
  const MaterialIngestor(this.services);

  /// How much of the text is kept on the document (and sent to the server).
  static const int storedChars = 12000;
  static const int maxPageBytes = 2 * 1024 * 1024;
  static const Duration fetchTimeout = Duration(seconds: 15);

  // ───────────── files ─────────────

  Future<IngestedMaterial> fromFile(QuizSourceFile file) async {
    final ExtractedSource out;
    try {
      out = await services.buildPipeline().extractor.extract(file);
    } on QuizException catch (e) {
      throw MaterialException(
        e.message,
        retryable: e.kind != QuizErrorKind.aiBlocked,
      );
    }
    final title = titleFromFileName(file.name);
    return IngestedMaterial(
      source: file.name,
      title: title,
      subject: StudyAi.guessSubjectScored('$title\n${out.text}'),
      text: out.text,
      pages: out.pages < 1 ? 1 : out.pages,
      kind: file.kind == QuizFileKind.pdf ? DocKind.pdf : DocKind.image,
    );
  }

  /// Several scanned pages as one document, in the order they were taken.
  /// The title comes from the first page that has a heading-like line.
  IngestedMaterial fromScans(List<IngestedMaterial> pages) {
    final text = TextCleaner.clean(
      pages.map((p) => p.text.trim()).where((t) => t.isNotEmpty).join('\n\n'),
    );
    final title = titleFromText(text);
    return IngestedMaterial(
      source: 'Scan',
      title: title,
      subject: StudyAi.guessSubjectScored('$title\n$text'),
      text: text,
      pages: pages.fold<int>(0, (n, p) => n + p.pages),
      kind: DocKind.image,
    );
  }

  // ───────────── pasted text ─────────────

  IngestedMaterial fromText(String text) {
    final clean = TextCleaner.clean(text);
    final title = titleFromText(clean);
    return IngestedMaterial(
      source: 'Pasted text',
      title: title,
      subject: StudyAi.guessSubjectScored('$title\n$clean'),
      text: clean,
      pages: StudyAi.pagesForText(clean),
      kind: DocKind.note,
    );
  }

  // ───────────── web pages ─────────────

  static Uri? parseWebAddress(String raw) {
    final u = Uri.tryParse(raw.trim());
    if (u == null || !(u.scheme == 'http' || u.scheme == 'https')) return null;
    if (u.host.isEmpty || !u.host.contains('.')) return null;
    return u;
  }

  Future<IngestedMaterial> fromUrl(String address) async {
    final uri = parseWebAddress(address);
    if (uri == null) {
      throw const MaterialException(
        'Enter a full web address such as https://example.com/notes.',
      );
    }
    final client = services.httpClient();
    final http.Response res;
    try {
      res = await client
          .get(
            uri,
            headers: const {'accept': 'text/html,text/plain;q=0.9,*/*;q=0.5'},
          )
          .timeout(fetchTimeout);
    } catch (_) {
      throw MaterialException(
        kIsWeb
            ? 'This browser does not let the app read other websites. Paste the text instead, or add the link from the mobile app.'
            : 'Could not reach ${uri.host}. Check the address and your connection.',
      );
    } finally {
      client.close();
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw MaterialException(
        '${uri.host} did not allow the page to be read. Copy the text and paste it instead.',
      );
    }
    if (res.statusCode >= 400) {
      throw MaterialException(
        '${uri.host} answered with an error (${res.statusCode}).',
      );
    }
    final type = (res.headers['content-type'] ?? '').toLowerCase();
    if (type.contains('pdf') ||
        type.startsWith('image/') ||
        type.contains('octet-stream')) {
      throw const MaterialException(
        'That link points to a file, not a web page. Download it and use Choose PDF or Photo.',
      );
    }
    if (res.bodyBytes.length > maxPageBytes) {
      throw const MaterialException('That page is too large to read.');
    }
    final raw = utf8.decode(res.bodyBytes, allowMalformed: true);
    final isHtml = type.contains('html') || raw.trimLeft().startsWith('<');
    final page = isHtml
        ? HtmlText.parse(raw)
        : (title: '', text: TextCleaner.clean(raw));
    if (page.text.length < 40) {
      throw MaterialException(
        'No readable text was found on that page. It may need JavaScript or a sign-in — paste the text instead.',
      );
    }
    final title = page.title.isNotEmpty ? page.title : titleFromText(page.text);
    return IngestedMaterial(
      source: uri.toString(),
      title: _clip(title, 80),
      subject: StudyAi.guessSubjectScored('$title\n${page.text}'),
      text: page.text,
      pages: StudyAi.pagesForText(page.text),
      kind: DocKind.link,
    );
  }

  // ───────────── titles ─────────────

  static String titleFromFileName(String name) {
    final base = name
        .replaceAll(RegExp(r'\.[A-Za-z0-9]{2,5}$'), '')
        .replaceAll(RegExp(r'[_]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return base.isEmpty ? 'Untitled material' : _clip(base, 80);
  }

  /// A heading-like first line if there is one, otherwise the start of the
  /// first sentence.
  static String titleFromText(String text) {
    for (final line in text.split('\n')) {
      final t = line.replaceFirst(RegExp(r'^[#>*\-\s]+'), '').trim();
      if (t.length < 4) continue;
      if (t.length <= 70 && !RegExp(r'[.!?]$').hasMatch(t)) return t;
      break;
    }
    final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (flat.isEmpty) return 'Untitled notes';
    final first = flat.split(RegExp(r'(?<=[.!?])\s')).first;
    return _clip(first.replaceFirst(RegExp(r'[.!?]$'), ''), 60);
  }

  static String _clip(String s, int max) =>
      s.length <= max ? s : '${s.substring(0, max - 1).trimRight()}…';

  /// Text trimmed for storage on the document.
  static String forStorage(String text) => text.length <= storedChars
      ? text
      : text.substring(0, storedChars).trimRight();
}

/// A forgiving HTML-to-text pass for web pages (no DOM available here).
class HtmlText {
  HtmlText._();

  static ({String title, String text}) parse(String html) {
    final title = _decode(
      RegExp(
            r'<title[^>]*>([\s\S]*?)</title>',
            caseSensitive: false,
          ).firstMatch(html)?.group(1) ??
          '',
    ).replaceAll(RegExp(r'\s+'), ' ').trim();

    var body = html;
    // Prefer the article body when the page marks one.
    for (final tag in const ['article', 'main']) {
      final m = RegExp(
        '<$tag[\\s>][\\s\\S]*?</$tag>',
        caseSensitive: false,
      ).firstMatch(body);
      if (m != null && m.group(0)!.length > 400) {
        body = m.group(0)!;
        break;
      }
    }
    body = body
        .replaceAll(RegExp(r'<!--[\s\S]*?-->'), ' ')
        .replaceAll(
          RegExp(
            r'<(script|style|noscript|svg|nav|header|footer|aside|form|iframe)[\s\S]*?</\1>',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'</?(p|div|br|li|ul|ol|h[1-6]|tr|section|blockquote|pre|table)[^>]*>',
            caseSensitive: false,
          ),
          '\n',
        )
        .replaceAll(RegExp(r'<[^>]+>'), ' ');
    final text = TextCleaner.clean(_decode(body));
    return (title: title, text: text);
  }

  static const _named = {
    'amp': '&',
    'lt': '<',
    'gt': '>',
    'quot': '"',
    'apos': "'",
    'nbsp': ' ',
    'ndash': '–',
    'mdash': '—',
    'hellip': '…',
    'rsquo': '’',
    'lsquo': '‘',
    'ldquo': '“',
    'rdquo': '”',
  };

  static String _decode(String s) =>
      s.replaceAllMapped(RegExp(r'&(#x?[0-9A-Fa-f]+|[A-Za-z]+);'), (m) {
        final e = m.group(1)!;
        if (e.startsWith('#')) {
          final hex = e.startsWith('#x') || e.startsWith('#X');
          final code = int.tryParse(
            e.substring(hex ? 2 : 1),
            radix: hex ? 16 : 10,
          );
          return code == null || code > 0x10FFFF
              ? m.group(0)!
              : String.fromCharCode(code);
        }
        return _named[e] ?? m.group(0)!;
      });
}
