import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/app_tokens.dart';
import '../../../core/widgets/app_layout.dart';
import '../models/app_settings.dart';
import '../viewmodels/settings_view_model.dart';
import 'app_font_setting.dart';

const _accentColors = [
  0xffa2391a,
  0xffe05d38,
  0xffef8f00,
  0xffd2a900,
  0xff557a36,
  0xff008c72,
  0xff008a9a,
  0xff3567b7,
  0xff6558c5,
  0xff76548f,
  0xffb23a73,
  0xffbf4055,
];

/// Settings > Personalization: theme, font, text size, color and units.
class PersonalizationSettings extends ConsumerWidget {
  const PersonalizationSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsViewModelProvider).value;
    if (settings == null) return const SizedBox.shrink();
    final model = ref.read(settingsViewModelProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeading('Appearance', icon: Icons.palette_outlined),
        Card(
          child: SwitchListTile.adaptive(
            title: const Text('Dark theme'),
            subtitle: const Text('Switch between light and dark mode'),
            value: settings.isDarkMode,
            onChanged: model.setDarkMode,
          ),
        ),
        Card(child: AppFontSetting(selected: settings.fontFamily)),
        Card(
          child: _TextSizeSetting(
            scale: settings.textScale,
            onChanged: model.setTextScale,
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Accent color',
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
                const SizedBox(height: AppSpacing.lg),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final (index, color) in _accentColors.indexed)
                      _AccentColorBlock(
                        colorValue: color,
                        colorNumber: index + 1,
                        isSelected: settings.accentColorValue == color,
                        onTap: () => model.setAccentColor(color),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SectionHeading('Units & time', icon: Icons.straighten_outlined),
        Card(
          child: _UnitSettingRow<TemperatureUnit>(
            title: 'Temperature',
            segments: const [
              ButtonSegment(value: TemperatureUnit.celsius, label: Text('°C')),
              ButtonSegment(
                value: TemperatureUnit.fahrenheit,
                label: Text('°F'),
              ),
            ],
            selected: settings.temperatureUnit,
            onChanged: model.setTemperatureUnit,
          ),
        ),
        Card(
          child: _UnitSettingRow<DistanceUnit>(
            title: 'Distance',
            segments: const [
              ButtonSegment(value: DistanceUnit.kilometers, label: Text('km')),
              ButtonSegment(value: DistanceUnit.miles, label: Text('mi')),
            ],
            selected: settings.distanceUnit,
            onChanged: model.setDistanceUnit,
          ),
        ),
        Card(
          child: _UnitSettingRow<TimeFormat>(
            title: 'Time',
            segments: const [
              ButtonSegment(value: TimeFormat.hour24, label: Text('24hr')),
              ButtonSegment(value: TimeFormat.hour12, label: Text('12hr')),
            ],
            selected: settings.timeFormat,
            onChanged: model.setTimeFormat,
          ),
        ),
      ],
    );
  }
}

/// A slider for the size of all text in the app, from 90% to 150%.
class _TextSizeSetting extends StatelessWidget {
  const _TextSizeSetting({required this.scale, required this.onChanged});

  final double scale;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final percent = (scale * 100).round();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Text size', style: theme.textTheme.bodyLarge),
              ),
              Text('$percent%', style: theme.textTheme.bodyMedium),
            ],
          ),
          Row(
            children: [
              const Text('A', style: TextStyle(fontSize: 13)),
              Expanded(
                child: Slider(
                  value: scale.clamp(0.9, 1.5),
                  min: 0.9,
                  max: 1.5,
                  divisions: 6,
                  label: '$percent%',
                  semanticFormatterCallback: (value) =>
                      'Text size ${(value * 100).round()} percent',
                  onChanged: onChanged,
                ),
              ),
              const Text('A', style: TextStyle(fontSize: 22)),
            ],
          ),
          if (scale != 1.0)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => onChanged(1.0),
                child: const Text('Reset to default'),
              ),
            ),
        ],
      ),
    );
  }
}

/// A two-way choice: temperature, distance or time.
class _UnitSettingRow<T> extends StatelessWidget {
  const _UnitSettingRow({
    required this.title,
    required this.segments,
    required this.selected,
    required this.onChanged,
  });

  final String title;
  final List<ButtonSegment<T>> segments;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Row(
        children: [
          Expanded(child: Text(title)),
          SegmentedButton<T>(
            showSelectedIcon: false,
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            segments: segments,
            selected: {selected},
            onSelectionChanged: (selection) => onChanged(selection.first),
          ),
        ],
      ),
    );
  }
}

/// One color in the accent-color grid.
class _AccentColorBlock extends StatelessWidget {
  const _AccentColorBlock({
    required this.colorValue,
    required this.colorNumber,
    required this.isSelected,
    required this.onTap,
  });

  final int colorValue;
  final int colorNumber;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = Color(colorValue);
    final checkColor = color.computeLuminance() > 0.45
        ? Colors.black
        : Colors.white;

    return Semantics(
      label: 'Accent color $colorNumber',
      selected: isSelected,
      button: true,
      child: InkWell(
        onTap: onTap,
        customBorder: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isSelected
                  ? Theme.of(context).colorScheme.onSurface
                  : Colors.transparent,
              width: 3,
            ),
          ),
          child: isSelected
              ? Icon(Icons.check_rounded, color: checkColor, size: 24)
              : null,
        ),
      ),
    );
  }
}
