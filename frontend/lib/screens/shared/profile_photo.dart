import 'dart:typed_data';

import 'package:flutter/cupertino.dart';

import '../../core/services/api/api_client.dart';
import '../../core/services/avatar_service.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/ios_widgets.dart';

/// The signed-in user's picture (initials when there is none). Tapping it opens
/// the viewer where the photo can be seen large, uploaded or removed.
class ProfileAvatar extends StatelessWidget {
  final double size;

  /// Shows the little camera badge that hints the photo can be changed.
  final bool badge;

  const ProfileAvatar({super.key, this.size = 64, this.badge = true});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Semantics(
      button: true,
      label: 'Profile photo. Tap to view or change.',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => showProfilePhoto(context),
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              AppAvatar(
                state.profile.initials,
                size: size,
                image: state.avatarImage,
                loading: state.avatarLoading,
              ),
              if (badge)
                Positioned(
                  right: -2,
                  bottom: -2,
                  child: Container(
                    width: size * 0.34,
                    height: size * 0.34,
                    decoration: BoxDecoration(
                      color: AppColors.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.sheetFill, width: 2),
                    ),
                    child: Icon(
                      CupertinoIcons.camera_fill,
                      size: size * 0.18,
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Another account's picture, fetched (and cached) on demand.
class MemberAvatar extends StatelessWidget {
  final String userId;
  final String name;
  final String initials;
  final DateTime? version;
  final double size;

  const MemberAvatar({
    super.key,
    required this.userId,
    required this.name,
    required this.initials,
    required this.version,
    this.size = 36,
  });

  @override
  Widget build(BuildContext context) {
    if (version == null) return AppAvatar(initials, size: size);
    final state = AppScope.read(context);
    return FutureBuilder<Uint8List?>(
      future: state.userAvatar(userId, version),
      builder: (_, snap) => AppAvatar(
        initials,
        size: size,
        image: snap.data == null ? null : MemoryImage(snap.data!),
        loading: snap.connectionState != ConnectionState.done,
      ),
    );
  }
}

Future<void> showProfilePhoto(BuildContext context) {
  return showAppSheet<void>(
    context,
    title: 'Profile photo',
    builder: (_) => const _PhotoViewer(),
  );
}

class _PhotoViewer extends StatefulWidget {
  const _PhotoViewer();

  @override
  State<_PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<_PhotoViewer> {
  bool _busy = false;
  String? _error;

  Future<void> _upload() async {
    final state = AppScope.read(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final picked = await AvatarPicker.instance.pick();
      if (picked == null) return; // cancelled
      final png = await prepareAvatar(picked);
      await state.setAvatar(png);
      if (mounted) AppToast.show(context, 'Profile photo updated');
    } on AvatarException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted)
        setState(() => _error = 'Couldn’t open that photo. Try another one.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    final state = AppScope.read(context);
    final ok = await showAppConfirm(
      context,
      title: 'Remove photo?',
      message: 'Your initials will show instead.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await state.removeAvatar();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final has = state.avatarImage != null;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: AppAvatar(
              state.profile.initials,
              size: 200,
              image: state.avatarImage,
              loading: state.avatarLoading,
              key: const Key('photo-large'),
            ),
          ),
          const SizedBox(height: AppSpacing.standard),
          Text(
            state.profile.name,
            textAlign: TextAlign.center,
            style: AppTypography.title3,
          ),
          const SizedBox(height: 2),
          Text(
            has
                ? 'This is how others in your classes see you.'
                : state.avatarLoading
                ? 'Loading your photo…'
                : 'No photo yet. Add one so people recognise you.',
            textAlign: TextAlign.center,
            style: AppTypography.bodySecondary,
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: AppTypography.footnote.copyWith(
                color: AppColors.errorText,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.xl),
          AppButton(
            label: has ? 'Upload a new photo' : 'Upload from device',
            icon: CupertinoIcons.photo_on_rectangle,
            loading: _busy,
            onPressed: _busy ? null : _upload,
          ),
          if (has) ...[
            const SizedBox(height: AppSpacing.sm),
            AppButton(
              label: 'Remove photo',
              style: AppButtonStyle.plain,
              onPressed: _busy ? null : _remove,
            ),
          ],
        ],
      ),
    );
  }
}
