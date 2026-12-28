import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'web_links.dart';
import 'web_platform.dart';
import 'web_ui.dart';

const _snoozeKey = 'web_android_prompt_dismissed_at';
const _snooze = Duration(days: 7);

/// Shown at most once per page load, whichever web screen opens first.
bool _shownThisVisit = false;

/// On an Android browser, offers the Play Store app in a bottom sheet.
///
/// Waits a beat so the page paints first, and stays quiet for a week after
/// "Continue in browser".
Future<void> maybePromptAndroidApp(BuildContext context) async {
  if (_shownThisVisit || !isAndroidBrowser()) return;
  _shownThisVisit = true;
  try {
    final prefs = await SharedPreferences.getInstance();
    final last = prefs.getInt(_snoozeKey);
    if (last != null &&
        DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(last)) <
            _snooze) {
      return;
    }
  } catch (_) {
    // Storage blocked: prompting once per visit is still fine.
  }
  await Future<void>.delayed(const Duration(milliseconds: 900));
  if (!context.mounted ||
      ModalRoute.of(context)?.isCurrent == false ||
      MediaQuery.viewInsetsOf(context).bottom > 0) {
    return;
  }

  final installed = await showWebSheet<bool>(
    context: context,
    builder: (ctx) {
      final p = WebPalette.of(ctx);
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                'AttendEase for Android',
                style: display(24, p.ink, weight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Mark attendance every day, open reports straight from the SAP '
              'portal, and keep your data synced. Free on Google Play.',
              style: sans(14.5, p.muted, height: 1.55),
            ),
            const SizedBox(height: 22),
            WebButton(
              label: 'Get it on Google Play',
              leading: GooglePlayIcon(size: 18, color: p.onAccent),
              onPressed: () => Navigator.of(ctx).pop(true),
            ),
            const SizedBox(height: 8),
            WebButton.secondary(
              label: 'Continue in browser',
              onPressed: () => Navigator.of(ctx).pop(false),
            ),
          ],
        ),
      );
    },
  );

  if (installed == true) {
    await openExternal(kPlayUrl);
    return;
  }
  // Dismissed (button, swipe or tap outside): snooze for a week.
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_snoozeKey, DateTime.now().millisecondsSinceEpoch);
  } catch (_) {}
}
