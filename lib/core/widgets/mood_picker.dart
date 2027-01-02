import 'package:flutter/material.dart';

import '../themes/app_tokens.dart';
import '../utils/display_helpers.dart';

/// A small popup that lets the user choose one of the supported moods.
class MoodPicker extends StatefulWidget {
  const MoodPicker({
    required this.selectedMood,
    required this.onSelected,
    super.key,
  });

  final String selectedMood;
  final ValueChanged<String> onSelected;

  @override
  State<MoodPicker> createState() => _MoodPickerState();
}

class _MoodPickerState extends State<MoodPicker> {
  final MenuController _menu = MenuController();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return MenuAnchor(
      controller: _menu,
      alignmentOffset: const Offset(-144, 6),
      menuChildren: [
        Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: SizedBox(
            width: 168,
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final MapEntry(key: mood, value: emoji)
                    in moodEmojis.entries)
                  Tooltip(
                    message: mood,
                    child: Semantics(
                      label: mood,
                      selected: widget.selectedMood == mood,
                      button: true,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          widget.onSelected(mood);
                          _menu.close();
                        },
                        child: Container(
                          width: 48,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: widget.selectedMood == mood
                                ? colors.secondaryContainer
                                : null,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            emoji,
                            style: const TextStyle(fontSize: 24),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
      builder: (context, controller, child) => IconButton.filledTonal(
        tooltip: 'Choose mood',
        onPressed: () {
          if (controller.isOpen) {
            controller.close();
          } else {
            controller.open();
          }
        },
        // Same 24 px square as the icons on the buttons beside it, so the
        // button stays a circle; emoji text is taller than its font size.
        icon: SizedBox.square(
          dimension: 24,
          child: FittedBox(
            child: Text(
              moodEmoji(widget.selectedMood) ?? '🙂',
              style: const TextStyle(fontSize: 22, height: 1),
            ),
          ),
        ),
      ),
    );
  }
}
