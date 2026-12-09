import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../api/api_client.dart';
import '../api/error_copy.dart';
import 'ai_settings.dart';

enum AiErrorKind {
  notConfigured,
  auth,
  rateLimit,
  network,
  timeout,
  server,
  badResponse,
  rejected,

  /// An admin turned AI off for this account (`403 ai_blocked`).
  blocked,
}

class AiException implements Exception {
  final AiErrorKind kind;
  final String message;
  const AiException(this.kind, this.message);

  /// AI is switched off for this account: retrying can never help.
  bool get isBlocked => kind == AiErrorKind.blocked;

  bool get retryable =>
      kind == AiErrorKind.rateLimit ||
      kind == AiErrorKind.network ||
      kind == AiErrorKind.timeout ||
      kind == AiErrorKind.server;

  @override
  String toString() => 'AiException(${kind.name}): $message';
}

class AiImage {
  final Uint8List bytes;
  final String mimeType;
  const AiImage(this.bytes, this.mimeType);
}

class AiMessage {
  final String role;
  final String text;
  final List<AiImage> images;
  const AiMessage(this.role, this.text, {this.images = const []});

  const AiMessage.system(String text) : this('system', text);
  const AiMessage.user(String text, {List<AiImage> images = const []})
    : this('user', text, images: images);

  Map<String, Object?> toJson() {
    if (images.isEmpty) return {'role': role, 'content': text};
    return {
      'role': role,
      'content': [
        {'type': 'text', 'text': text},
        for (final img in images)
          {
            'type': 'image_url',
            'image_url': {
              'url': 'data:${img.mimeType};base64,${base64Encode(img.bytes)}',
            },
          },
      ],
    };
  }
}

/// Longest answer (output tokens) each AI task may write. Output is most of
/// the token bill, so every call asks for what its task needs instead of the
/// server's cap; the server still never goes above the admin's "Max answer
/// length". Quiz budgets are generous on purpose: cut-off JSON loses the whole
/// answer and costs a second call.
abstract final class AiBudget {
  static const hint = 120;
  static const followUp = 600;
  static const chat = 900;
  static const voiceChat = 500;

  /// "Solve this" on an attached sheet can hold several problems.
  static const chatWithAttachment = 1600;
  static const scan = 800;
  static const ocrPage = 2500;
  static const solve = 1400;

  /// About 150 tokens per question plus the title and JSON around them.
  static int quiz(int questions) => 300 + questions * 220;
}

/// Thin client for an OpenAI-compatible `/chat/completions` endpoint. Every
/// failure surfaces as an [AiException] with a message fit for the UI.
class AiClient {
  final AiSettings settings;
  final http.Client? _http;
  final ApiClient? _gateway;
  final Duration timeout;

  AiClient({
    required this.settings,
    http.Client? client,
    this.timeout = const Duration(seconds: 90),
  }) : _http = client ?? http.Client(),
       _gateway = null;

  /// The app's own AI, reached through the StudyBuddy server (`/api/ai/chat`).
  /// The provider key and model live on the server; nothing is configured here.
  AiClient.builtIn(ApiClient api, {this.timeout = const Duration(seconds: 90)})
    : settings = const AiSettings(baseUrl: '', apiKey: '', model: 'built-in'),
      _http = null,
      _gateway = api;

  String get _base {
    var base = settings.baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return base;
  }

  /// XtroEdge AI has no chat-completions route: it speaks the Messages format
  /// at `<base>/messages` (same translation as the server's `callProvider`).
  bool get _messagesApi =>
      Uri.tryParse(_base)?.host.endsWith('xtroedge.com') ?? false;

  Uri get _endpoint =>
      Uri.parse(_messagesApi ? '$_base/messages' : '$_base/chat/completions');

  /// [messages] as a Messages request: system text apart, neighbouring turns
  /// with the same role merged, images as base64 blocks. No `temperature`:
  /// XtroEdge's current models reject it.
  static Map<String, Object?> _messagesBody(
    List<AiMessage> messages,
    String model,
    int? maxTokens,
  ) {
    final system = <String>[];
    final turns = <Map<String, Object?>>[];
    for (final m in messages) {
      if (m.role == 'system') {
        system.add(m.text);
        continue;
      }
      final blocks = <Map<String, Object?>>[
        if (m.text.isNotEmpty || m.images.isEmpty)
          {'type': 'text', 'text': m.text},
        for (final img in m.images)
          {
            'type': 'image',
            'source': {
              'type': 'base64',
              'media_type': img.mimeType == 'image/jpg'
                  ? 'image/jpeg'
                  : img.mimeType,
              'data': base64Encode(img.bytes),
            },
          },
      ];
      if (turns.isNotEmpty && turns.last['role'] == m.role) {
        (turns.last['content']! as List).addAll(blocks);
      } else {
        turns.add({'role': m.role, 'content': blocks});
      }
    }
    if (turns.isEmpty || turns.first['role'] != 'user') {
      turns.insert(0, {
        'role': 'user',
        'content': [
          {'type': 'text', 'text': '(start)'},
        ],
      });
    }
    return {
      if (model.isNotEmpty) 'model': model,
      'max_tokens': maxTokens ?? 4096,
      if (system.isNotEmpty) 'system': system.join('\n\n'),
      'messages': turns,
    };
  }

  /// Sends [messages] and returns the assistant's text. With [json] the model
  /// is asked for a JSON object (falls back to plain mode if the provider
  /// rejects `response_format`). [maxTokens] caps the answer length (see
  /// [AiBudget]); null leaves it to the server's limit.
  Future<String> chat(
    List<AiMessage> messages, {
    bool json = false,
    double temperature = 0.4,
    int? maxTokens,
  }) async {
    if (_gateway != null) {
      return _viaServer(
        messages,
        json: json,
        temperature: temperature,
        maxTokens: maxTokens,
      );
    }
    if (!settings.isConfigured) {
      throw const AiException(
        AiErrorKind.notConfigured,
        'AI is not set up. Add an API key in AI settings.',
      );
    }
    try {
      return await _send(
        messages,
        json: json,
        temperature: temperature,
        maxTokens: maxTokens,
      );
    } on _FormatRejected {
      return _send(
        messages,
        json: false,
        temperature: temperature,
        maxTokens: maxTokens,
      );
    }
  }

  Future<String> _send(
    List<AiMessage> messages, {
    required bool json,
    required double temperature,
    int? maxTokens,
  }) async {
    final messagesApi = _messagesApi;
    final body = messagesApi
        ? _messagesBody(messages, settings.model.trim(), maxTokens)
        : <String, Object?>{
            'model': settings.model.trim(),
            'messages': [for (final m in messages) m.toJson()],
            'temperature': temperature,
            if (maxTokens != null) 'max_tokens': maxTokens,
            if (json) 'response_format': {'type': 'json_object'},
          };
    final http.Response res;
    try {
      res = await _http!
          .post(
            _endpoint,
            headers: {
              'Content-Type': 'application/json',
              if (settings.hasKey && messagesApi)
                'x-api-key': settings.apiKey.trim()
              else if (settings.hasKey)
                'Authorization': 'Bearer ${settings.apiKey.trim()}',
            },
            body: jsonEncode(body),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const AiException(
        AiErrorKind.timeout,
        'The AI service took too long to respond. Try again.',
      );
    } on http.ClientException {
      throw const AiException(
        AiErrorKind.network,
        'Could not reach the AI service. Check your connection and the endpoint in AI settings.',
      );
    } on FormatException {
      throw const AiException(
        AiErrorKind.badResponse,
        'The AI endpoint address is not valid. Check AI settings.',
      );
    }

    final status = res.statusCode;
    if (status < 200 || status >= 300) {
      final detail = _errorDetail(res.bodyBytes);
      if (status == 400 &&
          json &&
          detail.toLowerCase().contains('response_format')) {
        throw _FormatRejected();
      }
      throw _mapError(status, detail);
    }

    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      return messagesApi ? _textOfMessages(decoded) : _textOf(decoded);
    } on AiException {
      rethrow;
    } catch (_) {
      throw const AiException(
        AiErrorKind.badResponse,
        'The AI service sent a response the app could not understand.',
      );
    }
  }

  Future<String> _viaServer(
    List<AiMessage> messages, {
    required bool json,
    required double temperature,
    int? maxTokens,
  }) async {
    final Map<String, Object?> decoded;
    try {
      decoded = await _gateway!.postSlow('/api/ai/chat', {
        'messages': [for (final m in messages) m.toJson()],
        'temperature': temperature,
        if (json) 'json': true,
        if (maxTokens != null) 'maxTokens': maxTokens,
      }, timeout: timeout);
    } on ApiException catch (e) {
      throw _mapServerError(e);
    }
    try {
      return _textOf(decoded);
    } on AiException {
      rethrow;
    } catch (_) {
      throw const AiException(
        AiErrorKind.badResponse,
        'The AI service sent a response the app could not understand.',
      );
    }
  }

  static AiException _mapServerError(ApiException e) {
    if (e.network) return AiException(AiErrorKind.network, e.message);
    if (e.isAiBlocked) {
      return const AiException(AiErrorKind.blocked, ErrorCopy.aiBlockedMessage);
    }
    return switch (e.status) {
      401 => const AiException(AiErrorKind.auth, 'Sign in again to use AI.'),
      429 => AiException(AiErrorKind.rateLimit, e.message),
      503 => AiException(AiErrorKind.notConfigured, e.message),
      504 => AiException(AiErrorKind.timeout, e.message),
      final s? when s >= 500 => AiException(AiErrorKind.server, e.message),
      _ => AiException(AiErrorKind.rejected, e.message),
    };
  }

  /// The assistant's text out of a chat-completions response body.
  static String _textOf(Object? decoded) {
    final choices = (decoded as Map)['choices'] as List?;
    if (choices == null || choices.isEmpty) {
      throw const FormatException('no choices');
    }
    final choice = choices.first as Map;
    final content = (choice['message'] as Map?)?['content'];
    final text = switch (content) {
      final String s => s,
      final List parts =>
        parts.map((p) => p is Map ? (p['text'] ?? '') : '').join(),
      _ => '',
    };
    if (text.trim().isEmpty) {
      final reason = choice['finish_reason'];
      throw AiException(
        AiErrorKind.rejected,
        reason == 'content_filter' || reason == 'SAFETY'
            ? 'The AI declined to process this content.'
            : 'The AI returned an empty response. Try again.',
      );
    }
    return text;
  }

  /// The assistant's text out of a Messages response body.
  static String _textOfMessages(Object? decoded) {
    final blocks = (decoded as Map)['content'] as List?;
    if (blocks == null) throw const FormatException('no content');
    final text = blocks
        .whereType<Map>()
        .where((b) => b['type'] == 'text')
        .map((b) => b['text'] ?? '')
        .join();
    if (text.trim().isEmpty) {
      throw const AiException(
        AiErrorKind.rejected,
        'The AI returned an empty response. Try again.',
      );
    }
    return text;
  }

  static String _errorDetail(List<int> bodyBytes) {
    try {
      var decoded = jsonDecode(utf8.decode(bodyBytes));
      if (decoded is List && decoded.isNotEmpty) decoded = decoded.first;
      if (decoded is Map) {
        final err = decoded['error'];
        if (err is Map && err['message'] is String)
          return err['message']! as String;
        if (err is String) return err;
        if (decoded['message'] is String) return decoded['message']! as String;
        if (decoded['detail'] is String) return decoded['detail']! as String;
      }
    } catch (_) {
      // Not JSON.
    }
    return '';
  }

  static AiException _mapError(int status, String detail) {
    final suffix = detail.isEmpty ? '' : ' ($detail)';
    if (status == 401 || status == 403) {
      return AiException(
        AiErrorKind.auth,
        'The AI service rejected the API key. Check it in AI settings.$suffix',
      );
    }
    if (status == 404) {
      return AiException(
        AiErrorKind.badResponse,
        'The AI endpoint or model was not found. Check AI settings.$suffix',
      );
    }
    if (status == 429) {
      return AiException(
        AiErrorKind.rateLimit,
        'Too many requests or the usage quota is used up. Wait a moment and try again.$suffix',
      );
    }
    if (status >= 500) {
      return AiException(
        AiErrorKind.server,
        'The AI service is having problems. Try again shortly.$suffix',
      );
    }
    return AiException(
      AiErrorKind.badResponse,
      'The AI service refused the request (HTTP $status).$suffix',
    );
  }

  void close() => _http?.close();
}

class _FormatRejected implements Exception {}
