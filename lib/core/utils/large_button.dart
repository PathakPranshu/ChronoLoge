import 'package:flutter/material.dart';

class LargeButton extends StatelessWidget {
  const LargeButton({
    super.key,
    required this.onPressed,
    this.onLongPress,
    this.onHover,
    this.onFocusChange,
    this.style,
    this.focusNode,
    this.round = false,
    this.borderRadius,
    this.autofocus = false,
    this.clipBehavior = Clip.none,
    this.statesController,
    required this.child,
  }) : icon = null,
       iconAlignment = IconAlignment.start,
       _isIconButton = false;

  const LargeButton.icon({
    super.key,
    required this.onPressed,
    this.onLongPress,
    this.onHover,
    this.onFocusChange,
    this.style,
    this.focusNode,
    this.round = false,
    this.borderRadius,
    this.autofocus = false,
    this.clipBehavior = Clip.none,
    this.statesController,
    this.icon,
    required Widget label,
    this.iconAlignment = IconAlignment.start,
  }) : child = label,
       _isIconButton = true;

  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onHover;
  final ValueChanged<bool>? onFocusChange;
  final ButtonStyle? style;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool round;
  final BorderRadiusGeometry? borderRadius;
  final Clip clipBehavior;
  final WidgetStatesController? statesController;
  final Widget child;
  final Widget? icon;
  final IconAlignment iconAlignment;
  final bool _isIconButton;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final baseStyle = FilledButton.styleFrom(
      backgroundColor: colorScheme.primary,
      foregroundColor: colorScheme.onPrimary,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      shape: RoundedRectangleBorder(
        borderRadius:
            borderRadius ??
            (round ? BorderRadius.circular(48) : BorderRadius.circular(16)),
      ),
      textStyle: textTheme.bodyLarge,
    );

    ButtonStyle resolvedStyle =
        style != null ? style!.merge(baseStyle) : baseStyle;

    // Preserve base textTheme.bodyLarge properties (e.g. fontSize) when a
    // custom style only overrides part of textStyle (e.g. fontWeight).
    if (style?.textStyle != null && baseStyle.textStyle != null) {
      resolvedStyle = resolvedStyle.copyWith(
        textStyle: WidgetStateProperty.resolveWith((states) {
          final base = baseStyle.textStyle?.resolve(states);
          final custom = style!.textStyle?.resolve(states);
          return base?.merge(custom) ?? custom;
        }),
      );
    }

    if (_isIconButton) {
      return FilledButton.icon(
        onPressed: onPressed,
        onLongPress: onLongPress,
        onHover: onHover,
        onFocusChange: onFocusChange,
        style: resolvedStyle,
        focusNode: focusNode,
        autofocus: autofocus,
        clipBehavior: clipBehavior,
        statesController: statesController,
        icon: icon,
        label: child,
        iconAlignment: iconAlignment,
      );
    }

    return FilledButton(
      onPressed: onPressed,
      onLongPress: onLongPress,
      onHover: onHover,
      onFocusChange: onFocusChange,
      style: resolvedStyle,
      focusNode: focusNode,
      autofocus: autofocus,
      clipBehavior: clipBehavior,
      statesController: statesController,
      child: child,
    );
  }
}