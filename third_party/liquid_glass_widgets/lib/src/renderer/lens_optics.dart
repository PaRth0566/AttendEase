// AttendEase addition — see README.attendease.md ("The lens").

import 'package:equatable/equatable.dart';

/// How a piece of glass bends and catches light at its edge.
///
/// Set it on `LiquidGlassSettings.optics` to replace the renderer's own
/// refraction and edge lighting. That model displaces the page by up to a
/// hundred pixels at the rim, so the edge shows a second copy of something else.
/// This one bends the page by a few, in order, so shapes stretch toward the rim
/// and stay whole.
///
/// Lengths are in logical pixels. Only the Impeller renderer reads this.
class LensOptics with Equatable {
  const LensOptics({
    required this.bend,
    this.dispersion = 0.25,
    this.rim = 0.8,
    this.rimWidth = 1.1,
    this.iridescence = 0.2,
    this.shade = 0.1,
    this.bounce = 0.2,
  });

  /// How far the page is pulled in at the very edge. Past half of the glass's
  /// `thickness`, the edge starts to mirror what is inside it.
  final double bend;

  /// How far red and blue part from green, as a share of [bend].
  final double dispersion;

  /// Brightness of the lit line around the edge, from 0 to 1.
  final double rim;
  final double rimWidth;

  /// How much colour that line carries.
  final double iridescence;

  /// Darkening just inside the line. It is what shows clear glass on white.
  final double shade;

  /// Light pooling inside the edge that faces away from the light.
  final double bounce;

  static LensOptics? lerp(LensOptics? a, LensOptics? b, double t) {
    if (a == null || b == null) return t < 0.5 ? a : b;
    double mix(double x, double y) => x + (y - x) * t;
    return LensOptics(
      bend: mix(a.bend, b.bend),
      dispersion: mix(a.dispersion, b.dispersion),
      rim: mix(a.rim, b.rim),
      rimWidth: mix(a.rimWidth, b.rimWidth),
      iridescence: mix(a.iridescence, b.iridescence),
      shade: mix(a.shade, b.shade),
      bounce: mix(a.bounce, b.bounce),
    );
  }

  @override
  List<Object?> get props => [
        bend,
        dispersion,
        rim,
        rimWidth,
        iridescence,
        shade,
        bounce,
      ];
}
