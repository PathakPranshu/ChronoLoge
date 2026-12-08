import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/app_tokens.dart';
import '../../../core/widgets/app_layout.dart';
import '../viewmodels/authentication_view_model.dart';

/// Sends a password reset link to the user's email, on its own page.
class ForgotPasswordPage extends ConsumerStatefulWidget {
  const ForgotPasswordPage({this.initialEmail = '', super.key});

  /// Whatever was already typed on the sign-in page.
  final String initialEmail;

  @override
  ConsumerState<ForgotPasswordPage> createState() => _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends ConsumerState<ForgotPasswordPage> {
  late final _email = TextEditingController(text: widget.initialEmail.trim());
  bool _sending = false;
  String? _sentTo;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _sending = true;
      _error = null;
    });
    final error = await ref
        .read(authenticationViewModelProvider.notifier)
        .sendPasswordReset(_email.text);
    if (!mounted) return;
    setState(() {
      _sending = false;
      _error = error;
      if (error == null) _sentTo = _email.text.trim();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sentTo = _sentTo;
    return AppPage(
      title: 'Forgot password',
      children: [
        if (sentTo == null)
          AppSection(
            icon: Icons.lock_reset_rounded,
            title: 'Reset your password',
            error: _error,
            children: [
              Text(
                'Enter the email you sign in with. We’ll send a link to '
                'choose a new password.',
                style: theme.textTheme.bodyMedium,
              ),
              TextField(
                controller: _email,
                enabled: !_sending,
                autofocus: widget.initialEmail.trim().isEmpty,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.send,
                autofillHints: const [AutofillHints.email],
                onSubmitted: (_) => _send(),
                decoration: const InputDecoration(
                  labelText: 'Email',
                  prefixIcon: Icon(Icons.email_outlined),
                ),
              ),
              FilledButton(
                onPressed: _sending ? null : _send,
                child: _sending
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Send reset link'),
              ),
            ],
          )
        else
          AppSection(
            icon: Icons.mark_email_read_outlined,
            title: 'Check your email',
            children: [
              Text(
                'If there’s a ChronoLoge account for $sentTo, a link to reset '
                'the password is on its way. Open it, choose a new password, '
                'then sign in here. Check spam if it doesn’t arrive in a few '
                'minutes.',
                style: theme.textTheme.bodyMedium,
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Back to sign in'),
              ),
              TextButton(
                onPressed: () => setState(() => _sentTo = null),
                child: const Text('Use a different email'),
              ),
            ],
          ),
        const SizedBox(height: AppSpacing.sm),
      ],
    );
  }
}
