import 'package:flutter/cupertino.dart';

import '../../../core/services/quiz/ai_client.dart';
import '../../../core/services/quiz/ai_settings.dart';
import '../../../core/services/quiz/quiz_services.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ios_widgets.dart';

/// Lets the user point AI features at their own provider. Signed-in accounts use
/// the app's built-in AI unless they switch this on.
Future<void> showAiSettingsSheet(BuildContext context) {
  final state = AppScope.read(context);
  if (state.signedIn && !state.canUseCustomAi) {
    AppToast.show(context, 'Custom AI is restricted to authorized administrators.');
    return Future.value();
  }
  final services = QuizServicesScope.read(context);
  return showAppSheet<void>(
    context,
    title: 'Custom AI model',
    builder: (_) => _AiSettingsForm(services: services),
  );
}

/// Settings › Advanced row that opens [showAiSettingsSheet].
class CustomAiRow extends StatelessWidget {
  const CustomAiRow({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.signedIn && !state.canUseCustomAi) {
      return const SizedBox.shrink();
    }

    final services = QuizServicesScope.of(context);
    return ListenableBuilder(
      listenable: services.aiSettings,
      builder: (context, _) => AppRow(
        icon: CupertinoIcons.slider_horizontal_3,
        title: 'Custom AI model',
        subtitle: 'Use your own API key or a local model',
        value: services.usesBuiltIn
            ? 'Off'
            : services.aiReady
            ? 'On'
            : 'Not set',
        chevron: true,
        onTap: () => showAiSettingsSheet(context),
      ),
    );
  }
}

class _AiSettingsForm extends StatefulWidget {
  final QuizServices services;
  const _AiSettingsForm({required this.services});

  @override
  State<_AiSettingsForm> createState() => _AiSettingsFormState();
}

class _AiSettingsFormState extends State<_AiSettingsForm> {
  late final TextEditingController _url;
  late final TextEditingController _key;
  late final TextEditingController _model;
  late bool _custom = widget.services.aiSettings.useCustom;
  bool _testing = false;
  String? _result;
  bool _resultOk = false;

  @override
  void initState() {
    super.initState();
    final s = widget.services.aiSettings.value;
    _url = TextEditingController(text: s.baseUrl);
    _key = TextEditingController(text: s.apiKey);
    _model = TextEditingController(text: s.model);
  }

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    _model.dispose();
    super.dispose();
  }

  AiSettings get _draft => AiSettings(
    baseUrl: _url.text.trim(),
    apiKey: _key.text.trim(),
    model: _model.text.trim(),
  );

  void _preset(AiPreset p) {
    setState(() {
      _url.text = p.baseUrl;
      _model.text = p.model;
      _result = null;
    });
  }

  /// With an account the built-in AI is the default, so the fields only matter
  /// once the user turns their own model on. Offline there is nothing else.
  bool get _showFields => _custom || !widget.services.hasAccount;

  Future<void> _save() async {
    if (_showFields && widget.services.hasAccount && !_draft.isConfigured) {
      setState(() {
        _resultOk = false;
        _result = 'Fill in the address, model and key, or switch this off to use the built-in AI.';
      });
      return;
    }
    await widget.services.aiSettings.update(_draft, useCustom: _custom);
    if (!mounted) return;
    Navigator.of(context).pop();
    AppToast.show(context, 'AI settings saved');
  }

  Future<void> _test() async {
    final draft = _draft;
    if (!draft.isConfigured) {
      setState(() {
        _resultOk = false;
        _result = draft.baseUrl.isEmpty || draft.model.isEmpty
            ? 'Fill in the server address and model first.'
            : 'Add an API key to test this connection.';
      });
      return;
    }
    setState(() {
      _testing = true;
      _result = null;
    });
    final client = AiClient(
      settings: draft,
      client: widget.services.httpClient(),
      timeout: const Duration(seconds: 25),
    );
    try {
      await client.chat(const [
        AiMessage.user('Reply with the single word OK.'),
      ]);
      if (!mounted) return;
      setState(() {
        _resultOk = true;
        _result = 'Connected. The model answered.';
      });
    } on AiException catch (e) {
      if (!mounted) return;
      setState(() {
        _resultOk = false;
        _result = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _resultOk = false;
        _result = 'Could not reach the server.';
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        AppSpacing.md,
        AppSpacing.standard,
        AppSpacing.xl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.services.hasAccount) ...[
            Text(
              'StudyBuddy\'s built-in AI is used by default, so scanning and '
              'quizzes work without any setup. Turn this on only if you want '
              'to use your own provider or a local model.',
              style: AppTypography.bodySecondary,
            ),
            const SizedBox(height: AppSpacing.md),
            AppSection(
              margin: EdgeInsets.zero,
              children: [
                AppSwitchRow(
                  icon: CupertinoIcons.slider_horizontal_3,
                  title: 'Use my own AI model',
                  value: _custom,
                  onChanged: (v) => setState(() {
                    _custom = v;
                    _result = null;
                  }),
                ),
              ],
            ),
          ] else
            Text(
              'Quiz generation works with any OpenAI-compatible service. '
              'Images are read with the model\'s vision support.',
              style: AppTypography.bodySecondary,
            ),
          if (_showFields) ..._fields(),
          const SizedBox(height: AppSpacing.xl),
          if (_showFields)
            AppButton(
              label: 'Test connection',
              icon: CupertinoIcons.antenna_radiowaves_left_right,
              style: AppButtonStyle.outline,
              loading: _testing,
              onPressed: _testing ? null : _test,
            ),
          if (_showFields) const SizedBox(height: AppSpacing.md),
          AppButton(label: 'Save', onPressed: _testing ? null : _save),
        ],
      ),
    );
  }

  List<Widget> _fields() {
    return [
      const SizedBox(height: AppSpacing.md),
      Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [
          for (final p in AiPreset.all)
            AppChip(
              label: p.label,
              selected: _url.text.trim() == p.baseUrl,
              onTap: () => _preset(p),
            ),
        ],
      ),
      const SizedBox(height: AppSpacing.standard),
      AppTextField(
        label: 'Server address',
        placeholder: 'https://…/v1',
        controller: _url,
        keyboardType: TextInputType.url,
        onChanged: (_) => setState(() => _result = null),
      ),
      const SizedBox(height: AppSpacing.md),
      AppTextField(
        label: 'API key',
        placeholder: 'Paste your key',
        controller: _key,
        obscure: true,
        helperText:
            'Stored on this device only. Not needed for a local server.',
        onChanged: (_) => setState(() => _result = null),
      ),
      const SizedBox(height: AppSpacing.md),
      AppTextField(
        label: 'Model',
        placeholder: 'gemini-2.5-flash',
        controller: _model,
        onChanged: (_) => setState(() => _result = null),
      ),
      if (_result != null) ...[
        const SizedBox(height: AppSpacing.md),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              _resultOk
                  ? CupertinoIcons.checkmark_circle_fill
                  : CupertinoIcons.exclamationmark_circle_fill,
              size: 18,
              color: _resultOk ? AppColors.primary : AppColors.error,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                _result!,
                style: AppTypography.bodySecondary.copyWith(
                  color: _resultOk
                      ? AppColors.primaryDark
                      : AppColors.errorText,
                ),
              ),
            ),
          ],
        ),
      ],
    ];
  }
}
