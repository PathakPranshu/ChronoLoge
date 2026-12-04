import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_tokens.dart';

export 'app_tokens.dart';

/// Creates the light and dark Material themes from the selected accent color.
abstract final class AppTheme {
  static String? get systemFont => switch (defaultTargetPlatform) {
    TargetPlatform.android => 'sans-serif',
    TargetPlatform.iOS || TargetPlatform.macOS => 'CupertinoSystemText',
    _ => null,
  };
  static ThemeData light(Color accentColor, {String? fontFamily}) {
    return _build(accentColor, Brightness.light, fontFamily);
  }

  static ThemeData dark(Color accentColor, {String? fontFamily}) {
    return _build(accentColor, Brightness.dark, fontFamily);
  }

  static ThemeData _build(
    Color accentColor,
    Brightness brightness,
    String? fontFamily,
  ) {
    final isDark = brightness == Brightness.dark;
    final seededScheme = ColorScheme.fromSeed(
      seedColor: accentColor,
      brightness: brightness,
      dynamicSchemeVariant: DynamicSchemeVariant.vibrant,
      contrastLevel: 0.05,
    );
    final colorScheme = seededScheme.copyWith(
      surface: isDark ? const Color(0xff101513) : const Color(0xfffaf9f5),
      surfaceDim: isDark ? const Color(0xff0a0a0a) : const Color(0xffdedede),
      surfaceBright: isDark ? const Color(0xff242424) : Colors.white,
      surfaceContainerLowest: isDark ? Colors.black : Colors.white,
      surfaceContainerLow: isDark
          ? const Color(0xff1a201d)
          : const Color(0xffffffff),
      surfaceContainer: isDark
          ? const Color(0xff222a26)
          : const Color(0xffefeee8),
      surfaceContainerHigh: isDark
          ? const Color(0xff2a322d)
          : const Color(0xffedede7),
      surfaceContainerHighest: isDark
          ? const Color(0xff354039)
          : const Color(0xffe3e5db),
      onSurface: isDark ? const Color(0xfff3f3e9) : const Color(0xff202b25),
      onSurfaceVariant: isDark
          ? const Color(0xffb9c3b9)
          : const Color(0xff505b52),
      outline: isDark ? const Color(0xff8a8a8a) : const Color(0xff747474),
      outlineVariant: isDark
          ? const Color(0xff37423b)
          : const Color(0xffdadfd4),
      inverseSurface: isDark ? Colors.white : Colors.black,
      onInverseSurface: isDark ? Colors.black : Colors.white,
    );
    final baseTheme = ThemeData(
      fontFamily: fontFamily ?? systemFont,
      colorScheme: colorScheme,
      useMaterial3: true,
    );

    final text = baseTheme.textTheme;
    TextStyle? heading(TextStyle? style, double tracking) => style?.copyWith(
      letterSpacing: tracking,
      fontWeight: FontWeight.w500,
      height: 1.14,
    );
    // One shape and size for every primary, tonal and outlined button.
    const buttonPadding = EdgeInsets.symmetric(
      horizontal: AppSpacing.xl,
      vertical: AppSpacing.lg,
    );
    const buttonSize = Size(64, AppSizes.button);
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.lg),
    );
    // Text roles (see core/widgets/app_layout.dart):
    //   displaySmall  page headings      titleLarge   group headings
    //   titleMedium   bubble/card titles bodyMedium   regular text
    return baseTheme.copyWith(
      textTheme: text.copyWith(
        displaySmall: heading(text.displaySmall, -1.5),
        headlineLarge: heading(text.headlineLarge, -1),
        headlineMedium: heading(text.headlineMedium, -.8),
        titleLarge: heading(text.titleLarge, -.45),
        titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colorScheme.primary,
        foregroundColor: colorScheme.onPrimary,
        elevation: 2,
        shape: const StadiumBorder(),
      ),
      scaffoldBackgroundColor: colorScheme.surface,
      appBarTheme: AppBarTheme(
        systemOverlayStyle: isDark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        backgroundColor: Colors.transparent,
        foregroundColor: colorScheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: colorScheme.surfaceContainerLow,
        elevation: 0,
        margin: const EdgeInsets.only(bottom: AppSpacing.cardGap),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: .7),
          ),
        ),
      ),
      // Rows in settings and lists get the same breathing room everywhere.
      listTileTheme: const ListTileThemeData(
        minVerticalPadding: AppSpacing.md,
        contentPadding: EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: colorScheme.surface,
        indicatorColor: colorScheme.primaryContainer,
        elevation: 0,
        height: 66,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          return IconThemeData(
            color: states.contains(WidgetState.selected)
                ? colorScheme.onPrimaryContainer
                : colorScheme.onSurfaceVariant,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          return baseTheme.textTheme.labelMedium?.copyWith(
            color: states.contains(WidgetState.selected)
                ? colorScheme.primary
                : colorScheme.onSurfaceVariant,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w500,
          );
        }),
      ),
      searchBarTheme: SearchBarThemeData(
        backgroundColor: WidgetStatePropertyAll(
          colorScheme.surfaceContainerLow,
        ),
        side: WidgetStatePropertyAll(
          BorderSide(color: colorScheme.outlineVariant),
        ),
        elevation: const WidgetStatePropertyAll(0),
        hintStyle: WidgetStatePropertyAll(
          baseTheme.textTheme.bodyLarge?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.xl),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: colorScheme.surfaceContainerHigh,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          borderSide: BorderSide(color: colorScheme.primary, width: 2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          padding: buttonPadding,
          minimumSize: buttonSize,
          shape: buttonShape,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          padding: buttonPadding,
          minimumSize: buttonSize,
          shape: buttonShape,
          side: BorderSide(color: colorScheme.outline),
        ),
      ),
      chipTheme: baseTheme.chipTheme.copyWith(
        backgroundColor: colorScheme.surfaceContainer,
        selectedColor: colorScheme.secondaryContainer,
        side: BorderSide(color: colorScheme.outlineVariant),
        padding: const EdgeInsets.all(AppSpacing.sm),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          return states.contains(WidgetState.selected)
              ? colorScheme.onPrimary
              : colorScheme.outline;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          return states.contains(WidgetState.selected)
              ? colorScheme.primary
              : colorScheme.surfaceContainerHighest;
        }),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      dividerTheme: DividerThemeData(
        color: colorScheme.outlineVariant,
        space: 1,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: colorScheme.inverseSurface,
        contentTextStyle: text.bodyMedium?.copyWith(
          color: colorScheme.onInverseSurface,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
      ),
    );
  }
}
