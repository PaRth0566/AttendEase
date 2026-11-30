import 'package:flutter/material.dart';

/// [showTimePicker] with the dialog pinned in place.
///
/// The app-wide `AppScrollBehavior` makes every scroll view always scrollable
/// (bouncing). Flutter's time picker wraps its body in a horizontal and a
/// vertical scroll view, so with that behavior they grabbed the drag meant for
/// the clock dial and the whole dialog slid left/right/up/down instead of the
/// hand moving. Inside the dialog we fall back to clamping physics, which only
/// scroll when the picker genuinely doesn't fit the screen.
Future<TimeOfDay?> showAppTimePicker({
  required BuildContext context,
  required TimeOfDay initialTime,
  String? helpText,
}) {
  return showTimePicker(
    context: context,
    initialTime: initialTime,
    helpText: helpText,
    builder: (context, child) => ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        physics: const ClampingScrollPhysics(),
        overscroll: false,
      ),
      child: child!,
    ),
  );
}
