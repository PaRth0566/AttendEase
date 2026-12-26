import 'package:flutter/material.dart';

import '../theme/app_dimens.dart';
import '../theme/app_motion.dart';
import 'glass_tip.dart';

/// Which edge faces the anchor: the top of a bubble that hangs below it, or the
/// bottom of one that sits above it.
enum BeakSide { top, bottom }

/// A short message in the same capsule of glass as the graphs' tooltips.
///
/// It has no beak of its own. It swells out of the point where one would be, so
/// it still shows what it belongs to.
///
/// With a [width] the message wraps inside it. Without one the bubble is as wide
/// as its message, up to what the parent allows.
class BeakBubble extends StatelessWidget {
  const BeakBubble({
    super.key,
    required this.beakCenterX,
    required this.message,
    this.width,
    this.beakSide = BeakSide.top,
  });

  /// Where it points, measured from the bubble's left edge. Callers compute this
  /// *after* clamping the bubble on-screen, so it stays on the anchor even when
  /// the body has been pushed sideways.
  final double beakCenterX;

  final String message;

  /// Fixed width, or null to size to the message.
  final double? width;

  final BeakSide beakSide;

  /// Padding between the capsule's edge and the message. The sides have to clear
  /// the round ends.
  ///
  /// Public because `BeakTooltip` measures the message before laying the bubble
  /// out, and has to do it with the same padding and style.
  static const double horizontalPadding = AppDimens.space20;
  static const double verticalPadding = AppDimens.space10;

  /// The message's text style: that of the graphs' tooltips, a size up.
  static TextStyle textStyle(BuildContext context) =>
      GlassTip.textStyle(context).copyWith(
        fontSize: 13,
        // The bubble opens in the overlay, outside any page, where Flutter
        // underlines text in yellow unless told not to.
        decoration: TextDecoration.none,
      );

  @override
  Widget build(BuildContext context) {
    final bool onTop = beakSide == BeakSide.top;
    final Widget words = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: horizontalPadding,
        vertical: verticalPadding,
      ),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: textStyle(context),
      ),
    );

    return TweenAnimationBuilder<double>(
      duration: AppMotion.duration(context, AppMotion.emphasized),
      curve: Curves.easeOutBack,
      tween: Tween<double>(begin: 0.3, end: 1),
      builder: (context, shown, _) {
        // Scaled, never faded: glass inside a fade has no page to bend.
        final Widget pane = LiquidPane(
          child: Opacity(
            opacity: ((shown - 0.3) / 0.5).clamp(0.0, 1.0),
            child: words,
          ),
        );
        return Transform.scale(
          scale: shown,
          alignment: onTop ? Alignment.topLeft : Alignment.bottomLeft,
          origin: Offset(beakCenterX, 0),
          child: width == null
              ? IntrinsicWidth(child: pane)
              : SizedBox(width: width, child: pane),
        );
      },
    );
  }
}
