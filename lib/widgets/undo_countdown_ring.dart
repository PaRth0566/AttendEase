import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// A ring that drains over [duration], showing how long Undo remains available.
///
/// A window the user cannot see is a guess. Purely decorative: the SnackBar's
/// own `duration` is what actually closes the bar — this only visualises it.
class UndoCountdownRing extends StatelessWidget {
  const UndoCountdownRing({super.key, required this.duration});

  final Duration duration;

  @override
  Widget build(BuildContext context) {
    const double size = 20;
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color progressColor = isDark
        ? const Color(0xFF62D488)
        : context.appColors.success;
    final Color trackColor = isDark
        ? const Color(0xFF303833)
        : const Color(0xFFD7DED9);
    final Color outlineColor = isDark
        ? const Color(0xFF77827B)
        : const Color(0xFF84928A);

    Widget framed(Widget child) {
      return SizedBox(
        width: size,
        height: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: outlineColor, width: 1),
          ),
          child: Padding(padding: const EdgeInsets.all(2), child: child),
        ),
      );
    }

    // Nothing to watch drain when the OS has "remove animations" on, and a
    // ring frozen at full would misreport the window as untouched.
    if (MediaQuery.of(context).disableAnimations) {
      return framed(Icon(Icons.timer_outlined, size: 13, color: progressColor));
    }

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 1, end: 0),
      duration: duration,
      // Linear on purpose: an eased countdown lies about the time remaining.
      curve: Curves.linear,
      builder: (context, value, child) => framed(
        CircularProgressIndicator(
          value: value,
          strokeWidth: 2,
          backgroundColor: trackColor,
          valueColor: AlwaysStoppedAnimation<Color>(progressColor),
        ),
      ),
    );
  }
}
