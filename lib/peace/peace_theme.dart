import 'package:material_ui/material_ui.dart';

/// Unified Material 3 design tokens for PiliPeace.
///
/// Motion curves & durations follow official Material Design 3 specs:
/// https://m3.material.io/styles/motion/easing-and-duration/tokens-specs
abstract final class PeaceTheme {
  // Motion curves (M3 Emphasized & Standard sets)
  static const Curve emphasizedCurve = Curves.easeInOutCubicEmphasized;
  static const Curve emphasizedDecelerate = Cubic(0.05, 0.7, 0.1, 1.0);
  static const Curve emphasizedAccelerate = Cubic(0.3, 0.0, 0.8, 0.15);
  static const Curve standardCurve = Cubic(0.2, 0.0, 0.0, 1.0);

  // Motion durations (M3 duration tokens)
  static const Duration shortDuration = Duration(milliseconds: 200); // short4
  static const Duration mediumDuration = Duration(milliseconds: 300); // medium2
  static const Duration longDuration = Duration(milliseconds: 400); // medium4
  static const Duration extraLongDuration = Duration(milliseconds: 500); // long2

  // Shape radii (M3 shape scale)
  static const double radiusSm = 8.0;
  static const double radiusMd = 12.0;
  static const double radiusCard = 16.0;
  static const double radiusSheet = 24.0;
  static const double radiusDialog = 28.0;

  static const BorderRadius cardBorderRadius = BorderRadius.all(
    Radius.circular(radiusCard),
  );
  static const BorderRadius dialogBorderRadius = BorderRadius.all(
    Radius.circular(radiusDialog),
  );
  static const BorderRadius sheetBorderRadius = BorderRadius.vertical(
    top: Radius.circular(radiusSheet),
  );
  static const BorderRadius menuBorderRadius = BorderRadius.all(
    Radius.circular(radiusMd),
  );
  static const BorderRadius chipBorderRadius = BorderRadius.all(
    Radius.circular(radiusMd),
  );

  // Spacing scale (4dp grid)
  static const double spaceXs = 4.0;
  static const double spaceSm = 8.0;
  static const double spaceMd = 12.0;
  static const double spaceLg = 16.0;
  static const double spaceXl = 24.0;
}
