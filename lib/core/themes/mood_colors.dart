import 'package:flutter/material.dart';

@immutable
class MoodColorSet {
  const MoodColorSet({
    required this.iconColor,
    required this.backgroundColor,
    required this.glowColor,
  });

  final Color iconColor;

  final Color backgroundColor;

  // Soft radial glow in the background for Mood selector, and diary screen
  final Color glowColor;

  static MoodColorSet lerp(MoodColorSet a, MoodColorSet b, double t) {
    return MoodColorSet(
      iconColor: Color.lerp(a.iconColor, b.iconColor, t)!,
      backgroundColor: Color.lerp(a.backgroundColor, b.backgroundColor, t)!,
      glowColor: Color.lerp(a.glowColor, b.glowColor, t)!,
    );
  }
}

@immutable
class MoodColors extends ThemeExtension<MoodColors> {
  const MoodColors({
    required this.low,
    required this.sad,
    required this.neutral,
    required this.happy,
    required this.overjoyed,
  });

  final MoodColorSet low;
  final MoodColorSet sad;
  final MoodColorSet neutral;
  final MoodColorSet happy;
  final MoodColorSet overjoyed;

  List<MoodColorSet> get values => [low, sad, neutral, happy, overjoyed];

  MoodColorSet byIndex(int index) => values[index.clamp(0, values.length - 1)];

  MoodColorSet byKey(String key) {
    switch (key) {
      case "low":
        return low;
      case "sad":
        return sad;
      case "happy":
        return happy;
      case "overjoyed":
      case "great":
        return overjoyed;
      case "neutral":
      case "okay":
      default:
        return neutral;
    }
  }

  static const MoodColors light = MoodColors(
    low: MoodColorSet(
      iconColor: Color(0xff420367),
      backgroundColor: Color(0xffCC81F7),
      glowColor: Color(0xffE2B1FF),
    ),
    sad: MoodColorSet(
      iconColor: Color(0xff723601),
      backgroundColor: Color(0xffFF9142),
      glowColor: Color.fromARGB(255, 255, 197, 168),
    ),
    neutral: MoodColorSet(
      iconColor: Color(0xff432503),
      backgroundColor: Color(0xffCCA563),
      glowColor: Color.fromARGB(255, 246, 215, 163),
    ),
    happy: MoodColorSet(
      iconColor: Color(0xff673D03),
      backgroundColor: Color(0xffffc234),
      glowColor: Color(0xffFFE8B1),
    ),
    overjoyed: MoodColorSet(
      iconColor: Color(0xff1f4303),
      backgroundColor: Color(0xff91CD63),
      glowColor: Color.fromARGB(255, 219, 252, 194),
    ),
  );

  static const MoodColors dark = MoodColors(
    low: MoodColorSet(
      iconColor: Color(0xff420367),
      backgroundColor: Color(0xffCC81F7),
      glowColor: Color(0xff3B005D),
    ),
    sad: MoodColorSet(
      iconColor: Color(0xff723601),
      backgroundColor: Color(0xffFF9142),
      glowColor: Color(0xff5D2700),
    ),
    neutral: MoodColorSet(
      iconColor: Color(0xff432503),
      backgroundColor: Color(0xffCCA563),
      glowColor: Color(0xff5D3B00),
    ),
    happy: MoodColorSet(
      iconColor: Color(0xff673D03),
      backgroundColor: Color(0xffffc234),
      glowColor: Color.fromARGB(255, 163, 114, 0),
    ),
    overjoyed: MoodColorSet(
      iconColor: Color(0xff1f4303),
      backgroundColor: Color(0xff91CD63),
      glowColor: Color(0xff285D00)
      ));

  static MoodColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<MoodColors>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  ThemeExtension<MoodColors> copyWith({
    MoodColorSet? low,
    MoodColorSet? sad,
    MoodColorSet? neutral,
    MoodColorSet? happy,
    MoodColorSet? overjoyed,
  }) {
    return MoodColors(
      low: low ?? this.low,
      sad: sad ?? this.sad,
      neutral: neutral ?? this.neutral,
      happy: happy ?? this.neutral,
      overjoyed: overjoyed ?? this.neutral,
    );
  }

  @override
  ThemeExtension<MoodColors> lerp(
    covariant ThemeExtension<MoodColors>? other,
    double t,
  ) {
    if (other is! MoodColors) return this;
    return MoodColors(
      low: MoodColorSet.lerp(low, other.low, t),
      sad: MoodColorSet.lerp(sad, other.sad, t),
      neutral: MoodColorSet.lerp(neutral, other.neutral, t),
      happy: MoodColorSet.lerp(happy, other.happy, t),
      overjoyed: MoodColorSet.lerp(overjoyed, other.overjoyed, t),
    );
  }
}
