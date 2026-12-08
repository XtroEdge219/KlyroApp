import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:studybuddy/core/services/speech_service.dart';
import 'package:studybuddy/core/services/voice_input.dart';
import 'package:studybuddy/core/theme/app_theme.dart';
import 'package:studybuddy/core/widgets/app_loader.dart';
import 'package:studybuddy/core/widgets/glass.dart';
import 'package:studybuddy/core/widgets/ios_widgets.dart';
import 'package:studybuddy/screens/shared/permission_prompts.dart';

/// Languages the student can speak in: recognizer locale → label.
const Map<String, String> kVoiceChatLanguages = {
  'en_US': 'English',
  'ur_PK': 'اردو',
};

final RegExp _arabicScript = RegExp(r'[؀-ۿ]');

TextDirection _directionOf(String text) =>
    _arabicScript.hasMatch(text) ? TextDirection.rtl : TextDirection.ltr;

/// [text] as it should be read aloud: no markdown, LaTeX or bullet symbols,
/// and at most about [max] characters (cut at a sentence) with a pointer to
/// the chat, where the full answer is written.
String speakableText(String text, {int max = 700}) {
  var s = text
      .replaceAllMapped(
        RegExp(r'\\frac\{([^{}]*)\}\{([^{}]*)\}'),
        (m) => '${m[1]} over ${m[2]}',
      )
      .replaceAllMapped(
        RegExp(r'\\sqrt\{([^{}]*)\}'),
        (m) => 'square root of ${m[1]}',
      )
      .replaceAll(RegExp(r'\^\{?2\}?(?![0-9])'), ' squared')
      .replaceAll(RegExp(r'\^\{?3\}?(?![0-9])'), ' cubed')
      .replaceAll('^', ' to the power ')
      .replaceAll(RegExp(r'\\(times|cdot)|×'), ' times ')
      .replaceAll('÷', ' divided by ')
      .replaceAll(RegExp(r'→|⇒|->|=>'), ', so ')
      .replaceAll(RegExp(r'\\[a-zA-Z]+'), ' ')
      .replaceAll(RegExp(r'^\s*(#+|[-*•])\s+', multiLine: true), '')
      .replaceAll(RegExp(r'[*`#$\\{}|]'), ' ');
  // A line break ends a spoken sentence.
  s = s
      .replaceAllMapped(RegExp(r'([^\s.!?:;،۔])[ \t]*\n+'), (m) => '${m[1]}. ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(' .', '.')
      .trim();
  if (s.length <= max) return s;

  final urdu = _arabicScript.hasMatch(s);
  var cut = s.substring(0, max);
  final ends = RegExp(r'[.!?۔](\s|$)').allMatches(cut).toList();
  if (ends.isNotEmpty && ends.last.start > max ~/ 2) {
    cut = cut.substring(0, ends.last.start + 1);
  } else {
    final space = cut.lastIndexOf(' ');
    cut = '${cut.substring(0, space > 0 ? space : cut.length)}…';
  }
  return '$cut ${urdu ? 'باقی جواب چیٹ میں لکھا ہے۔' : 'The rest is written in the chat.'}';
}

enum _Phase { listening, thinking, speaking, idle }

/// Reading speeds offered in the voice settings (flutter_tts scale).
final Map<double, String> _kSpeeds = {0.4: 'Slow', 0.5: 'Normal', 0.6: 'Fast'};

/// Spoken names and compact labels for the language toggle.
const Map<String, String> _kLanguageNames = {
  'en_US': 'English',
  'ur_PK': 'Urdu',
};
const Map<String, String> _kShortLanguages = {'en_US': 'EN', 'ur_PK': 'اردو'};

const List<String> _kUrduSuggestions = [
  'میرے نوٹس کا خلاصہ بتائیں',
  'مجھ سے ایک سوال پوچھیں',
  'کوئی مشکل نکتہ آسان الفاظ میں سمجھائیں',
];

/// One question and its answer in this voice session.
class _Turn {
  final String question;
  String? answer;
  bool failed = false;
  _Turn(this.question);
}

/// Hands-free conversation with the study AI, like a phone call: listen →
/// answer (typed into the chat by [ask]) → read the answer aloud → listen
/// again. [ask] returns the answer text, or null when none came back.
class VoiceChatScreen extends StatefulWidget {
  final Future<String?> Function(String question) ask;
  final String aiName;

  /// Questions offered as one-tap chips before the first turn (English).
  final List<String> suggestions;

  const VoiceChatScreen({
    super.key,
    required this.ask,
    this.aiName = 'StudyBuddy AI',
    this.suggestions = const [
      'Explain this topic simply',
      'Quiz me with one question',
      'Help me summarize my notes',
      'Give me a real-life example',
    ],
  });

  @override
  State<VoiceChatScreen> createState() => _VoiceChatScreenState();
}

class _VoiceChatScreenState extends State<VoiceChatScreen> {
  static const _prefsKey = 'voice_chat_locale_v1';
  static const _handsFreeKey = 'voice_chat_hands_free_v1';
  static const _rateKey = 'voice_chat_rate_v1';

  /// Silence that ends a spoken question; shorter than dictation's.
  static const _pause = Duration(milliseconds: 2200);

  _Phase _phase = _Phase.idle;
  String _localeId = kVoiceChatLanguages.keys.first;
  bool _muted = false;

  /// Reopen the microphone after each answer (off: wait for a tap).
  bool _handsFree = true;
  double _rate = 0.5;
  final double _savedRate = SpeechService.rate;

  /// False once the device failed to speak: answers are only shown.
  bool _canSpeak = true;
  bool _showTranscript = false;
  String _heard = '';
  final List<_Turn> _turns = [];
  String? _note;

  /// Microphone loudness, 0–1, normalised against what this session heard.
  final ValueNotifier<double> _level = ValueNotifier(0);
  double? _levelLow;
  double? _levelHigh;

  /// Bumped to ignore a recognizer session / an answer that is no longer
  /// wanted (interrupted, cancelled, screen closed).
  int _session = 0;
  int _turn = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _session++;
    _turn++;
    VoiceInput.instance.cancel();
    SpeechService.instance.stop();
    SpeechService.rate = _savedRate;
    _level.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_prefsKey);
      if (kVoiceChatLanguages.containsKey(saved)) _localeId = saved!;
      _handsFree = prefs.getBool(_handsFreeKey) ?? true;
      final rate = prefs.getDouble(_rateKey);
      if (_kSpeeds.containsKey(rate)) _rate = rate!;
    } catch (_) {
      // No stored choices: English, hands-free, normal speed.
    }
    SpeechService.rate = _rate;
    _listen();
  }

  Future<void> _save(void Function(SharedPreferences prefs) write) async {
    try {
      write(await SharedPreferences.getInstance());
    } catch (_) {}
  }

  Future<void> _listen() async {
    if (!mounted) return;
    final session = ++_session;
    _level.value = 0;
    _levelLow = _levelHigh = null;
    setState(() {
      _phase = _Phase.listening;
      _heard = '';
      _note = null;
    });
    final result = await VoiceInput.instance.start(
      localeId: _localeId,
      pauseFor: _pause,
      onWords: (words, _) {
        if (mounted && session == _session) setState(() => _heard = words);
      },
      onLevel: (raw) {
        if (mounted && session == _session) _onLevel(raw);
      },
      onDone: () {
        if (mounted && session == _session) _heardAll();
      },
    );
    if (!mounted || session != _session) return;
    switch (result) {
      case VoiceStart.listening:
        break;
      case VoiceStart.denied:
        setState(() => _phase = _Phase.idle);
        await showPermissionBlocked(
          context,
          title: 'Microphone is off',
          reason:
              'StudyBuddy needs the microphone and speech recognition to hear '
              'your questions.',
          afterwards: 'start voice chat again',
        );
        if (mounted) Navigator.of(context).maybePop();
      case VoiceStart.unavailable:
        setState(() {
          _phase = _Phase.idle;
          _note = kIsWeb
              ? 'Voice isn’t supported in this browser. Try Chrome, Edge or Safari, or tap a suggestion.'
              : 'Speech recognition isn’t available on this device. You can still tap a suggestion.';
        });
    }
  }

  /// Platforms report loudness on different scales (dB on Android, 0–1 on
  /// some others), so it is scaled against the quietest and loudest so far.
  void _onLevel(double raw) {
    if (!raw.isFinite) return;
    final low = _levelLow = math.min(_levelLow ?? raw, raw);
    final high = _levelHigh = math.max(_levelHigh ?? raw, raw);
    final target = ((raw - low) / math.max(1.0, high - low)).clamp(0.0, 1.0);
    _level.value += (target - _level.value) * 0.5;
  }

  void _heardAll() {
    _session++;
    _level.value = 0;
    final question = _heard.trim();
    if (question.isEmpty) {
      setState(() {
        _phase = _Phase.idle;
        _note = 'I didn’t catch that. Tap the microphone whenever you’re ready to speak.';
      });
      return;
    }
    _think(question);
  }

  Future<void> _think(String question) async {
    final turn = ++_turn;
    final entry = _Turn(question);
    setState(() {
      _phase = _Phase.thinking;
      _turns.add(entry);
      _heard = '';
      _note = null;
    });
    String? answer;
    try {
      answer = await widget.ask(question);
    } catch (_) {
      answer = null;
    }
    if (!mounted || turn != _turn) return;
    if (answer == null || answer.trim().isEmpty) {
      setState(() {
        entry.failed = true;
        _phase = _Phase.idle;
        _note = 'No answer came back. Tap the microphone to ask again.';
      });
      return;
    }
    setState(() => entry.answer = answer!.trim());
    _speak(answer, turn);
  }

  /// A suggestion chip: asks [question] as if it had been spoken.
  Future<void> _askTyped(String question) async {
    if (_phase == _Phase.thinking || _phase == _Phase.speaking) return;
    if (_phase == _Phase.listening) {
      _session++;
      await VoiceInput.instance.cancel();
    }
    if (mounted) _think(question);
  }

  Future<void> _speak(String answer, int turn) async {
    if (_muted || !_canSpeak) return _readYourself();
    setState(() => _phase = _Phase.speaking);
    final ok = await SpeechService.instance.speak(
      speakableText(answer),
      onDone: () {
        if (!mounted || turn != _turn || _phase != _Phase.speaking) return;
        if (_handsFree) {
          _listen();
        } else {
          setState(() {
            _phase = _Phase.idle;
            _note = 'Tap the microphone for your next question.';
          });
        }
      },
    );
    if (!mounted || turn != _turn || ok) return;
    _canSpeak = false;
    _readYourself();
  }

  /// Silent answer: give the student time to read before the mic reopens.
  void _readYourself() {
    setState(() {
      _phase = _Phase.idle;
      _note = _canSpeak
          ? 'Read aloud is off. Tap the microphone for your next question.'
          : 'This device can’t read answers aloud. Tap the microphone for your next question.';
    });
  }

  /// Reads the latest answer again.
  Future<void> _replay() async {
    final answer = _turns.isEmpty ? null : _turns.last.answer;
    if (answer == null || _phase == _Phase.thinking) return;
    if (_phase == _Phase.listening) {
      _session++;
      await VoiceInput.instance.cancel();
    }
    if (mounted) _speak(answer, ++_turn);
  }

  void _onMain() {
    switch (_phase) {
      case _Phase.listening:
        // Keeps what was heard; onDone sends it.
        VoiceInput.instance.stop();
      case _Phase.speaking:
        _turn++;
        SpeechService.instance.stop();
        _listen();
      case _Phase.thinking:
        break;
      case _Phase.idle:
        _listen();
    }
  }

  void _toggleMute() {
    setState(() => _muted = !_muted);
    if (_muted && _phase == _Phase.speaking) {
      _turn++;
      SpeechService.instance.stop();
      _readYourself();
    }
  }

  Future<void> _setLanguage(String localeId) async {
    if (localeId == _localeId) return;
    setState(() => _localeId = localeId);
    if (_phase == _Phase.listening) {
      _session++;
      await VoiceInput.instance.cancel();
      _listen();
    }
    _save((p) => p.setString(_prefsKey, localeId));
  }

  Future<void> _openSettings() {
    return showAppSheet<void>(
      context,
      title: 'Voice settings',
      builder: (_) => StatefulBuilder(
        builder: (context, setSheet) => SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.standard),
          child: Column(
            children: [
              AppSection(
                header: 'Conversation',
                children: [
                  AppSwitchRow(
                    icon: CupertinoIcons.speaker_2_fill,
                    title: 'Read answers aloud',
                    subtitle: _canSpeak
                        ? 'Answers are always written in the chat too'
                        : 'This device can’t read answers aloud',
                    value: _canSpeak && !_muted,
                    onChanged: (_) {
                      if (!_canSpeak) return;
                      _toggleMute();
                      setSheet(() {});
                    },
                  ),
                  AppSwitchRow(
                    icon: CupertinoIcons.arrow_2_circlepath,
                    title: 'Keep listening',
                    subtitle: 'Open the microphone again after each answer',
                    value: _handsFree,
                    onChanged: (v) {
                      setState(() => _handsFree = v);
                      setSheet(() {});
                      _save((p) => p.setBool(_handsFreeKey, v));
                    },
                  ),
                ],
              ),
              AppSection(
                header: 'Reading speed',
                margin: EdgeInsets.zero,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: AppSegmented<double>(
                      options: _kSpeeds,
                      value: _rate,
                      onChanged: (v) {
                        setState(() => _rate = v);
                        setSheet(() {});
                        SpeechService.rate = v;
                        _save((p) => p.setDouble(_rateKey, v));
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ───────── Build ─────────

  (String, String) get _status => switch (_phase) {
    _Phase.listening => (
      'Listening…',
      'Ask your question, then pause. Tap the button when you’re done.',
    ),
    _Phase.thinking => (
      'Thinking…',
      '${widget.aiName} is working it out. The full answer goes into the chat.',
    ),
    _Phase.speaking => (
      'Speaking…',
      'Tap the button to interrupt and ask something else.',
    ),
    _Phase.idle => (
      'Paused',
      _note ?? 'Tap the microphone whenever you’re ready to speak.',
    ),
  };

  String get _shortStatus => switch (_phase) {
    _Phase.listening => 'Listening',
    _Phase.thinking => 'Thinking',
    _Phase.speaking => 'Speaking',
    _Phase.idle => 'Paused',
  };

  bool get _urdu => _localeId == 'ur_PK';

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.standard,
            AppSpacing.sm,
            AppSpacing.standard,
            AppSpacing.md,
          ),
          child: Column(
            children: [
              _header(),
              Expanded(child: LayoutBuilder(builder: (_, box) => _body(box))),
              const SizedBox(height: AppSpacing.md),
              _controls(),
              const SizedBox(height: AppSpacing.sm),
              _footer(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return LayoutBuilder(
      builder: (_, box) {
        final roomy = box.maxWidth >= 420;
        return Row(
          children: [
            const GlassBackButton(label: 'Back to chat'),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Voice chat',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.headline.copyWith(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: '${widget.aiName}  •  '),
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: _StatusDot(active: _phase != _Phase.idle),
                        ),
                        TextSpan(text: ' $_shortStatus'),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.caption.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            _LanguageToggle(
              value: _localeId,
              roomy: roomy,
              onChanged: _setLanguage,
            ),
            const SizedBox(width: AppSpacing.xs),
            GlassBackButton(
              icon: CupertinoIcons.gear_alt,
              label: 'Voice settings',
              color: AppColors.textPrimary,
              onPressed: _openSettings,
            ),
          ],
        );
      },
    );
  }

  Widget _body(BoxConstraints box) {
    final (title, message) = _status;
    final open = _showTranscript;
    final orbSize = open
        ? 112.0
        : math
              .min(box.maxWidth * 0.72, box.maxHeight * 0.4)
              .clamp(140.0, 300.0);
    final heard = _phase == _Phase.listening && _heard.isNotEmpty;
    final asking = _phase == _Phase.thinking && _turns.isNotEmpty
        ? _turns.last.question
        : null;

    final top = <Widget>[
      _VoiceOrb(phase: _phase, level: _level, size: orbSize),
      SizedBox(height: open ? AppSpacing.md : AppSpacing.lg),
      Semantics(
        liveRegion: true,
        child: Text(
          title,
          style: AppTypography.title1.copyWith(
            fontWeight: FontWeight.w700,
            color: _phase == _Phase.idle
                ? AppColors.textPrimary
                : AppColors.primaryDark,
          ),
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: heard
            // Live caption of what the recognizer hears.
            ? Text(
                _heard,
                textAlign: TextAlign.center,
                textDirection: _directionOf(_heard),
                maxLines: open ? 2 : 4,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.title3.copyWith(
                  fontWeight: FontWeight.w500,
                  height: 1.35,
                ),
              )
            : Text(
                asking == null ? message : '“$asking”',
                textAlign: TextAlign.center,
                maxLines: open ? 2 : 4,
                overflow: TextOverflow.ellipsis,
                textDirection: asking == null ? null : _directionOf(asking),
                style: AppTypography.bodySecondary.copyWith(
                  color: AppColors.textSecondary,
                  height: 1.45,
                ),
              ),
      ),
      const SizedBox(height: AppSpacing.standard),
      _TranscriptButton(
        open: open,
        count: _turns.length,
        onPressed: () => setState(() => _showTranscript = !open),
      ),
    ];

    if (open) {
      return Column(
        children: [
          const SizedBox(height: AppSpacing.sm),
          ...top,
          const SizedBox(height: AppSpacing.md),
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: _transcript(),
            ),
          ),
        ],
      );
    }

    final last = _turns.isEmpty ? null : _turns.last;
    final Widget? extra =
        last?.answer != null &&
            (_phase == _Phase.speaking || _phase == _Phase.idle)
        ? _AnswerCaption(
            aiName: widget.aiName,
            answer: last!.answer!,
            onReplay: _canSpeak && !_muted && _phase != _Phase.speaking
                ? _replay
                : null,
          )
        : _turns.isEmpty &&
              (_phase == _Phase.idle || _phase == _Phase.listening)
        ? _suggestions()
        : null;

    return SingleChildScrollView(
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: box.maxHeight),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(height: AppSpacing.standard),
            ...top,
            if (extra != null) ...[
              const SizedBox(height: AppSpacing.xl),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: extra,
              ),
            ],
            const SizedBox(height: AppSpacing.standard),
          ],
        ),
      ),
    );
  }

  Widget _suggestions() {
    final items = _urdu ? _kUrduSuggestions : widget.suggestions.take(4);
    return Column(
      children: [
        Text(
          _urdu ? 'مثال کے طور پر کہیں:' : 'Try saying something like:',
          style: AppTypography.bodySecondary.copyWith(
            color: AppColors.textSecondary,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final s in items)
              _SuggestionChip(label: s, onTap: () => _askTyped(s)),
          ],
        ),
      ],
    );
  }

  Widget _transcript() {
    return GlassSurface(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.sm,
      ),
      child: _turns.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.standard),
                child: Text(
                  'Your conversation shows up here as you talk.',
                  textAlign: TextAlign.center,
                  style: AppTypography.bodySecondary.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    reverse: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final t in _turns) ...[
                          _Bubble(text: t.question, mine: true, label: 'You'),
                          const SizedBox(height: AppSpacing.sm),
                          _Bubble(
                            text:
                                t.answer ??
                                (t.failed
                                    ? 'No answer came back.'
                                    : 'Working on it…'),
                            mine: false,
                            label: widget.aiName,
                            pending: t.answer == null,
                          ),
                          const SizedBox(height: AppSpacing.md),
                        ],
                      ],
                    ),
                  ),
                ),
                const _SavedNote(),
              ],
            ),
    );
  }

  Widget _controls() {
    final (icon, label, caption) = switch (_phase) {
      _Phase.listening => (
        CupertinoIcons.arrow_up,
        'Send what I said',
        'Tap when done',
      ),
      _Phase.speaking => (
        CupertinoIcons.hand_raised_fill,
        'Interrupt',
        'Tap to interrupt',
      ),
      _Phase.thinking => (CupertinoIcons.ellipsis, 'Thinking', 'Working…'),
      _Phase.idle => (CupertinoIcons.mic_fill, 'Start talking', 'Tap to talk'),
    };
    final silent = _muted || !_canSpeak;
    return GlassSurface(
      radius: AppRadius.sheet,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.sm,
        AppSpacing.standard,
        AppSpacing.sm,
        AppSpacing.md,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _RoundButton(
              icon: silent
                  ? CupertinoIcons.speaker_slash_fill
                  : CupertinoIcons.speaker_2_fill,
              label: _muted ? 'Turn read aloud on' : 'Mute read aloud',
              caption: !_canSpeak
                  ? 'No audio'
                  : _muted
                  ? 'Muted'
                  : 'Read aloud',
              onPressed: _canSpeak ? _toggleMute : null,
            ),
          ),
          _MainButton(
            icon: icon,
            label: label,
            caption: caption,
            busy: _phase == _Phase.thinking,
            listening: _phase == _Phase.listening,
            level: _level,
            onPressed: _onMain,
          ),
          Expanded(
            child: _RoundButton(
              icon: CupertinoIcons.xmark,
              label: 'End voice chat',
              caption: 'End chat',
              danger: true,
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _footer() {
    final audio = !_canSpeak
        ? 'Audio unavailable'
        : _muted
        ? 'Audio muted'
        : 'Audio active';
    return Text(
      'Voice mode: ${_handsFree ? 'Hands-free' : 'Tap to speak'}  •  $audio',
      textAlign: TextAlign.center,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTypography.caption.copyWith(color: AppColors.textMuted),
    );
  }
}

// ───────── Pieces ─────────

class _StatusDot extends StatelessWidget {
  final bool active;
  const _StatusDot({required this.active});

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: 7,
      height: 7,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: active ? AppColors.primary : AppColors.textMuted,
        boxShadow: active
            ? [
                BoxShadow(
                  color: AppColors.primary.withValues(alpha: 0.45),
                  blurRadius: 6,
                ),
              ]
            : null,
      ),
    );
  }
}

/// English / Urdu capsule; the chosen language is filled with the brand green.
class _LanguageToggle extends StatelessWidget {
  final String value;
  final bool roomy;
  final ValueChanged<String> onChanged;

  const _LanguageToggle({
    required this.value,
    required this.roomy,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Language you speak',
      container: true,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: AppColors.glassStrong,
          borderRadius: BorderRadius.circular(AppRadius.full),
          border: Border.all(color: AppColors.glassBorder),
          boxShadow: [
            BoxShadow(
              color: AppColors.glassShadow,
              offset: const Offset(0, 3),
              blurRadius: 10,
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final id in kVoiceChatLanguages.keys)
              _segment(
                id,
                roomy ? kVoiceChatLanguages[id]! : _kShortLanguages[id]!,
              ),
          ],
        ),
      ),
    );
  }

  Widget _segment(String id, String text) {
    final selected = id == value;
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: _kLanguageNames[id],
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(id),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          constraints: const BoxConstraints(minWidth: 44, minHeight: 30),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? AppColors.primary : null,
            borderRadius: BorderRadius.circular(AppRadius.full),
          ),
          child: Text(
            text,
            style: AppTypography.bodySecondary.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: selected ? CupertinoColors.white : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _TranscriptButton extends StatelessWidget {
  final bool open;
  final int count;
  final VoidCallback onPressed;

  const _TranscriptButton({
    required this.open,
    required this.count,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final text = open ? 'Hide transcript' : 'Show transcript';
    return Semantics(
      button: true,
      label: count == 0 ? text : '$text, $count questions',
      excludeSemantics: true,
      child: AppTap(
        onTap: onPressed,
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.standard),
          decoration: BoxDecoration(
            color: AppColors.glass,
            borderRadius: BorderRadius.circular(AppRadius.full),
            border: Border.all(color: AppColors.inkMedium),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                open
                    ? CupertinoIcons.chevron_up
                    : CupertinoIcons.chat_bubble_text,
                size: 16,
                color: AppColors.textPrimary,
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                text,
                style: AppTypography.bodySecondary.copyWith(
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: AppSpacing.sm),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primaryLight,
                    borderRadius: BorderRadius.circular(AppRadius.full),
                  ),
                  child: Text(
                    '$count',
                    style: AppTypography.caption.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryDark,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SuggestionChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _SuggestionChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Ask: $label',
      excludeSemantics: true,
      child: AppTap(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: AppSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: AppColors.glass,
            borderRadius: BorderRadius.circular(AppRadius.full),
            border: Border.all(
              color: AppColors.primary.withValues(alpha: 0.45),
            ),
          ),
          child: Text(
            label,
            textDirection: _directionOf(label),
            style: AppTypography.bodySecondary.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: AppColors.primaryDark,
            ),
          ),
        ),
      ),
    );
  }
}

/// The latest answer as a caption under the orb, while the transcript is shut.
class _AnswerCaption extends StatelessWidget {
  final String aiName;
  final String answer;
  final VoidCallback? onReplay;

  const _AnswerCaption({
    required this.aiName,
    required this.answer,
    this.onReplay,
  });

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.standard,
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                CupertinoIcons.sparkles,
                size: 14,
                color: AppColors.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  aiName.toUpperCase(),
                  style: AppTypography.footnote.copyWith(
                    color: AppColors.textMuted,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              if (onReplay != null)
                Semantics(
                  button: true,
                  label: 'Read the answer again',
                  excludeSemantics: true,
                  child: CupertinoButton(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                    ),
                    minimumSize: const Size(44, 32),
                    onPressed: onReplay,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          CupertinoIcons.arrow_counterclockwise,
                          size: 14,
                          color: AppColors.primaryDark,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Play again',
                          style: AppTypography.caption.copyWith(
                            fontWeight: FontWeight.w600,
                            color: AppColors.primaryDark,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.sm),
            child: Text(
              answer,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              textDirection: _directionOf(answer),
              style: AppTypography.body.copyWith(height: 1.5),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          const _SavedNote(),
        ],
      ),
    );
  }
}

class _SavedNote extends StatelessWidget {
  const _SavedNote();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(CupertinoIcons.text_bubble, size: 14, color: AppColors.textMuted),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            'Saved in your chat',
            style: AppTypography.caption.copyWith(color: AppColors.textMuted),
          ),
        ),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  final String text;
  final String label;
  final bool mine;
  final bool pending;

  const _Bubble({
    required this.text,
    required this.label,
    required this.mine,
    this.pending = false,
  });

  @override
  Widget build(BuildContext context) {
    const r = Radius.circular(18);
    const tail = Radius.circular(6);
    return Column(
      crossAxisAlignment: mine
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            label,
            style: AppTypography.footnote.copyWith(
              color: AppColors.textMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(height: 4),
        FractionallySizedBox(
          widthFactor: 0.86,
          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
          child: Align(
            alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: 10,
              ),
              decoration: BoxDecoration(
                color: mine
                    ? AppColors.primary.withValues(alpha: 0.12)
                    : AppColors.glassStrong,
                border: Border.all(
                  color: mine
                      ? AppColors.primary.withValues(alpha: 0.22)
                      : AppColors.glassBorder,
                ),
                borderRadius: BorderRadius.only(
                  topLeft: r,
                  topRight: r,
                  bottomLeft: mine ? r : tail,
                  bottomRight: mine ? tail : r,
                ),
              ),
              child: Text(
                text,
                textDirection: _directionOf(text),
                style: AppTypography.body.copyWith(
                  height: 1.45,
                  color: pending
                      ? AppColors.textSecondary
                      : AppColors.textPrimary,
                  fontStyle: pending ? FontStyle.italic : null,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final String caption;
  final bool danger;
  final VoidCallback? onPressed;

  const _RoundButton({
    required this.icon,
    required this.label,
    required this.caption,
    this.danger = false,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final iconColor = !enabled
        ? AppColors.textMuted
        : danger
        ? AppColors.errorText
        : AppColors.textPrimary;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(72, 72),
            onPressed: onPressed,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: danger ? AppColors.errorBg : AppColors.glassStrong,
                border: Border.all(
                  color: danger
                      ? AppColors.errorText.withValues(alpha: 0.18)
                      : AppColors.inkMedium,
                ),
              ),
              child: Icon(icon, size: 22, color: iconColor),
            ),
          ),
          Text(
            caption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.caption.copyWith(
              color: AppColors.textSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

/// The big green talk button inside a soft halo that swells with the voice.
class _MainButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final String caption;
  final bool busy;
  final bool listening;
  final ValueListenable<double> level;
  final VoidCallback onPressed;

  const _MainButton({
    required this.icon,
    required this.label,
    required this.caption,
    required this.busy,
    required this.listening,
    required this.level,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final button = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      width: 68,
      height: 68,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: busy
            ? null
            : const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppColors.accentGreen, AppColors.primary],
              ),
        color: busy ? AppColors.surfaceContainer : null,
        boxShadow: busy ? null : AppShadows.primaryGlow,
      ),
      child: Center(
        child: busy
            ? const AppSpinner(size: 26)
            : Icon(icon, size: 28, color: CupertinoColors.white),
      ),
    );
    return Semantics(
      button: true,
      enabled: !busy,
      label: label,
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(88, 72),
            onPressed: busy ? null : onPressed,
            child: SizedBox(
              width: 88,
              height: 72,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  ValueListenableBuilder<double>(
                    valueListenable: level,
                    builder: (_, v, _) => AnimatedScale(
                      duration: const Duration(milliseconds: 120),
                      scale: listening && !still ? 1 + 0.16 * v : 1,
                      child: Container(
                        width: 84,
                        height: 84,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppColors.primary.withValues(
                            alpha: busy ? 0.06 : 0.14,
                          ),
                          border: Border.all(
                            color: AppColors.primary.withValues(alpha: 0.22),
                          ),
                        ),
                      ),
                    ),
                  ),
                  button,
                ],
              ),
            ),
          ),
          Text(
            caption,
            maxLines: 1,
            style: AppTypography.caption.copyWith(
              color: AppColors.primaryDark,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

// ───────── Orb ─────────

/// Time and energy shared by the orb's ticker and its painter.
class _OrbMotion extends ChangeNotifier {
  double time = 0;
  double energy = 0.12;
  void tick() => notifyListeners();
}

/// Glassy mint orb: three soft, wavy layers that drift slowly while paused,
/// swell with the student's voice while listening, spin while thinking and
/// pulse while speaking. Still with reduced motion.
class _VoiceOrb extends StatefulWidget {
  final _Phase phase;
  final ValueListenable<double> level;
  final double size;

  const _VoiceOrb({
    required this.phase,
    required this.level,
    required this.size,
  });

  @override
  State<_VoiceOrb> createState() => _VoiceOrbState();
}

class _VoiceOrbState extends State<_VoiceOrb>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _OrbMotion _motion = _OrbMotion();
  Duration _last = Duration.zero;
  double _speed = 0.35;

  bool get _reduced => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  double get _targetSpeed => switch (widget.phase) {
    _Phase.idle => 0.35,
    _Phase.listening => 1.0,
    _Phase.thinking => 1.6,
    _Phase.speaking => 1.25,
  };

  double get _targetEnergy {
    final t = _motion.time;
    return switch (widget.phase) {
      _Phase.idle => 0.12,
      _Phase.listening => 0.3 + 0.7 * widget.level.value,
      _Phase.thinking => 0.4,
      // A syllable-like flutter while the answer is read aloud.
      _Phase.speaking =>
        0.55 + 0.35 * (0.5 + 0.5 * math.sin(t * 7.3) * math.sin(t * 3.1)),
    };
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduced) {
      if (_ticker.isActive) _ticker.stop();
      _motion
        ..energy = _targetEnergy
        ..tick();
    } else if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  @override
  void didUpdateWidget(_VoiceOrb old) {
    super.didUpdateWidget(old);
    if (_reduced && old.phase != widget.phase) {
      _motion
        ..energy = _targetEnergy
        ..tick();
    }
  }

  void _tick(Duration elapsed) {
    final dt = ((elapsed - _last).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _last = elapsed;
    final k = 1 - math.exp(-dt * 6);
    _speed += (_targetSpeed - _speed) * k;
    _motion.time += dt * _speed;
    _motion.energy += (_targetEnergy - _motion.energy) * k;
    _motion.tick();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppColors.dark;
    final core = widget.size * 0.4;
    final icon = switch (widget.phase) {
      _Phase.speaking => CupertinoIcons.speaker_2_fill,
      _Phase.thinking => CupertinoIcons.sparkles,
      _ => CupertinoIcons.waveform,
    };
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: widget.size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: CustomPaint(painter: _OrbPainter(_motion, dark: dark)),
              ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                width: core,
                height: core,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: dark
                        ? const [Color(0x47FFFFFF), Color(0x14FFFFFF)]
                        : const [Color(0xD9FFFFFF), Color(0x66FFFFFF)],
                  ),
                  border: Border.all(
                    color: dark
                        ? const Color(0x4DFFFFFF)
                        : const Color(0xE6FFFFFF),
                    width: 1.2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.glassShadow,
                      offset: const Offset(0, 6),
                      blurRadius: 18,
                    ),
                  ],
                ),
                child: Icon(
                  icon,
                  size: core * 0.36,
                  color: widget.phase == _Phase.idle
                      ? AppColors.primaryDark.withValues(alpha: 0.75)
                      : AppColors.primaryDark,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OrbPainter extends CustomPainter {
  final _OrbMotion motion;
  final bool dark;

  _OrbPainter(this.motion, {required this.dark}) : super(repaint: motion);

  static const _mint = Color(0xFF6EE7B7);
  static const _layers = [
    (color: Color(0xFF7DD3FC), lobes: 3, speed: 0.8, shift: 0.0, scale: 1.0),
    (color: Color(0xFF5EEAD4), lobes: 4, speed: -1.1, shift: 2.1, scale: 0.92),
    (color: _mint, lobes: 5, speed: 1.4, shift: 4.2, scale: 0.84),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final half = size.shortestSide / 2;
    final t = motion.time;
    final e = motion.energy;

    // Soft halo the layers float in.
    final glow = Rect.fromCircle(center: c, radius: half);
    canvas.drawCircle(
      c,
      half,
      Paint()
        ..shader = RadialGradient(
          colors: [
            _mint.withValues(alpha: dark ? 0.26 : 0.4),
            _mint.withValues(alpha: 0),
          ],
        ).createShader(glow),
    );

    final base = half * 0.78 * (1 + 0.012 * math.sin(t * 1.3) + 0.06 * e);
    final amp = 0.03 + 0.09 * e;
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = Color(dark ? 0x2EFFFFFF : 0x80FFFFFF);
    for (final l in _layers) {
      const steps = 120;
      final path = Path();
      for (var i = 0; i <= steps; i++) {
        final th = i / steps * 2 * math.pi;
        final wave =
            0.6 * math.sin(l.lobes * th + t * l.speed + l.shift) +
            0.4 *
                math.sin(
                  (l.lobes + 2) * th - t * l.speed * 1.3 + l.shift * 1.7,
                );
        final r = base * l.scale * (1 + amp * wave);
        final x = c.dx + math.cos(th) * r;
        final y = c.dy + math.sin(th) * r;
        i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      path.close();
      final bounds = Rect.fromCircle(center: c, radius: base * l.scale * 1.15);
      canvas.drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              l.color.withValues(alpha: dark ? 0.62 : 0.78),
              l.color.withValues(alpha: dark ? 0.24 : 0.38),
            ],
          ).createShader(bounds),
      );
      canvas.drawPath(path, rim);
    }
  }

  @override
  bool shouldRepaint(_OrbPainter old) =>
      old.motion != motion || old.dark != dark;
}
