import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_providers.dart';
import '../../../core/themes/app_tokens.dart';
import '../../../core/widgets/app_layout.dart';
import '../../../core/widgets/confirmation_dialog.dart';
import '../../settings/viewmodels/cloud_backup_view_model.dart';
import '../viewmodels/authentication_view_model.dart';

enum _AccountTask { name, email, password, signOut, delete }

/// The signed-in account page: one section per account change, each with
/// its own fields and button, so nothing opens in a pop-up.
class AccountSettings extends ConsumerStatefulWidget {
  const AccountSettings({required this.user, super.key});

  final User user;

  @override
  ConsumerState<AccountSettings> createState() => _AccountSettingsState();
}

class _AccountSettingsState extends ConsumerState<AccountSettings> {
  late final _name = TextEditingController(
    text: widget.user.displayName?.trim() ?? '',
  );
  final _newEmail = TextEditingController();
  final _emailPassword = TextEditingController();
  final _currentPassword = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirmPassword = TextEditingController();
  final _deletePassword = TextEditingController();

  _AccountTask? _running;
  _AccountTask? _failed;
  String? _error;
  bool _understood = false;

  @override
  void dispose() {
    for (final controller in [
      _name,
      _newEmail,
      _emailPassword,
      _currentPassword,
      _newPassword,
      _confirmPassword,
      _deletePassword,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  bool get _hasPassword => widget.user.providerData.any(
    (info) => info.providerId == EmailAuthProvider.PROVIDER_ID,
  );

  // Runs one change, showing progress and any error in its own section.
  Future<void> _run(
    _AccountTask task,
    Future<bool> Function(AuthenticationViewModel accounts) action, {
    String? doneMessage,
    VoidCallback? onDone,
  }) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _running = task;
      _failed = null;
    });
    final done = await action(
      ref.read(authenticationViewModelProvider.notifier),
    );
    if (!mounted) return;
    setState(() {
      _running = null;
      if (!done) {
        _failed = task;
        _error =
            ref.read(authenticationViewModelProvider).errorMessage ??
            'That could not be completed. Please try again.';
      }
    });
    if (!done) return;
    onDone?.call();
    if (doneMessage != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(doneMessage)));
    }
  }

  Future<void> _confirmSignOut() async {
    final confirmed = await showConfirmationDialog(
      context,
      title: 'Sign out?',
      message:
          'Your diary stays on this phone, locked to your account. You’ll '
          'need to sign in and set a new PIN to open it again.',
      confirmLabel: 'Sign out',
      icon: Icons.logout_rounded,
    );
    if (!confirmed || !mounted) return;
    await _run(
      _AccountTask.signOut,
      (accounts) => accounts.signOut(),
      onDone: _leaveAccountPage,
    );
  }

  void _leaveAccountPage() =>
      Navigator.of(context).popUntil((route) => route.isFirst);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final user = widget.user;
    final name = user.displayName?.trim() ?? '';
    final email = user.email ?? '';
    final busy = _running != null;

    return ListView(
      padding: AppSpacing.page,
      children: [
        const PageHeading('Account'),
        const SizedBox(height: AppSpacing.lg),
        AppSection(
          error: _failed == _AccountTask.signOut ? _error : null,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 28,
                  foregroundImage: user.photoURL == null
                      ? null
                      : NetworkImage(user.photoURL!),
                  backgroundColor: colors.primaryContainer,
                  child: Icon(
                    Icons.person_outline_rounded,
                    color: colors.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name.isEmpty ? 'Signed in' : name,
                        style: theme.textTheme.titleLarge,
                      ),
                      if (email.isNotEmpty)
                        Text(
                          email,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      Text(
                        _hasPassword
                            ? 'Signs in with email and password'
                            : 'Signs in with Google',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 36),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: busy ? null : _confirmSignOut,
                        child: _running == _AccountTask.signOut
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Sign out'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
        AppSection(
          icon: Icons.badge_outlined,
          title: 'Display name',
          error: _failed == _AccountTask.name ? _error : null,
          children: [
            TextField(
              controller: _name,
              enabled: !busy,
              textCapitalization: TextCapitalization.words,
              autofillHints: const [AutofillHints.name],
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            _ActionButton(
              label: 'Save name',
              running: _running == _AccountTask.name,
              onPressed: busy
                  ? null
                  : () => _run(
                      _AccountTask.name,
                      (accounts) => accounts.updateDisplayName(_name.text),
                      doneMessage: 'Display name updated.',
                    ),
            ),
          ],
        ),
        AppSection(
          icon: Icons.alternate_email_rounded,
          title: 'Email',
          error: _failed == _AccountTask.email ? _error : null,
          children: _hasPassword
              ? [
                  Text(
                    'We’ll email a link to the new address. Your email '
                    'changes once you open it, and you’ll then be asked to '
                    'sign in again with the new address. Your diary stays.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  TextField(
                    controller: _newEmail,
                    enabled: !busy,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    decoration: const InputDecoration(labelText: 'New email'),
                  ),
                  _PasswordField(
                    controller: _emailPassword,
                    label: 'Current password',
                    enabled: !busy,
                  ),
                  _ActionButton(
                    label: 'Send confirmation link',
                    running: _running == _AccountTask.email,
                    onPressed: busy
                        ? null
                        : () {
                            final newEmail = _newEmail.text.trim();
                            _run(
                              _AccountTask.email,
                              (accounts) => accounts.changeEmail(
                                newEmail: newEmail,
                                password: _emailPassword.text,
                              ),
                              doneMessage:
                                  'Check $newEmail for the confirmation link.',
                              onDone: () {
                                _newEmail.clear();
                                _emailPassword.clear();
                              },
                            );
                          },
                  ),
                ]
              : [
                  Text(
                    'Your email is managed by your Google account.',
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
        ),
        AppSection(
          icon: Icons.password_rounded,
          title: 'Password',
          error: _failed == _AccountTask.password ? _error : null,
          children: _hasPassword
              ? [
                  _PasswordField(
                    controller: _currentPassword,
                    label: 'Current password',
                    enabled: !busy,
                  ),
                  _PasswordField(
                    controller: _newPassword,
                    label: 'New password',
                    enabled: !busy,
                    isNew: true,
                  ),
                  _PasswordField(
                    controller: _confirmPassword,
                    label: 'Confirm new password',
                    enabled: !busy,
                    isNew: true,
                  ),
                  _ActionButton(
                    label: 'Change password',
                    running: _running == _AccountTask.password,
                    onPressed: busy
                        ? null
                        : () => _run(
                            _AccountTask.password,
                            (accounts) => accounts.changePassword(
                              currentPassword: _currentPassword.text,
                              newPassword: _newPassword.text,
                              confirmPassword: _confirmPassword.text,
                            ),
                            doneMessage: 'Password changed.',
                            onDone: () {
                              _currentPassword.clear();
                              _newPassword.clear();
                              _confirmPassword.clear();
                            },
                          ),
                  ),
                ]
              : [
                  Text(
                    'You sign in with Google, so there’s no ChronoLoge '
                    'password to change.',
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
        ),
        AppSection(
          icon: Icons.delete_forever_outlined,
          title: 'Delete account',
          destructive: true,
          error: _failed == _AccountTask.delete ? _error : null,
          children: [
            Text(
              'Permanently deletes your ChronoLoge account, its cloud backups '
              'and the diary, photos and voice memos saved on this phone. '
              'This can’t be undone.',
              style: theme.textTheme.bodyMedium,
            ),
            if (_hasPassword)
              _PasswordField(
                controller: _deletePassword,
                label: 'Current password',
                enabled: !busy,
              )
            else
              Text(
                'You’ll be asked to confirm with Google.',
                style: theme.textTheme.bodySmall,
              ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _understood,
              onChanged: busy
                  ? null
                  : (value) => setState(() => _understood = value ?? false),
              title: const Text('I understand this can’t be undone'),
            ),
            _ActionButton(
              label: 'Delete account',
              destructive: true,
              running: _running == _AccountTask.delete,
              onPressed: busy || !_understood
                  ? null
                  : () {
                      final backups = ref.read(cloudBackupServiceProvider);
                      final diary = ref.read(appDatabaseProvider);
                      final entries = ref.read(diaryDatabaseProvider);
                      _run(
                        _AccountTask.delete,
                        (accounts) => accounts.deleteAccount(
                          password: _hasPassword ? _deletePassword.text : null,
                          deleteCloudBackups: backups.deleteAllBackups,
                          // Lists the diary's media, closes it, then removes
                          // the diary, its keys and every file of the account.
                          eraseThisPhone: () async {
                            final media = await entries.getAllMediaLocations();
                            await diary.close();
                            await diary.account.erase(files: media);
                          },
                        ),
                        doneMessage: 'Your account was deleted.',
                        onDone: _leaveAccountPage,
                      );
                    },
            ),
          ],
        ),
      ],
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.running,
    required this.onPressed,
    this.destructive = false,
  });

  final String label;
  final bool running;
  final VoidCallback? onPressed;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final child = running
        ? const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Text(label);
    // Height, padding and shape come from the app theme.
    return FilledButton(
      style: destructive
          ? FilledButton.styleFrom(
              backgroundColor: colors.error,
              foregroundColor: colors.onError,
            )
          : null,
      onPressed: onPressed,
      child: child,
    );
  }
}

class _PasswordField extends StatefulWidget {
  const _PasswordField({
    required this.controller,
    required this.label,
    required this.enabled,
    this.isNew = false,
  });

  final TextEditingController controller;
  final String label;
  final bool enabled;
  final bool isNew;

  @override
  State<_PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<_PasswordField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: widget.controller,
      enabled: widget.enabled,
      obscureText: _hidden,
      autofillHints: [
        widget.isNew ? AutofillHints.newPassword : AutofillHints.password,
      ],
      decoration: InputDecoration(
        labelText: widget.label,
        suffixIcon: IconButton(
          tooltip: _hidden ? 'Show password' : 'Hide password',
          onPressed: () => setState(() => _hidden = !_hidden),
          icon: Icon(
            _hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          ),
        ),
      ),
    );
  }
}
