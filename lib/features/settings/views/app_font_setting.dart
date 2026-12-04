import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/device_fonts.dart';
import '../../../core/themes/theme.dart';
import '../viewmodels/settings_view_model.dart';

String _label(String family) =>
    family.isEmpty ? 'System default' : family.replaceAll('-', ' ');

class AppFontSetting extends ConsumerWidget {
  const AppFontSetting({required this.selected, super.key});
  final String selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(effectiveFontProvider(selected)).value ?? '';
    final applePicker = defaultTargetPlatform == TargetPlatform.iOS;
    return ListTile(
      leading: const Icon(Icons.text_fields_rounded),
      title: const Text('App font'),
      subtitle: Text(_label(current)),
      trailing: applePicker && selected.isNotEmpty
          ? IconButton(
              tooltip: 'Use system default',
              icon: const Icon(Icons.restart_alt),
              onPressed: () => _save(context, ref, ''),
            )
          : const Icon(Icons.chevron_right_rounded),
      onTap: () async {
        try {
          final choice = applePicker
              ? await pickAppleFont()
              : await showModalBottomSheet<String>(
                  context: context,
                  useSafeArea: true,
                  isScrollControlled: true,
                  showDragHandle: true,
                  builder: (_) => _FontPicker(selected: current),
                );
          if (choice == null || choice == selected || !context.mounted) return;
          await _save(context, ref, choice);
        } catch (_) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Could not open the font picker. Please try again.',
                ),
              ),
            );
          }
        }
      },
    );
  }

  Future<void> _save(BuildContext context, WidgetRef ref, String family) async {
    try {
      await ref.read(settingsViewModelProvider.notifier).setFontFamily(family);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save the font. Please try again.'),
          ),
        );
      }
    }
  }
}

class _FontPicker extends ConsumerStatefulWidget {
  const _FontPicker({required this.selected});
  final String selected;
  @override
  ConsumerState<_FontPicker> createState() => _FontPickerState();
}

class _FontPickerState extends ConsumerState<_FontPicker> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final fonts = ref.watch(deviceFontsProvider);
    final families = ['', ...?fonts.value]
        .where(
          (name) =>
              _label(name).toLowerCase().contains(query) ||
              name.toLowerCase().contains(query),
        )
        .toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: .78,
        child: Column(
          children: [
            Text('App font', style: Theme.of(context).textTheme.titleLarge),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
              child: TextField(
                decoration: const InputDecoration(
                  hintText: 'Find a font',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (value) =>
                    setState(() => query = value.trim().toLowerCase()),
              ),
            ),
            if (fonts.isLoading) const LinearProgressIndicator(),
            if (fonts.hasError)
              TextButton(
                onPressed: () => ref.invalidate(deviceFontsProvider),
                child: const Text('Retry loading device fonts'),
              ),
            Expanded(
              child: families.isEmpty
                  ? const Center(child: Text('No matching fonts'))
                  : ListView.builder(
                      itemCount: families.length,
                      itemBuilder: (context, index) {
                        final family = families[index];
                        return ListTile(
                          selected: family == widget.selected,
                          title: Text(
                            _label(family),
                            style: TextStyle(
                              fontFamily: family.isEmpty
                                  ? AppTheme.systemFont
                                  : family,
                            ),
                          ),
                          trailing: family == widget.selected
                              ? const Icon(Icons.check_rounded)
                              : null,
                          onTap: () => Navigator.pop(context, family),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
