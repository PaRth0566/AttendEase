import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/haptics.dart';
import 'sync_conflict_dialog.dart';
import '../theme/glass_button.dart';

class BackupSyncCard extends StatefulWidget {
  /// Called after a successful sync so parent screens can reload data.
  final VoidCallback? onSyncComplete;

  const BackupSyncCard({super.key, this.onSyncComplete});

  @override
  State<BackupSyncCard> createState() => _BackupSyncCardState();
}

class _BackupSyncCardState extends State<BackupSyncCard> {
  bool _isLoading = false;
  String _lastSyncTime = "Never";

  @override
  void initState() {
    super.initState();
    _loadLastSyncTime();
  }

  // Smart formatting function
  String _formatTime(String rawTime) {
    if (rawTime == "Never") return rawTime;
    try {
      // Parse UTC time from storage and convert to device local time
      final DateTime parsedUtc = DateTime.parse(rawTime);
      final DateTime local = parsedUtc.toLocal();
      final DateTime now = DateTime.now();
      // If it was today, show just the time; otherwise show date + time
      if (local.year == now.year && local.month == now.month && local.day == now.day) {
        return 'Today at ${DateFormat('h:mm a').format(local)}';
      } else {
        return DateFormat('MMM d, h:mm a').format(local);
      }
    } catch (e) {
      return rawTime;
    }
  }

  // Fetch the saved time from local storage
  Future<void> _loadLastSyncTime() async {
    final prefs = await SharedPreferences.getInstance();
    final rawTime = prefs.getString('last_sync_time') ?? "Never";

    if (!mounted) return;
    setState(() {
      _lastSyncTime = _formatTime(rawTime);
    });
  }

  /// Performs a **bidirectional** sync:
  /// - If cloud has newer data → pulls it down (restore)
  /// - If local has newer data → pushes it up (backup)
  /// This ensures changes made on web show up in app and vice versa.
  Future<void> _handleSync() async {
    if (_isLoading) return;
    setState(() => _isLoading = true);

    try {
      final result = await syncAndResolve(context);

      if (!mounted) return;

      String message;
      switch (result) {
        case 'restored':
          message = 'Synced! Data pulled from cloud.';
          break;
        case 'backed_up':
          message = 'Synced! Data pushed to cloud.';
          break;
        case 'no_network':
          message = 'No internet connection. Connect to sync.';
          break;
        case 'guest':
          message =
              'Cloud backup needs an account. Link a Google account in '
              'Account Settings to sync.';
          break;
        case 'conflict':
          message = 'Not synced. Nothing was changed.';
          break;
        case 'syncing':
          message = 'A sync is already in progress.';
          break;
        case 'no_user':
          message = 'You must be logged in to sync.';
          break;
        default:
          message = 'Sync failed. Please try again.';
      }

      result == 'restored' || result == 'backed_up'
          ? Haptics.success()
          : Haptics.error();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );

      // Reload the sync time display
      await _loadLastSyncTime();

      // Notify parent to reload its data
      if (result == 'restored' || result == 'backed_up') {
        widget.onSyncComplete?.call();
      }
    } catch (e) {
      if (mounted) {
        Haptics.error();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sync failed. Please check your connection and try again.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  /// A row for a grouped card: the profile page supplies the card.
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      minTileHeight: 60,
      contentPadding: const EdgeInsets.fromLTRB(16, 2, 14, 2),
      horizontalTitleGap: 16,
      minLeadingWidth: 24,
      leading: Icon(Icons.cloud_sync_rounded, color: theme.colorScheme.primary),
      title: Text(
        'Cloud backup',
        style: theme.textTheme.titleSmall?.copyWith(fontSize: 15),
      ),
      subtitle: Text(
        _lastSyncTime == 'Never'
            ? 'Not backed up yet'
            : 'Last synced: $_lastSyncTime',
        style: theme.textTheme.bodySmall,
      ),
      trailing: _isLoading
          ? const Padding(
              padding: EdgeInsets.only(right: 16),
              child: SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : OutlinedButton(
              style: GlassButtons.small(
                theme.brightness,
                ink: GlassButtons.main(theme.brightness),
              ),
              onPressed: _handleSync,
              child: const Text('Sync now'),
            ),
    );
  }
}
