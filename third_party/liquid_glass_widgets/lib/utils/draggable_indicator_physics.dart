// Using deprecated Colors.withOpacity for backwards compatibility with
// existing code patterns in the codebase.
// ignore_for_file: deprecated_member_use

// Physics calculations adapted from example code in the liquid_glass_renderer
// package by whynotmake-it team (https://github.com/whynotmake-it/flutter_liquid_glass).
// Used under MIT License.

import 'package:flutter/widgets.dart';

/// Shared physics and animation utilities for draggable indicators.
///
/// This utility class contains common physics calculations used by widgets
/// with draggable indicators.
///
/// Key features:
/// - Rubber band resistance for iOS-style overdrag
/// - Jelly physics for organic squash and stretch animations
/// - Alignment calculations for indicator positioning
/// - Velocity-based snapping for natural gesture handling
class DraggableIndicatorPhysics {
  DraggableIndicatorPhysics._();

  // ===========================================================================
  // Rubber Band Physics
  // ===========================================================================

  /// Applies iOS-style rubber band resistance when dragging beyond edges.
  ///
  /// Values outside the 0-1 range are compressed with decreasing resistance,
  /// creating a "pulling against rubber band" feel.
  ///
  /// Parameters:
  /// - [value]: The normalized drag position (typically 0-1, but can exceed)
  /// - [resistance]: Lower values = more resistance (default: 0.4)
  /// - [maxOverdrag]: Maximum overdrag as fraction of range (default: 0.3)
  ///
  /// Returns: Adjusted value with rubber band resistance applied.
  ///
  /// Example:
  /// ```dart
  /// final adjusted = DraggableIndicatorPhysics.applyRubberBandResistance(1.5);
  /// // Returns approximately 1.2 instead of 1.5
  /// ```
  static double applyRubberBandResistance(
    double value, {
    double resistance = 0.4,
    double maxOverdrag = 0.3,
  }) {
    if (value < 0) {
      // Overdrag to the left
      final overdrag = -value;
      final resistedOverdrag = overdrag * resistance;
      return -resistedOverdrag.clamp(0.0, maxOverdrag);
    } else if (value > 1) {
      // Overdrag to the right
      final overdrag = value - 1;
      final resistedOverdrag = overdrag * resistance;
      return 1 + resistedOverdrag.clamp(0.0, maxOverdrag);
    }

    // Normal range, no resistance
    return value;
  }

  // ===========================================================================
  // Jelly Physics Transform
  // ===========================================================================

  /// Creates a jelly transform matrix based on velocity.
  ///
  /// Applies organic squash and stretch effects that create a satisfying
  /// "jelly" animation:
  /// - Squashes in the direction of movement
  /// - Stretches perpendicular to movement
  /// - Intensity scales with velocity magnitude
  ///
  /// This creates the iOS-style elastic effect seen when dragging indicators.
  ///
  /// Parameters:
  /// - [velocity]: Direction and speed of movement as an Offset
  /// - [maxDistortion]: Maximum distortion factor 0-1 (default: 0.7)
  /// - [velocityScale]: Scale factor for velocity; higher = less
  ///   distortion (default: 1000.0)
  /// - [stretchAlongMotion]: **AttendEase patch.** Swaps which axis squashes
  ///   and which stretches, so the shape elongates along its direction of
  ///   travel instead of across it. Defaults to `false`, i.e. the upstream
  ///   behaviour, so every existing caller is unaffected.
  ///
  /// Returns: A [Matrix4] transform that can be applied to a widget.
  ///
  /// Example:
  /// ```dart
  /// Transform(
  ///   alignment: Alignment.center,
  ///   transform: DraggableIndicatorPhysics.buildJellyTransform(
  ///     velocity: Offset(velocityX, 0),
  ///     maxDistortion: 0.8,
  ///     velocityScale: 10,
  ///   ),
  ///   child: indicator,
  /// )
  /// ```
  static Matrix4 buildJellyTransform({
    required Offset velocity,
    double maxDistortion = 0.7,
    double velocityScale = 1000.0,
    // AttendEase patch: see the doc comment above.
    bool stretchAlongMotion = false,
  }) {
    final speed = velocity.distance;
    if (speed == 0 || !speed.isFinite) {
      // speed == 0: no movement, avoid division by zero.
      // !isFinite: NaN or Infinity from synthetic/custom velocity — fall back
      // to a neutral transform. Keep a sub-pixel translation so the
      // TransformLayer stays mounted and avoids edge-snapping artifacts.
      return Matrix4.identity()..translate(0.0001, 0.0);
    }

    // Normalize velocity direction
    final direction = velocity / speed;

    // Calculate distortion intensity based on speed
    final distortionFactor =
        (speed / velocityScale).clamp(0.0, 1.0) * maxDistortion;

    final double dx = direction.dx.abs();
    final double dy = direction.dy.abs();

    // AttendEase patch: which axis squashes and which stretches.
    //
    // Upstream squashes *along* the direction of movement (0.5) and stretches
    // across it (0.3). For a pill crossing a tab bar that is backwards — a
    // moving object elongates along its path, and pinching it thin across the
    // path reads as the object receding rather than accelerating. On the
    // full-width trip the squash saturates its clamp and takes the pill to
    // 0.6x width, which is enough to look like it left and came back.
    //
    // The patched branch elongates along the path instead, and takes the
    // perpendicular scale as the reciprocal so the shape holds its area.
    // Simply swapping upstream's two coefficients was tried first and is
    // wrong for this shape: -0.5 on the height of a ~50 px pill flattens it to
    // 30 px, at which point the icon it is meant to contain stands proud of it
    // at both edges and the whole thing reads as a stretched band rather than
    // a moving pill. Conserving area is also just what squash-and-stretch is —
    // it is the constraint that keeps the deformation reading as one object.
    final double along = 1.0 + distortionFactor * 0.3;
    final double across = 1.0 / along;

    // Each axis interpolates between neutral and its factor by how much of the
    // motion lies on it, so diagonal velocities blend smoothly instead of
    // snapping between the two cases.
    final scaleX = stretchAlongMotion
        ? (1.0 + dx * (along - 1.0)) * (1.0 + dy * (across - 1.0))
        : (1.0 - dx * distortionFactor * 0.5) *
            (1.0 + dy * distortionFactor * 0.3);
    final scaleY = stretchAlongMotion
        ? (1.0 + dy * (along - 1.0)) * (1.0 + dx * (across - 1.0))
        : (1.0 - dy * distortionFactor * 0.5) *
            (1.0 + dx * distortionFactor * 0.3);

    final matrix = Matrix4.identity()..scale(scaleX, scaleY);
    if (matrix.isIdentity()) {
      // Catch floating-point rounding rendering drops when speed is > 0 but microscopic
      matrix.translate(0.0001, 0.0);
    }
    return matrix;
  }

  /// AttendEase patch: the pill as a drop of water.
  ///
  /// [stretch] is signed, on the same scale as the pill's velocity. Positive
  /// draws the drop out along its path; negative, which is the backswing of the
  /// spring feeding it, piles it up tall and narrow. Its area never changes.
  static Matrix4 buildDropTransform(double stretch) {
    final double amount =
        stretch.isFinite ? (stretch / 10).clamp(-0.8, 0.8) : 0.0;
    final double along = 1.0 + amount * 0.33;
    return Matrix4.diagonal3Values(along, 1.0 / along, 1)
      ..setEntry(0, 3, 0.0001); // Keeps the TransformLayer mounted at rest.
  }

  // ===========================================================================
  // Alignment Calculations
  // ===========================================================================

  /// Converts an item index to horizontal alignment (-1 to 1).
  ///
  /// Used to position the indicator at the correct location for a given item.
  ///
  /// Parameters:
  /// - [index]: The item index (0-based)
  /// - [itemCount]: Total number of items
  ///
  /// Returns: Alignment value from -1 (leftmost) to 1 (rightmost).
  ///
  /// Example:
  /// ```dart
  /// // For 3 items (indices 0, 1, 2):
  /// computeAlignment(0, 3) // Returns -1.0 (left)
  /// computeAlignment(1, 3) // Returns  0.0 (center)
  /// computeAlignment(2, 3) // Returns  1.0 (right)
  /// ```
  static double computeAlignment(int index, int itemCount) {
    final relativeIndex = (index / (itemCount - 1)).clamp(0.0, 1.0);
    return (relativeIndex * 2) - 1;
  }

  /// Converts a global drag position to horizontal alignment (-1 to 1).
  ///
  /// Applies rubber band resistance when dragging beyond edges.
  ///
  /// Parameters:
  /// - [globalPosition]: The global position from drag details
  /// - [context]: Build context to find the render box
  /// - [itemCount]: Total number of items
  ///
  /// Returns: Alignment value with rubber band resistance applied.
  static double getAlignmentFromGlobalPosition(
    Offset globalPosition,
    BuildContext context,
    int itemCount,
  ) {
    final box = context.findRenderObject()! as RenderBox;
    final localPosition = box.globalToLocal(globalPosition);

    // Calculate the effective draggable range
    final indicatorWidth = 1.0 / itemCount;
    final draggableRange = 1.0 - indicatorWidth;
    final padding = indicatorWidth / 2;

    // Map drag position to 0-1 range
    final rawRelativeX = (localPosition.dx / box.size.width).clamp(0.0, 1.0);
    final normalizedX = (rawRelativeX - padding) / draggableRange;

    // Apply rubber band resistance for overdrag
    final adjustedRelativeX = applyRubberBandResistance(normalizedX);

    // Convert to -1 to 1 range
    return (adjustedRelativeX * 2) - 1;
  }

  // ===========================================================================
  // Velocity-Based Snapping
  // ===========================================================================

  /// Computes the target item index based on drag position and velocity.
  ///
  /// Uses velocity-based snapping for iOS-style flick gestures:
  /// - High velocity: Project forward and snap to the projected item
  /// - Low velocity: Snap to nearest item
  ///
  /// This creates the satisfying "flick to jump" behavior seen in iOS.
  ///
  /// Parameters:
  /// - [currentRelativeX]: Current position in 0-1 range
  /// - [velocityX]: Horizontal velocity in relative units
  /// - [itemWidth]: Width of each item as a fraction (1 / itemCount)
  /// - [itemCount]: Total number of items
  /// - [velocityThreshold]: Velocity threshold for flick detection
  ///   (default: 0.5)
  /// - [projectionTime]: Time to project velocity forward in seconds
  ///   (default: 0.3)
  ///
  /// Returns: The target item index (0-based).
  ///
  /// Example:
  /// ```dart
  /// final targetIndex = DraggableIndicatorPhysics.computeTargetIndex(
  ///   currentRelativeX: 0.4,
  ///   velocityX: 2.0, // Fast swipe right
  ///   itemWidth: 1.0 / 3,
  ///   itemCount: 3,
  /// );
  /// // Returns 2 (jumped to last item due to high velocity)
  /// ```
  static int computeTargetIndex({
    required double currentRelativeX,
    required double velocityX,
    required double itemWidth,
    required int itemCount,
    double velocityThreshold = 0.5,
    double projectionTime = 0.3,
  }) {
    // Handle overdrag scenarios
    if (currentRelativeX < 0) return 0;
    if (currentRelativeX > 1) return itemCount - 1;

    // Guard against NaN / Infinity from synthetic or injected velocity values.
    // Fall through to nearest-item snap rather than projecting an invalid position.
    final safeVelocityX = velocityX.isFinite ? velocityX : 0.0;

    if (safeVelocityX.abs() > velocityThreshold) {
      // High velocity - project where we would end up
      final projectedX =
          (currentRelativeX + safeVelocityX * projectionTime).clamp(0.0, 1.0);
      var targetIndex =
          (projectedX / itemWidth).round().clamp(0, itemCount - 1);

      // Ensure we move at least one item with strong velocity
      final currentIndex =
          (currentRelativeX / itemWidth).round().clamp(0, itemCount - 1);

      if (safeVelocityX > velocityThreshold &&
          targetIndex <= currentIndex &&
          currentIndex < itemCount - 1) {
        targetIndex = currentIndex + 1;
      } else if (safeVelocityX < -velocityThreshold &&
          targetIndex >= currentIndex &&
          currentIndex > 0) {
        targetIndex = currentIndex - 1;
      }

      return targetIndex;
    }

    // Low velocity - snap to nearest
    return (currentRelativeX / itemWidth).round().clamp(0, itemCount - 1);
  }
}
