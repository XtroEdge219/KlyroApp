import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import '../api/api_client.dart';
import '../library/scan_camera.dart';
import 'ai_client.dart';
import 'ai_settings.dart';
import 'mcq_generation.dart';
import 'quiz_pipeline.dart';
import 'quiz_source_file.dart';
import 'text_extraction.dart';

/// Opens the system file chooser.
abstract class QuizFilePicker {
  /// Empty list when the user cancels.
  Future<List<PickedQuizFile>> pick({int maxFiles = QuizFileLimits.maxFiles});
}

class PlatformQuizFilePicker implements QuizFilePicker {
  const PlatformQuizFilePicker();

  @override
  Future<List<PickedQuizFile>> pick({
    int maxFiles = QuizFileLimits.maxFiles,
  }) async {
    final picked = await FilePicker.pickFiles(
      dialogTitle: 'Choose a PDF or images',
      type: FileType.custom,
      allowedExtensions: QuizFileLimits.extensions,
    );
    final out = <PickedQuizFile>[];
    for (final f in picked) {
      int? size;
      try {
        size = await f.length();
      } catch (_) {
        size = null;
      }
      out.add(PickedQuizFile(name: f.name, size: size, read: f.readAsBytes));
    }
    return out;
  }
}

/// Everything the quiz feature needs from the outside world, in one place so
/// tests can swap the picker, the AI and the storage.
class QuizServices {
  final AiSettingsController aiSettings;

  /// The signed-in server session. Null in the offline demo.
  final ApiClient? api;
  final QuizFilePicker picker;

  /// Photographs a page for "Add material → Scan".
  final ScanCamera camera;
  final http.Client Function() httpClient;

  /// Replaces the real pipeline (used by tests).
  final QuizPipeline Function()? pipelineOverride;

  /// Whether this account may use a custom model. Server accounts only may when
  /// an admin authorized them; otherwise an old on-device switch is ignored.
  final bool Function() customAllowed;

  QuizServices({
    AiSettingsController? aiSettings,
    this.api,
    this.picker = const PlatformQuizFilePicker(),
    this.camera = const PlatformScanCamera(),
    http.Client Function()? httpClient,
    this.pipelineOverride,
    bool Function()? customAllowed,
  }) : customAllowed = customAllowed ?? _always,
       aiSettings = aiSettings ?? AiSettingsController(),
       httpClient = httpClient ?? http.Client.new;

  /// True when AI goes through the app's own server: signed in, and the user
  /// has not switched to their own model (only possible when [customAllowed]).
  bool get usesBuiltIn =>
      hasAccount && !(aiSettings.useCustom && customAllowed());

  static bool _always() => true;

  /// Signed in to a StudyBuddy server, which provides the built-in AI.
  bool get hasAccount => api != null && api!.hasSession;

  /// Whether AI features can run right now, without asking the user to set
  /// anything up.
  bool get aiReady => pipelineOverride != null || aiAvailable;

  /// A real AI (built-in or the user's own) is set up; ignores test overrides.
  bool get aiAvailable => usesBuiltIn || aiSettings.value.isConfigured;

  /// Builds a pipeline for the current AI. Without a usable AI, PDFs still work
  /// through the offline generator.
  QuizPipeline buildPipeline({bool offline = false}) {
    final override = pipelineOverride;
    if (override != null) return override();
    final client = offline ? null : buildAiClient();
    if (client == null) {
      return QuizPipeline(
        extractor: DocumentTextExtractor(),
        generator: OfflineMcqGenerator(),
      );
    }
    return QuizPipeline(
      extractor: DocumentTextExtractor(ocr: AiVisionOcrEngine(client)),
      generator: AiMcqGenerator(client),
    );
  }

  /// A client for the AI in use, or null when there is none.
  AiClient? buildAiClient() {
    if (usesBuiltIn) return AiClient.builtIn(api!);
    final settings = aiSettings.value;
    if (!settings.isConfigured) return null;
    return AiClient(settings: settings, client: httpClient());
  }

  static final QuizServices _shared = QuizServices();
  static QuizServices get shared => _shared;
}

class QuizServicesScope extends InheritedWidget {
  final QuizServices services;

  const QuizServicesScope({
    super.key,
    required this.services,
    required super.child,
  });

  static QuizServices of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<QuizServicesScope>()
          ?.services ??
      QuizServices.shared;

  static QuizServices read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<QuizServicesScope>()?.services ??
      QuizServices.shared;

  @override
  bool updateShouldNotify(QuizServicesScope oldWidget) =>
      services != oldWidget.services;
}
