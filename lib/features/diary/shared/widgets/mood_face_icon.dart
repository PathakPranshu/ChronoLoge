import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../data/models/diary_mood.dart';

class MoodFaceIcon extends StatelessWidget {
  const MoodFaceIcon({
    super.key,
    required this.mood,
    this.size = 164,
    this.showCircle = true,
    this.usePillIcon = false,
    this.iconColorOverride,
    this.backgroundColorOverride,
    this.iconPadding = EdgeInsets.zero,
  });

  final DiaryMood mood;
  final double size;

  final bool showCircle;

  /// Uses the small/simplified SVG variant designed for the pill bar.
  final bool usePillIcon;

  /// Optional override for the SVG tint color.
  final Color? iconColorOverride;

  /// Optional override for the circular badge background color.
  final Color? backgroundColorOverride;

  /// Optional inner padding if your SVGs are tightly cropped to the edges.
  final EdgeInsetsGeometry iconPadding;

  @override
  Widget build(BuildContext context) {
    final moodColors = mood.colorsOf(context);
    final assetPath = usePillIcon ? mood.pillIconAsset : mood.iconAsset;
    final tintColor = iconColorOverride ?? moodColors.iconColor;

    final svgIcon = SvgPicture.asset(
      assetPath,
      width: size,
      height: size,
      fit: BoxFit.contain,
      colorFilter: ColorFilter.mode(tintColor, BlendMode.srcIn),
    );

    if (!showCircle) {
      return SizedBox(
        width: size,
        height: size,
        child: Padding(padding: iconPadding, child: svgIcon),
      );
    }

    return Container(
      width: size,
      height: size,
      padding: iconPadding,
      decoration: BoxDecoration(
        color: backgroundColorOverride ?? moodColors.backgroundColor,
        shape: BoxShape.circle,
      ),
      child: svgIcon,
    );
  }
}
