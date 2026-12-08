import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Connection details for an OpenAI-compatible chat-completions endpoint
/// (OpenAI, Google Gemini's compatibility endpoint, Groq, OpenRouter, a local
/// Ollama server, …).
@immutable
class AiSettings {
  final String baseUrl;
  final String apiKey;
  final String model;

  const AiSettings({
    required this.baseUrl,
    required this.apiKey,
    required this.model,
  });

  /// Build-time defaults: `--dart-define=AI_API_KEY=… AI_BASE_URL=… AI_MODEL=…`.
  factory AiSettings.fromEnvironment() => const AiSettings(
    baseUrl: String.fromEnvironment(
      'AI_BASE_URL',
      defaultValue: AiPreset.geminiUrl,
    ),
    apiKey: String.fromEnvironment('AI_API_KEY'),
    model: String.fromEnvironment(
      'AI_MODEL',
      defaultValue: AiPreset.geminiModel,
    ),
  );

  bool get hasKey => apiKey.trim().isNotEmpty;

  bool get isLocalServer {
    final host = Uri.tryParse(baseUrl.trim())?.host ?? '';
    return host == 'localhost' ||
        host == '127.0.0.1' ||
        host == '10.0.2.2' ||
        host.startsWith('192.168.');
  }

  /// A key is needed unless the endpoint is a local server.
  bool get isConfigured =>
      baseUrl.trim().isNotEmpty &&
      model.trim().isNotEmpty &&
      (hasKey || isLocalServer);

  AiSettings copyWith({String? baseUrl, String? apiKey, String? model}) =>
      AiSettings(
        baseUrl: baseUrl ?? this.baseUrl,
        apiKey: apiKey ?? this.apiKey,
        model: model ?? this.model,
      );

  @override
  bool operator ==(Object other) =>
      other is AiSettings &&
      other.baseUrl == baseUrl &&
      other.apiKey == apiKey &&
      other.model == model;

  @override
  int get hashCode => Object.hash(baseUrl, apiKey, model);
}

class AiPreset {
  final String label;
  final String baseUrl;
  final String model;
  const AiPreset(this.label, this.baseUrl, this.model);

  static const geminiUrl =
      'https://generativelanguage.googleapis.com/v1beta/openai';
  static const geminiModel = 'gemini-2.5-flash';

  static const gemini = AiPreset('Gemini', geminiUrl, geminiModel);
  static const openai = AiPreset(
    'OpenAI',
    'https://api.openai.com/v1',
    'gpt-4o-mini',
  );
  static const local = AiPreset(
    'Local',
    'http://localhost:11434/v1',
    'llama3.2-vision',
  );

  static const xtroedge = AiPreset(
    'XtroEdge',
    'https://api-code.xtroedge.com/api/v1',
    'pro',
  );

  static const all = [xtroedge, gemini, openai, local];
}

/// Holds the current [AiSettings] and persists them on the device.
class AiSettingsController extends ChangeNotifier {
  AiSettingsController({AiSettings? initial})
    : _value = initial ?? AiSettings.fromEnvironment();

  static const _kUrl = 'ai_base_url';
  static const _kKey = 'ai_api_key';
  static const _kModel = 'ai_model';
  static const _kCustom = 'ai_use_custom';

  AiSettings _value;
  AiSettings get value => _value;

  bool _useCustom = false;

  /// True when the user chose their own provider (Settings › Advanced). Off by
  /// default: signed-in accounts use the app's built-in AI.
  bool get useCustom => _useCustom;

  /// Restores settings saved earlier; build-time values fill any gap.
  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final url = p.getString(_kUrl);
      final key = p.getString(_kKey);
      final model = p.getString(_kModel);
      // Someone who set their own key before this switch existed keeps using it.
      _useCustom = p.getBool(_kCustom) ?? (key != null && key.isNotEmpty);
      _value = _value.copyWith(
        baseUrl: url != null && url.isNotEmpty ? url : null,
        apiKey: key != null && key.isNotEmpty ? key : null,
        model: model != null && model.isNotEmpty ? model : null,
      );
      notifyListeners();
    } catch (_) {
      // Storage unavailable: keep build-time defaults.
    }
  }

  Future<void> update(AiSettings next, {bool? useCustom}) async {
    _value = next;
    if (useCustom != null) _useCustom = useCustom;
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_kCustom, _useCustom);
      await p.setString(_kUrl, next.baseUrl);
      await p.setString(_kKey, next.apiKey);
      await p.setString(_kModel, next.model);
    } catch (_) {
      // Keep working in memory if persistence fails.
    }
  }
}
