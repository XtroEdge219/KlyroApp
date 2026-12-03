import 'package:flutter/cupertino.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/ios_widgets.dart';

enum LegalDoc {
  terms('Terms of Service', 'terms', [
    'Use StudyBuddy for your own learning or your own classes.',
    'You keep ownership of what you upload and are responsible for having the right to use it.',
    'AI answers, quizzes and scans can be wrong. Check important results yourself.',
    'Subscriptions renew through the App Store until you cancel there.',
    'You can delete your account at any time in Profile → Security.',
  ]),
  privacy('Privacy Policy', 'privacy', [
    'We store your account details and the study content you create so it follows you across devices.',
    'Text or photos you send to an AI feature go to our AI provider to produce the answer.',
    'Your teacher sees your name, email and results for classes you join.',
    'No advertising, no tracking across apps, and we never sell personal data.',
    'Deleting your account removes your data from our servers.',
  ]);

  final String title;

  /// The page name on the server (`/terms`, `/privacy`).
  final String page;
  final List<String> summary;
  const LegalDoc(this.title, this.page, this.summary);
}

/// Opens the full document in the browser. False when there is no server to
/// host it (the offline demo) or the browser could not be opened.
Future<bool> openLegalPage(AppState state, LegalDoc doc) async {
  final uri = state.legalUri(doc.page);
  if (uri == null) return false;
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

/// "Read the full …" button for sheets that summarise a legal document.
class LegalLink extends StatelessWidget {
  final LegalDoc doc;
  const LegalLink(this.doc, {super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.read(context);
    if (state.legalUri(doc.page) == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: AppButton(
        label: 'Read the full ${doc.title}',
        icon: CupertinoIcons.arrow_up_right_square,
        iconAfter: true,
        style: AppButtonStyle.outline,
        onPressed: () async {
          final ok = await openLegalPage(state, doc);
          if (!ok && context.mounted) {
            AppToast.show(context, 'Couldn’t open the page. Try again later.');
          }
        },
      ),
    );
  }
}

/// A short, plain-language summary of [doc] with a link to the full text.
Future<void> showLegal(BuildContext context, LegalDoc doc) {
  return showAppSheet<void>(
    context,
    title: doc.title,
    builder: (_) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.sm,
        AppSpacing.xl,
        AppSpacing.xl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in doc.summary)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 3, right: AppSpacing.sm),
                    child: Icon(
                      CupertinoIcons.checkmark_circle_fill,
                      size: 16,
                      color: AppColors.primary,
                    ),
                  ),
                  Expanded(child: Text(line, style: AppTypography.body)),
                ],
              ),
            ),
          LegalLink(doc),
        ],
      ),
    ),
  );
}
