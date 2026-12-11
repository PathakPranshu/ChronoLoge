import 'package:chronologe/core/themes/mood_colors.dart';
import 'package:flutter/material.dart';

enum DiaryMood {
  low(
    storageKey: "low",
    label: "Low",
    feelingPhrase: "I feel low.",
    iconAsset: "assets/icons/mood_low.svg",
    pillIconAsset: "assets/icons/mood_low_pill.svg",
  ),
  sad(
    storageKey: "sad",
    label: "Sad",
    feelingPhrase: "I feel sad.",
    iconAsset: "assets/icons/mood_sad.svg",
    pillIconAsset: "assets/icons/mood_sad_pill.svg",
  ),
  neutral(
    storageKey: "neutral",
    label: "Neutral",
    feelingPhrase: "I feel okay.",
    iconAsset: "assets/icons/mood_neutral.svg",
    pillIconAsset: "assets/icons/mood_neutral_pill.svg",
  ),
  happy(
    storageKey: "happy",
    label: "Happy",
    feelingPhrase: "I feel happy.",
    iconAsset: "assets/icons/mood_happy.svg",
    pillIconAsset: "assets/icons/mood_happy_pill.svg",
  ),
  overjoyed(
    storageKey: "overjoyed",
    label: "Overjoyed",
    feelingPhrase: "I feel overjoyed.",
    iconAsset: "assets/icons/mood_overjoyed.svg",
    pillIconAsset: "assets/icons/mood_overjoyed_pill.svg",
  );

  const DiaryMood({
    required this.storageKey,
    required this.label,
    required this.feelingPhrase,
    required this.iconAsset,
    required this.pillIconAsset,
  });

  final String storageKey;
  final String label;
  final String feelingPhrase;
  final String iconAsset;
  final String pillIconAsset;

  MoodColorSet colorsOf(BuildContext context) {
    return MoodColors.of(context).byIndex(index);
  }

  static DiaryMood fromStorageKey(String? key) {
    final normalized = key?.trim().toLowerCase();
    if (normalized == "great") {
      return DiaryMood.overjoyed;
    }
    return DiaryMood.values.firstWhere(
      (mood) => mood.storageKey == normalized,
      orElse: () => DiaryMood.neutral,
    );
  }
}
