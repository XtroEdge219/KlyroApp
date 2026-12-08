import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../core/services/api/api_client.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/ios_widgets.dart';
import '../../core/widgets/app_loader.dart';
import '../../models/models.dart';
import 'profile_photo.dart';

// Screens that exist only for real (server) accounts: joining classes with a
// code, managing who is enrolled, and account security.

String _reason(Object e) =>
    e is ApiException ? e.message : 'Something went wrong. Try again.';

String _initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
  if (parts.isEmpty) return '?';
  return parts.take(2).map((p) => p[0].toUpperCase()).join();
}

/// `K7M2QX9P` → `K7M2-QX9P`, easier to read out loud and to type.
String formatJoinCode(String code) =>
    code.length == 8 ? '${code.substring(0, 4)}-${code.substring(4)}' : code;

String _when(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  if (d.inDays < 30) return '${d.inDays} d ago';
  return '${t.day}/${t.month}/${t.year}';
}

// ═════════════════════════ Student: my classes ═════════════════════════

class MyClassesScreen extends StatefulWidget {
  const MyClassesScreen({super.key});

  @override
  State<MyClassesScreen> createState() => _MyClassesScreenState();
}

class _MyClassesScreenState extends State<MyClassesScreen> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    final state = AppScope.read(context);
    final raw = _code.text.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
    if (raw.length != 8) {
      setState(() => _error = 'Enter the 8-character code from your teacher.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final e = await state.joinClass(raw);
      if (!mounted) return;
      _code.clear();
      AppToast.show(context, 'Joined ${e.name}');
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = _reason(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _leave(Enrollment e) async {
    final ok = await showAppConfirm(
      context,
      title: 'Leave ${e.name}?',
      message: 'You can join again later with the class code.',
      confirmLabel: 'Leave',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final state = AppScope.read(context);
    try {
      await state.leaveClass(e.code);
    } on ApiException catch (err) {
      if (mounted) {
        await showAppAlert(
          context,
          title: 'Couldn’t leave',
          message: _reason(err),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = AppScope.of(context).enrollments;
    return AppPage(
      title: 'My classes',
      previousPageTitle: 'Profile',
      children: [
        AppSection(
          header: 'Join a class',
          footer: 'Your teacher shares the code from their class page.',
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.standard),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppTextField(
                    label: 'Class code',
                    placeholder: 'K7M2-QX9P',
                    controller: _code,
                    errorText: _error,
                    textCapitalization: TextCapitalization.characters,
                    textInputAction: TextInputAction.done,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(
                        RegExp('[A-Za-z0-9 -]'),
                      ),
                      LengthLimitingTextInputFormatter(9),
                    ],
                    onChanged: (_) {
                      if (_error != null) setState(() => _error = null);
                    },
                    onSubmitted: (_) => _join(),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  AppButton(
                    label: 'Join class',
                    icon: CupertinoIcons.add_circled,
                    loading: _busy,
                    onPressed: _busy ? null : _join,
                  ),
                ],
              ),
            ),
          ],
        ),
        if (items.isEmpty)
          const AppEmptyState(
            icon: CupertinoIcons.rectangle_stack,
            title: 'No classes yet',
            message: 'Enter a class code above to see it here.',
          )
        else
          AppSection(
            header: 'Enrolled',
            children: [
              for (final e in items)
                AppRow(
                  icon: CupertinoIcons.book,
                  title: e.name,
                  subtitle: [
                    if (e.teacherName.isNotEmpty) e.teacherName,
                    if (e.subject.isNotEmpty) e.subject,
                    if (e.schedule.isNotEmpty) e.schedule,
                  ].join(' · '),
                  trailing: AppNavIconButton(
                    icon: CupertinoIcons.minus_circle,
                    semanticLabel: 'Leave ${e.name}',
                    onPressed: () => _leave(e),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

// ═════════════════════════ Teacher: class access ═════════════════════════

class ClassAccessScreen extends StatefulWidget {
  final String classId;
  const ClassAccessScreen({super.key, required this.classId});

  @override
  State<ClassAccessScreen> createState() => _ClassAccessScreenState();
}

class _ClassAccessScreenState extends State<ClassAccessScreen> {
  List<ClassMember>? _members;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    try {
      final m = await state.classMembers(widget.classId);
      if (mounted) setState(() => _members = m);
    } on ApiException catch (e) {
      if (mounted) setState(() => _loadError = _reason(e));
    }
  }

  Future<void> _copy(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (mounted) AppToast.show(context, 'Class code copied');
  }

  Future<void> _regenerate() async {
    final ok = await showAppConfirm(
      context,
      title: 'Make a new code?',
      message: 'The current code stops working. Students already in the class stay enrolled.',
      confirmLabel: 'New code',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final state = AppScope.read(context);
    try {
      await state.regenerateClassCode(widget.classId);
      if (mounted) AppToast.show(context, 'New code ready');
    } on ApiException catch (e) {
      if (mounted) {
        await showAppAlert(
          context,
          title: 'Couldn’t change the code',
          message: _reason(e),
        );
      }
    }
  }

  Future<void> _remove(ClassMember m) async {
    final ok = await showAppConfirm(
      context,
      title: 'Remove ${m.name}?',
      message: 'They lose access to this class. They can rejoin with the code.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final state = AppScope.read(context);
    try {
      await state.removeClassMember(widget.classId, m.id);
      if (mounted) {
        setState(
          () => _members = _members?.where((x) => x.id != m.id).toList(),
        );
      }
    } on ApiException catch (e) {
      if (mounted) {
        await showAppAlert(
          context,
          title: 'Couldn’t remove',
          message: _reason(e),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context).classById(widget.classId);
    final code = c?.joinCode ?? '';
    final members = _members;
    return AppPage(
      title: 'Class access',
      previousPageTitle: c?.name ?? 'Class',
      children: [
        AppSection(
          header: 'Class code',
          footer: 'Students enter this in Profile → My classes to join.',
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.standard),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: code.isEmpty
                        ? Text(
                            'Being created…',
                            style: AppTypography.bodySecondary,
                          )
                        : Text(
                            formatJoinCode(code),
                            key: const Key('join-code'),
                            style: AppTypography.title1.copyWith(
                              letterSpacing: 4,
                            ),
                          ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Row(
                    children: [
                      Expanded(
                        child: AppButton(
                          label: 'Copy',
                          icon: CupertinoIcons.doc_on_doc,
                          style: AppButtonStyle.tinted,
                          onPressed: code.isEmpty ? null : () => _copy(code),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: AppButton(
                          label: 'New code',
                          icon: CupertinoIcons.refresh,
                          style: AppButtonStyle.outline,
                          onPressed: code.isEmpty ? null : _regenerate,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        if (_loadError != null)
          AppEmptyState(
            icon: CupertinoIcons.wifi_slash,
            title: 'Couldn’t load students',
            message: _loadError!,
            actionLabel: 'Try again',
            onAction: () {
              setState(() => _loadError = null);
              _load();
            },
          )
        else if (members == null)
          const Padding(
            padding: EdgeInsets.all(AppSpacing.xl),
            child: AppLoader(),
          )
        else if (members.isEmpty)
          const AppEmptyState(
            icon: CupertinoIcons.person_2,
            title: 'Nobody has joined yet',
            message: 'Share the code above with your students.',
          )
        else
          AppSection(
            header: 'Joined students · ${members.length}',
            children: [
              for (final m in members)
                AppRow(
                  leading: MemberAvatar(
                    userId: m.id,
                    name: m.name,
                    initials: _initials(m.name),
                    version: m.avatarUpdatedAt,
                  ),
                  title: m.name,
                  subtitle: '${m.email} · joined ${_when(m.joinedAt)}',
                  trailing: AppNavIconButton(
                    icon: CupertinoIcons.person_badge_minus,
                    semanticLabel: 'Remove ${m.name}',
                    onPressed: () => _remove(m),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

// ═════════════════════════ Password & security ═════════════════════════

class SecurityScreen extends StatefulWidget {
  const SecurityScreen({super.key});

  @override
  State<SecurityScreen> createState() => _SecurityScreenState();
}

class _SecurityScreenState extends State<SecurityScreen> {
  List<DeviceSession>? _devices;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    try {
      final d = await state.deviceSessions();
      if (mounted) {
        setState(() {
          _devices = d;
          _loadError = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _loadError = _reason(e));
    }
  }

  Future<void> _signOutDevice(DeviceSession d) async {
    final ok = await showAppConfirm(
      context,
      title: 'Sign out ${d.device}?',
      message: 'It will need the password to get back in.',
      confirmLabel: 'Sign out',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final state = AppScope.read(context);
    try {
      await state.signOutDevice(d.id);
      await _load();
    } on ApiException catch (e) {
      if (mounted) {
        await showAppAlert(
          context,
          title: 'Couldn’t sign out',
          message: _reason(e),
        );
      }
    }
  }

  Future<void> _signOutOthers() async {
    final ok = await showAppConfirm(
      context,
      title: 'Sign out other devices?',
      message: 'Every device except this one will be signed out.',
      confirmLabel: 'Sign out',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final state = AppScope.read(context);
    try {
      await state.signOutOtherDevices();
      await _load();
      if (mounted) AppToast.show(context, 'Other devices signed out');
    } on ApiException catch (e) {
      if (mounted) {
        await showAppAlert(
          context,
          title: 'Couldn’t sign out',
          message: _reason(e),
        );
      }
    }
  }

  Future<void> _changePassword() async {
    final done = await showAppSheet<bool>(
      context,
      title: 'Change password',
      doneLabel: 'Cancel',
      builder: (_) => _ChangePasswordForm(state: AppScope.read(context)),
    );
    if (done == true && mounted) {
      AppToast.show(context, 'Password changed');
      _load();
    }
  }

  Future<void> _deleteAccount() async {
    await showAppSheet<bool>(
      context,
      title: 'Delete account',
      doneLabel: 'Cancel',
      builder: (_) => _DeleteAccountForm(state: AppScope.read(context)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final devices = _devices;
    return AppPage(
      title: 'Password & security',
      previousPageTitle: 'Profile',
      children: [
        if (AppScope.of(context).user?.hasPassword == false)
          const AppSection(
            footer: 'To add a password, choose “Forgot password” on the sign-in screen. We’ll email you a code.',
            children: [
              AppRow(
                icon: CupertinoIcons.lock,
                title: 'Signed in with Google',
                subtitle: 'No password set on this account',
              ),
            ],
          )
        else
          AppSection(
            children: [
              AppRow(
                icon: CupertinoIcons.lock,
                title: 'Change password',
                subtitle: 'Other devices are signed out',
                chevron: true,
                onTap: _changePassword,
              ),
            ],
          ),
        if (_loadError != null)
          AppEmptyState(
            icon: CupertinoIcons.wifi_slash,
            title: 'Couldn’t load devices',
            message: _loadError!,
            actionLabel: 'Try again',
            onAction: () {
              setState(() => _loadError = null);
              _load();
            },
          )
        else if (devices == null)
          const Padding(
            padding: EdgeInsets.all(AppSpacing.xl),
            child: AppLoader(),
          )
        else
          AppSection(
            header: 'Signed-in devices',
            footer: devices.length > 1
                ? null
                : 'This is the only device signed in to your account.',
            children: [
              for (final d in devices)
                AppRow(
                  icon: CupertinoIcons.device_phone_portrait,
                  title: d.device,
                  subtitle: d.current
                      ? 'This device · active ${_when(d.lastUsedAt)}'
                      : 'Active ${_when(d.lastUsedAt)}',
                  trailing: d.current
                      ? const AppPill('This device', tone: AppTone.success)
                      : AppNavTextButton(
                          label: 'Sign out',
                          onPressed: () => _signOutDevice(d),
                        ),
                ),
              if (devices.length > 1)
                AppRow(
                  icon: CupertinoIcons.square_arrow_right,
                  title: 'Sign out all other devices',
                  destructive: true,
                  onTap: _signOutOthers,
                ),
            ],
          ),
        AppSection(
          header: 'Danger zone',
          footer: 'Deletes your account and everything in it. This can’t be undone.',
          children: [
            AppRow(
              icon: CupertinoIcons.trash,
              title: 'Delete account',
              destructive: true,
              onTap: _deleteAccount,
            ),
          ],
        ),
      ],
    );
  }
}

class _ChangePasswordForm extends StatefulWidget {
  final AppState state;
  const _ChangePasswordForm({required this.state});

  @override
  State<_ChangePasswordForm> createState() => _ChangePasswordFormState();
}

class _ChangePasswordFormState extends State<_ChangePasswordForm> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  bool _hideCurrent = true;
  bool _hideNext = true;
  bool _hideConfirm = true;
  String? _currentError;
  String? _nextError;
  String? _confirmError;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _currentError = _current.text.isEmpty
          ? 'Enter your current password.'
          : null;
      _nextError = _next.text.length < 8 ? 'Use at least 8 characters.' : null;
      _confirmError = _confirm.text != _next.text
          ? 'Passwords don’t match.'
          : null;
    });
    if (_currentError != null || _nextError != null || _confirmError != null) {
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.state.changePassword(_current.text, _next.text);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (e.code == 'invalid_credentials') {
          _currentError = e.message;
        } else {
          _nextError = e.message;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTextField(
            label: 'Current password',
            controller: _current,
            obscure: _hideCurrent,
            errorText: _currentError,
            textInputAction: TextInputAction.next,
            suffix: AppPasswordToggle(
              obscured: _hideCurrent,
              onTap: () => setState(() => _hideCurrent = !_hideCurrent),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          AppTextField(
            label: 'New password',
            controller: _next,
            obscure: _hideNext,
            errorText: _nextError,
            helperText: 'At least 8 characters',
            textInputAction: TextInputAction.next,
            suffix: AppPasswordToggle(
              obscured: _hideNext,
              onTap: () => setState(() => _hideNext = !_hideNext),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          AppTextField(
            label: 'Confirm new password',
            controller: _confirm,
            obscure: _hideConfirm,
            errorText: _confirmError,
            suffix: AppPasswordToggle(
              obscured: _hideConfirm,
              onTap: () => setState(() => _hideConfirm = !_hideConfirm),
            ),
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: AppSpacing.standard),
          AppButton(
            label: 'Change password',
            loading: _busy,
            onPressed: _busy ? null : _save,
          ),
        ],
      ),
    );
  }
}

class _DeleteAccountForm extends StatefulWidget {
  final AppState state;
  const _DeleteAccountForm({required this.state});

  @override
  State<_DeleteAccountForm> createState() => _DeleteAccountFormState();
}

class _DeleteAccountFormState extends State<_DeleteAccountForm> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  /// Google-only accounts have no password; they confirm by typing their email.
  bool get _hasPassword => widget.state.user?.hasPassword ?? true;

  Future<void> _delete() async {
    if (_password.text.trim().isEmpty) {
      setState(
        () => _error = _hasPassword
            ? 'Enter your password to confirm.'
            : 'Type your account email to confirm.',
      );
      return;
    }
    final ok = await showAppConfirm(
      context,
      title: 'Delete your account?',
      message:
          'All your classes, documents and results will be removed for good.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Signing out returns the app to the sign-in screen; the sheet goes with it.
      await widget.state.deleteAccount(_password.text);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.standard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'This permanently deletes your account and all of its data.',
            style: AppTypography.bodySecondary,
          ),
          const SizedBox(height: AppSpacing.md),
          AppTextField(
            label: _hasPassword ? 'Password' : 'Account email',
            controller: _password,
            obscure: _hasPassword,
            keyboardType: _hasPassword ? null : TextInputType.emailAddress,
            helperText: _hasPassword
                ? null
                : 'Type ${widget.state.user?.email ?? 'your email'} to confirm',
            errorText: _error,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _delete(),
          ),
          const SizedBox(height: AppSpacing.standard),
          AppButton(
            label: 'Delete account',
            style: AppButtonStyle.destructive,
            loading: _busy,
            onPressed: _busy ? null : _delete,
          ),
        ],
      ),
    );
  }
}
