import 'package:flutter/cupertino.dart';

import '../services/speech_service.dart';
import '../theme/app_theme.dart';
import 'ios_widgets.dart';

/// The question on its own raised card: topic (and difficulty) pills, a
/// read-aloud button, then the question text. Reading stops when the question
/// changes or the screen goes away.
class QuestionCard extends StatefulWidget {
  final String topic;
  final String? difficulty;
  final String text;

  /// Spoken after the question, e.g. "A. …  B. …".
  final List<String> options;

  const QuestionCard({
    super.key,
    required this.topic,
    required this.text,
    this.difficulty,
    this.options = const [],
  });

  @override
  State<QuestionCard> createState() => _QuestionCardState();
}

class _QuestionCardState extends State<QuestionCard> {
  bool _speaking = false;
  bool _disposed = false;

  @override
  void didUpdateWidget(QuestionCard old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text && _speaking) _stop();
  }

  @override
  void dispose() {
    _disposed = true;
    if (_speaking) SpeechService.instance.stop();
    super.dispose();
  }

  String get _script {
    final b = StringBuffer(widget.text);
    for (var i = 0; i < widget.options.length; i++) {
      b.write('. ${String.fromCharCode(65 + i)}. ${widget.options[i]}');
    }
    return b.toString();
  }

  void _stop() {
    SpeechService.instance.stop();
    if (mounted) setState(() => _speaking = false);
  }

  Future<void> _toggle() async {
    if (_speaking) {
      _stop();
      return;
    }
    setState(() => _speaking = true);
    final ok = await SpeechService.instance.speak(
      _script,
      onDone: () {
        if (!_disposed && mounted) setState(() => _speaking = false);
      },
    );
    if (!ok && mounted) {
      setState(() => _speaking = false);
      AppToast.show(
        context,
        'Read aloud is not available on this device.',
        icon: CupertinoIcons.speaker_slash,
        iconColor: AppColors.warning,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 168),
      padding: const EdgeInsets.all(AppSpacing.standard),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.card),
        boxShadow: AppShadows.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xs,
                    children: [
                      AppPill(widget.topic, tone: AppTone.info),
                      if (widget.difficulty != null)
                        AppPill(widget.difficulty!),
                    ],
                  ),
                ),
              ),
              Semantics(
                button: true,
                toggled: _speaking,
                label: _speaking ? 'Stop reading' : 'Read question aloud',
                excludeSemantics: true,
                child: AppTap(
                  onTap: _toggle,
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Center(
                      child: Icon(
                        _speaking
                            ? CupertinoIcons.speaker_3_fill
                            : CupertinoIcons.speaker_2,
                        size: 22,
                        color: _speaking
                            ? AppColors.primary
                            : AppColors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(widget.text, style: AppTypography.title3),
        ],
      ),
    );
  }
}

/// Pinned navigation for stepping through questions: a round back button, a
/// "2 / 10" counter and a green forward pill, all on one floating bar.
class QuestionNavBar extends StatelessWidget {
  /// Zero-based position.
  final int index;
  final int total;
  final VoidCallback? onPrevious;
  final VoidCallback onNext;
  final String nextLabel;
  final IconData nextIcon;

  const QuestionNavBar({
    super.key,
    required this.index,
    required this.total,
    required this.onPrevious,
    required this.onNext,
    this.nextLabel = 'Next',
    this.nextIcon = CupertinoIcons.arrow_right,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.full),
        boxShadow: AppShadows.float,
      ),
      child: Row(
        children: [
          Semantics(
            button: true,
            enabled: onPrevious != null,
            label: 'Previous question',
            excludeSemantics: true,
            child: AppTap(
              onTap: onPrevious,
              child: Opacity(
                opacity: onPrevious == null ? 0.4 : 1,
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: AppColors.surfaceContainerLow,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    CupertinoIcons.chevron_left,
                    size: 20,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Semantics(
              label: 'Question ${index + 1} of $total',
              excludeSemantics: true,
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '${index + 1}',
                      style: AppTypography.headline,
                    ),
                    TextSpan(
                      text: ' / $total',
                      style: AppTypography.headline.copyWith(
                        fontWeight: FontWeight.w400,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ),
          Semantics(
            button: true,
            label: nextLabel,
            excludeSemantics: true,
            child: AppTap(
              onTap: onNext,
              child: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                decoration: BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: BorderRadius.circular(AppRadius.full),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      nextLabel,
                      style: AppTypography.button.copyWith(
                        color: CupertinoColors.white,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(nextIcon, size: 18, color: CupertinoColors.white),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
