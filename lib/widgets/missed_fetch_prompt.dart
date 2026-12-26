import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/scheduled_fetch_service.dart';
import '../services/sounds.dart';
import 'app_overlays.dart';
import 'app_buttons.dart';

/// The pop-up on opening the app after a night when the nightly fetch couldn't
/// run (see [ScheduledFetchService.takeMissedFetch]). It offers to change the
/// time, and opens Profile → Auto-Refresh from SAP to do it.
///
/// Shown once per missed night.
class MissedFetchPrompt {
  MissedFetchPrompt._();

  /// Shows the pop-up if a night was missed; completes when it has been
  /// answered (or straight away when there is nothing to tell).
  static Future<void> maybeShow(BuildContext context) async {
    final missed = await ScheduledFetchService.takeMissedFetch();
    if (missed == null || !context.mounted) return;
    Sounds.notify();
    final change = await showAppDialog<bool>(
      context: context,
      builder: (context) => _MissedFetchDialog(missed),
    );
    if ((change ?? false) && context.mounted) {
      context.go('/app/profile/auto-refresh?new-time');
    }
  }
}

class _MissedFetchDialog extends StatelessWidget {
  const _MissedFetchDialog(this.missed);

  final MissedFetch missed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final time = missed.time.format(context);
    final offline = missed.reason == MissedFetchReason.offline;
    return AlertDialog(
      icon: Icon(
        offline ? Icons.wifi_off_rounded : Icons.mobile_off_rounded,
        color: theme.colorScheme.primary,
      ),
      title: const Text('Nightly fetch was missed'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            offline
                ? 'Your phone had no internet at $time or later that night, so '
                    'AttendEase couldn\'t get your attendance from SAP.'
                : 'Your phone was off at $time, or Android had stopped '
                    'AttendEase, so it couldn\'t get your attendance from SAP.',
          ),
          const SizedBox(height: 12),
          const Text(
            'Would you like to change the time to one when your phone and '
            'internet are usually on?',
          ),
        ],
      ),
      actions: dialogActions([
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text('Keep $time'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Change time'),
        ),
      ]),
    );
  }
}
