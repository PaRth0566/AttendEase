import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/battery_settings.dart';

/// The one-time pop-up, on the first open of the app, asking the student to
/// set AttendEase's battery use to "Unrestricted" — without it Android delays
/// or stops the nightly SAP fetch and the refresh on open.
///
/// Shown once per install, and only on Android while the app is still
/// battery-optimized. Later reminders are the warning card in Settings →
/// Auto-Refresh ([BatteryUnrestrictedNotice]).
class BatteryPrompt {
  BatteryPrompt._();

  static const String _shownKey = 'battery_prompt_shown';

  /// Shows the pop-up if it is due; completes when it has been answered (or
  /// straight away when it isn't due).
  static Future<void> maybeShow(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_shownKey) ?? false) return;
    if (await BatterySettings.isUnrestricted()) {
      await prefs.setBool(_shownKey, true);
      return;
    }
    if (!context.mounted) return;
    // Marked before showing: whatever happens (dismissed, app killed while
    // in Settings), it never pops up a second time.
    await prefs.setBool(_shownKey, true);
    if (!context.mounted) return;
    final open = await showDialog<bool>(
      context: context,
      builder: (context) => const _BatteryPromptDialog(),
    );
    if (open ?? false) {
      final opened = await BatterySettings.openAppSettings();
      if (!opened && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Open Settings → Apps → AttendEase → Battery and choose Unrestricted.'),
        ));
      }
    }
  }
}

class _BatteryPromptDialog extends StatelessWidget {
  const _BatteryPromptDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      icon: Icon(Icons.battery_charging_full_rounded, color: theme.colorScheme.primary),
      title: const Text('Let AttendEase run in the background'),
      content: const Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Android\'s battery saving can delay or stop the nightly fetch '
            'from SAP, so your attendance and its notification come late.',
          ),
          SizedBox(height: 12),
          Text(
            'On the next screen, tap Battery and choose “Unrestricted”. '
            'AttendEase only wakes up once a night, for a few seconds.',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Not now'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Open settings'),
        ),
      ],
    );
  }
}
