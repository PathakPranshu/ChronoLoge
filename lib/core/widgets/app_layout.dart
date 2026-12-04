import 'package:flutter/material.dart';

import '../themes/app_tokens.dart';

// Shared building blocks for every screen, so headings, sections and page
// spacing look the same everywhere. Text styles come from the theme:
//   PageHeading    -> displaySmall   ("Today", "Settings", "Account")
//   SectionHeading -> titleLarge     (groups such as "Privacy & data")
//   AppSection     -> titleMedium    (the heading inside a bubble)

/// The large heading at the top of a main screen.
class PageHeading extends StatelessWidget {
  const PageHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(text, style: Theme.of(context).textTheme.displaySmall),
  );
}

/// A heading above a group of cards, optionally with an icon.
class SectionHeading extends StatelessWidget {
  const SectionHeading(this.text, {this.icon, super.key});

  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xs,
        AppSpacing.groupTop,
        AppSpacing.xs,
        AppSpacing.sm,
      ),
      child: Semantics(
        header: true,
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, size: 20, color: theme.colorScheme.primary),
              const SizedBox(width: AppSpacing.sm),
            ],
            Expanded(child: Text(text, style: theme.textTheme.titleLarge)),
          ],
        ),
      ),
    );
  }
}

/// A bubble: an optional heading, then its fields, text and buttons spaced
/// evenly, then an optional error line.
class AppSection extends StatelessWidget {
  const AppSection({
    this.title,
    this.icon,
    this.children = const [],
    this.error,
    this.destructive = false,
    super.key,
  });

  final String? title;
  final IconData? icon;
  final List<Widget> children;
  final String? error;

  /// Colours the heading in the error colour, for irreversible actions.
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = destructive ? colors.error : colors.primary;
    return Card(
      child: Padding(
        padding: AppSpacing.card,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title case final title?)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.field),
                child: Semantics(
                  header: true,
                  child: Row(
                    children: [
                      if (icon != null) ...[
                        Icon(icon, color: accent, size: 22),
                        const SizedBox(width: AppSpacing.sm),
                      ],
                      Expanded(
                        child: Text(
                          title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: destructive ? colors.error : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            for (final (index, child) in children.indexed) ...[
              if (index > 0) const SizedBox(height: AppSpacing.field),
              child,
            ],
            if (error case final error?) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(error, style: TextStyle(color: colors.error)),
            ],
          ],
        ),
      ),
    );
  }
}

/// A full page reached from another screen: app bar with a back arrow and
/// title, then a scrolling column with the standard page spacing.
class AppPage extends StatelessWidget {
  const AppPage({required this.title, required this.children, super.key});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        top: false,
        child: ListView(padding: AppSpacing.page, children: children),
      ),
    );
  }
}
