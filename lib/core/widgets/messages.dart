import 'package:flutter/material.dart';

/// Shows a short message at the bottom of the screen.
void showMessage(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));

/// Runs [action] and shows [failure] if it throws. Returns whether it worked.
Future<bool> tryOrShow(
  BuildContext context,
  Future<void> Function() action,
  String failure,
) async {
  try {
    await action();
    return true;
  } catch (_) {
    if (context.mounted) showMessage(context, failure);
    return false;
  }
}

/// Takes the place of content that could not be loaded.
class RetryView extends StatelessWidget {
  const RetryView({required this.onRetry, this.message, super.key});

  final VoidCallback onRetry;
  final String? message;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (message case final message?)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(message, textAlign: TextAlign.center),
          ),
        FilledButton.tonalIcon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Try again'),
        ),
      ],
    ),
  );
}
