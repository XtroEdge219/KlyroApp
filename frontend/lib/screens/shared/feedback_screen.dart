import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/services/api/api_client.dart';
import '../../core/services/error_reporter.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/ios_widgets.dart';

// "Send feedback": a short message to the StudyBuddy team, from the student
// Profile and the teacher Settings. Server accounts only (it needs a sign-in).

/// What a feedback message is about; [id] is the value the API expects.
enum FeedbackCategory {
  bug('bug', 'Bug'),
  idea('idea', 'Idea'),
  question('question', 'Question'),
  other('other', 'Other');

  const FeedbackCategory(this.id, this.label);
  final String id;
  final String label;
}

/// Copy for the feedback flow, kept together.
abstract final class FeedbackCopy {
  static const minChars = 5;
  static const maxChars = 2000;
  static const helper = "We read every message. Don't include passwords.";
  static const thanks = 'Thanks — your feedback reached the StudyBuddy team.';
  static const signInNeeded =
      'Sign in to a StudyBuddy account to send feedback.';
}

/// "Help" group for the profile / settings lists: hidden without a server
/// account, like the other rows that need one.
class FeedbackSection extends StatelessWidget {
  const FeedbackSection({super.key});

  @override
  Widget build(BuildContext context) {
    if (!AppScope.of(context).isRemote) return const SizedBox.shrink();
    return const AppSection(header: 'Help', children: [SendFeedbackRow()]);
  }
}

class SendFeedbackRow extends StatelessWidget {
  const SendFeedbackRow({super.key});

  @override
  Widget build(BuildContext context) {
    return AppRow(
      icon: CupertinoIcons.chat_bubble_text,
      title: 'Send feedback',
      subtitle: 'Report a bug or share an idea',
      chevron: true,
      onTap: () => pushPage<void>(context, const FeedbackScreen()),
    );
  }
}

class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({super.key});

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  final _message = TextEditingController();
  FeedbackCategory _category = FeedbackCategory.idea;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  String get _text => _message.text.trim();
  bool get _longEnough => _text.length >= FeedbackCopy.minChars;

  static String get _platform =>
      kIsWeb ? 'web' : defaultTargetPlatform.name.toLowerCase();

  Future<void> _send() async {
    final state = AppScope.read(context);
    if (_busy || !_longEnough || !state.isRemote) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await state.sendFeedback(
        category: _category.id,
        message: _text,
        appVersion: ErrorReporter.appVersion,
        platform: _platform,
      );
      if (!mounted) return;
      AppToast.show(context, FeedbackCopy.thanks);
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Something went wrong. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = AppScope.of(context).isRemote;
    final count = _message.text.characters.length;
    final error = signedIn ? _error : FeedbackCopy.signInNeeded;
    return AppPage(
      title: 'Send feedback',
      previousPageTitle: 'Profile',
      children: [
        AppSection(
          header: 'What is it about?',
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final c in FeedbackCategory.values)
                    Semantics(
                      button: true,
                      selected: c == _category,
                      label: c.label,
                      excludeSemantics: true,
                      child: AppChip(
                        label: c.label,
                        selected: c == _category,
                        onTap: _busy
                            ? null
                            : () => setState(() => _category = c),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        AppTextField(
          label: 'Message',
          placeholder: 'Tell us what happened or what you would like to see.',
          controller: _message,
          minLines: 6,
          maxLines: 10,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          textCapitalization: TextCapitalization.sentences,
          inputFormatters: [
            LengthLimitingTextInputFormatter(FeedbackCopy.maxChars),
          ],
          helperText: FeedbackCopy.helper,
          onChanged: (_) => setState(() => _error = null),
        ),
        const SizedBox(height: AppSpacing.xs),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Semantics(
            label: '$count of ${FeedbackCopy.maxChars} characters',
            excludeSemantics: true,
            child: Text(
              '$count / ${FeedbackCopy.maxChars}',
              style: AppTypography.caption.copyWith(
                color: count >= FeedbackCopy.maxChars
                    ? AppColors.errorText
                    : AppColors.textSecondary,
              ),
            ),
          ),
        ),
        if (error != null) ...[
          const SizedBox(height: AppSpacing.md),
          Semantics(
            liveRegion: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    CupertinoIcons.exclamationmark_circle_fill,
                    size: 16,
                    color: AppColors.errorText,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    error,
                    style: AppTypography.bodySecondary.copyWith(
                      color: AppColors.errorText,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.standard),
        AppButton(
          label: 'Send',
          icon: CupertinoIcons.paperplane_fill,
          loading: _busy,
          onPressed: signedIn && _longEnough ? _send : null,
        ),
      ],
    );
  }
}
