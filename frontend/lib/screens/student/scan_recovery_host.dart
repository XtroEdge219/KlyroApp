import 'package:flutter/cupertino.dart';

import '../../core/services/library/scan_session.dart';
import '../../core/state/app_state.dart';
import '../../core/widgets/ios_widgets.dart';
import 'student_library_and_upload.dart';

/// Android may end the app while the camera is in front of it; on the next
/// start the app comes back to Home with nothing open. This brings the student
/// back to the Scan screen with their confirmed pages (and the photo that was
/// just taken, when the system kept it), instead of leaving them to wonder
/// where it went.
class ScanRecoveryHost extends StatefulWidget {
  final Widget child;
  const ScanRecoveryHost({super.key, required this.child});

  @override
  State<ScanRecoveryHost> createState() => _ScanRecoveryHostState();
}

class _ScanRecoveryHostState extends State<ScanRecoveryHost> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  Future<void> _check() async {
    if (!mounted) return;
    final owner = AppScope.read(context).profile.email;
    final interrupted = await ScanSessionStore.wasInterrupted(owner);
    final draft = await ScanSessionStore.loadDraft(owner);
    if (!mounted) return;
    if (!interrupted && draft.isEmpty) return;

    var resume = interrupted;
    if (!resume) {
      resume = await showAppConfirm(
        context,
        title: 'Pick up where you left off?',
        message:
            'You have scanned pages that were not added to your library yet.',
        confirmLabel: 'Continue',
        cancelLabel: 'Discard',
      );
      if (!resume) {
        await ScanSessionStore.clearAll();
        return;
      }
    }
    if (!mounted) return;
    await Navigator.of(context, rootNavigator: true).push<void>(
      CupertinoPageRoute<void>(
        builder: (_) => const UploadMaterialScreen(
          initialSource: UploadSource.scan,
          resumeScan: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
