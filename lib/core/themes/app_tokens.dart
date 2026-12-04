import 'package:flutter/widgets.dart';

/// The app's spacing scale. Use these instead of hand-picked numbers so every
/// screen keeps the same rhythm.
abstract final class AppSpacing {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;

  /// Space around the content of a full page.
  static const EdgeInsets page = EdgeInsets.fromLTRB(xl, sm, xl, xxxl);

  /// Space inside a card or section bubble.
  static const EdgeInsets card = EdgeInsets.all(lg);

  /// Gap between neighbouring cards; also the default card margin.
  static const double cardGap = md;

  /// Gap between fields, text and buttons inside a section.
  static const double field = md;

  /// Space above a group heading such as "Privacy & data".
  static const double groupTop = lg;
}

/// Corner radii, from small badges to large banners.
abstract final class AppRadius {
  static const double sm = 10;
  static const double md = 16;
  static const double lg = 18;
  static const double xl = 24;
}

/// Fixed sizes shared by controls.
abstract final class AppSizes {
  /// Height of every full-width or primary button.
  static const double button = 48;

  /// The rounded square holding an icon on a navigation row.
  static const double iconBadge = 34;
}
