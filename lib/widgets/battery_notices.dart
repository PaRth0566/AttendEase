import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/battery_settings.dart';
import '../services/sounds.dart';
import '../theme/app_colors.dart';
import '../theme/app_dimens.dart';
import 'app_overlays.dart';
import '../theme/glass_surface.dart';
import 'app_buttons.dart';
import '../theme/glass_button.dart';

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
    Sounds.notify();
    final open = await showAppDialog<bool>(
      context: context,
      builder: (context) => const _BatteryPromptDialog(),
    );
    if (open == true && context.mounted) await _openBatterySettings(context);
  }
}

class _BatteryPromptDialog extends StatelessWidget {
  const _BatteryPromptDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      icon: Icon(
        Icons.battery_charging_full_rounded,
        color: theme.colorScheme.primary,
      ),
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
      actions: dialogActions([
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Not now'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Open settings'),
        ),
      ]),
    );
  }
}

/// A warning, shown only while AttendEase is battery-optimized, that the
/// nightly fetch may run late or not at all — with a button to App info, where
/// Battery → Unrestricted fixes it. Re-checks when the student comes back
/// from Android's settings, and disappears once it's set.
class BatteryUnrestrictedNotice extends StatefulWidget {
  const BatteryUnrestrictedNotice({super.key});

  @override
  State<BatteryUnrestrictedNotice> createState() =>
      _BatteryUnrestrictedNoticeState();
}

class _BatteryUnrestrictedNoticeState extends State<BatteryUnrestrictedNotice>
    with WidgetsBindingObserver {
  bool? _unrestricted;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from App info: the student may have just changed it.
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final ok = await BatterySettings.isUnrestricted();
    if (mounted) setState(() => _unrestricted = ok);
  }

  @override
  Widget build(BuildContext context) {
    if (_unrestricted != false) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final warning = theme.extension<AppColors>()?.warning ?? Colors.orange;
    return Container(
      margin: const EdgeInsets.only(top: AppDimens.space8),
      padding: const EdgeInsets.fromLTRB(
        AppDimens.space12,
        AppDimens.space12,
        AppDimens.space12,
        AppDimens.space12,
      ),
      decoration: Glass.tinted(warning, radius: AppDimens.radiusMd),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.battery_alert_rounded, color: warning, size: 20),
              const SizedBox(width: AppDimens.space8),
              Expanded(
                child: Text(
                  'Battery saving can delay or stop the nightly fetch. Set '
                  'AttendEase\'s battery use to “Unrestricted” so it runs on time.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppDimens.space8),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton(
              style: GlassButtons.small(theme.brightness),
              onPressed: () => _openBatterySettings(context),
              child: const Text('Open battery settings'),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _openBatterySettings(BuildContext context) async {
  final opened = await BatterySettings.openAppSettings();
  if (opened || !context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text(
        'Open Settings → Apps → AttendEase → Battery and choose Unrestricted.',
      ),
    ),
  );
}
