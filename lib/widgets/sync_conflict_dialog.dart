import 'package:flutter/material.dart';

import '../services/app_refresh_bus.dart';
import '../services/cloud_sync_service.dart';
import '../services/sounds.dart';
import 'app_overlays.dart';
import 'app_buttons.dart';

enum SyncConflictChoice { keepDevice, useCloud }

/// Runs a two-way sync and, when this device and the cloud backup have both
/// changed, asks which one to keep. Returns the final sync result; 'conflict'
/// means the student put the decision off and nothing was replaced.
Future<String> syncAndResolve(BuildContext context) async {
  final result = await CloudSyncService().syncBidirectional();
  if (result != 'conflict' || !context.mounted) return result;
  final choice = await askSyncConflict(context);
  if (choice == null) return result;
  final resolved = await CloudSyncService().resolveConflict(
    useCloud: choice == SyncConflictChoice.useCloud,
  );
  // The caller reloads its own page; the other tabs show the same data.
  if (resolved == 'restored') AppRefreshBus.instance.refreshAll();
  return resolved;
}

Future<SyncConflictChoice?> askSyncConflict(BuildContext context) {
  Sounds.notify();
  return showAppDialog<SyncConflictChoice>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: const Text('Which attendance do you want to keep?'),
      content: const SingleChildScrollView(
        child: Text(
          'Your attendance was changed on this device and on another one, so '
          'it can\'t be synced automatically.\n\n'
          'The copy you don\'t choose will be replaced and can\'t be '
          'recovered. Until you choose, changes on this device aren\'t '
          'backed up.',
        ),
      ),
      actions: dialogActions([
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Decide later'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, SyncConflictChoice.useCloud),
          child: const Text('Use cloud backup'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, SyncConflictChoice.keepDevice),
          child: const Text('Keep this device'),
        ),
      ]),
    ),
  );
}
