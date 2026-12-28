import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/attendance_report_sync_service.dart';
import '../../services/auto_refresh_service.dart';
import '../../services/scheduled_fetch_service.dart';
import '../../theme/app_dimens.dart';
import '../../widgets/glass_app_bar.dart';
import '../../widgets/report_replace_dialog.dart';
import '../../theme/glass_surface.dart';
import '../../widgets/glass_group.dart';

typedef _FetchStatus = ({
  String title,
  IconData icon,
  DateTime? attempt,
  String? detail,
});

/// Holds daytime SAP setup outside the main navigation until a report is ready.
class SapPendingScreen extends StatefulWidget {
  const SapPendingScreen({super.key});

  static const routePath = '/sap-setup';
  static const settingsSegment = 'settings';
  static const settingsPath = '$routePath/$settingsSegment';

  @override
  State<SapPendingScreen> createState() => _SapPendingScreenState();
}

class _SapPendingScreenState extends State<SapPendingScreen>
    with WidgetsBindingObserver {
  static const _ist = Duration(hours: 5, minutes: 30);
  Timer? _timer;
  bool _foreground = true;
  bool _checking = false;
  bool _importing = false;
  _FetchStatus? _status;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_readStatus());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      unawaited(_readStatus());
    } else {
      _timer?.cancel();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _readStatus() async {
    if (_checking) return;
    _checking = true;
    _timer?.cancel();
    var delay = const Duration(seconds: 5);
    var pending = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      if (!mounted) return;
      pending = ScheduledFetchService.firstPending(prefs);
      if (!pending) {
        // The router checks whether setup completed or the login was removed.
        GoRouter.of(context).refresh();
        return;
      }

      final now = DateTime.now();
      final first = DateTime.fromMillisecondsSinceEpoch(
        prefs.getInt(ScheduledFetchService.firstFetchKey)!,
      );
      final attempt = ScheduledFetchService.nextAttempt(prefs);
      final issue = prefs.getString(ScheduledFetchService.firstIssueKey);
      final scheduled =
          attempt != null &&
          attempt.isAfter(now) &&
          (first.isAfter(now) || issue != null);
      final _FetchStatus status;
      if (AutoRefreshService.credentialsRejected(prefs)) {
        status = (
          title: 'SAP login needs attention',
          icon: Icons.lock_outline_rounded,
          attempt: null,
          detail: 'Update your SAP password in settings to continue.',
        );
      } else if (!ScheduledFetchService.canRun(prefs)) {
        status = (
          title: 'Automatic fetching is paused',
          icon: Icons.pause_circle_outline_rounded,
          attempt: null,
          detail: 'Resume automatic fetching in SAP settings.',
        );
      } else if (scheduled) {
        status = (
          title: issue == null ? 'First fetch scheduled' : 'Next fetch attempt',
          icon: Icons.schedule_rounded,
          attempt: attempt,
          detail: issue,
        );
      } else {
        status = (
          title: 'Waiting for SAP sync',
          icon: Icons.sync_rounded,
          attempt: null,
          detail:
              issue ??
              'Your phone will fetch the report during the download window.',
        );
      }
      if (status != _status) setState(() => _status = status);

      // The background worker writes to a separate preferences cache. Once
      // the run is due, check more frequently so the dashboard opens promptly.
      if (scheduled && attempt.difference(now) > delay) {
        final untilAttempt = attempt.difference(now);
        const maximumDelay = Duration(seconds: 30);
        delay = untilAttempt < maximumDelay ? untilAttempt : maximumDelay;
      }
    } catch (error) {
      debugPrint('SAP setup status unavailable: $error');
      if (mounted) {
        setState(
          () => _status = (
            title: 'Checking your fetch schedule',
            icon: Icons.schedule_rounded,
            attempt: null,
            detail: 'AttendEase will check again shortly.',
          ),
        );
      }
    } finally {
      _checking = false;
      if (mounted && _foreground && pending) {
        _timer = Timer(delay, _readStatus);
      }
    }
  }

  Future<void> _openSettings() async {
    await context.push(SapPendingScreen.settingsPath);
    if (mounted) await _readStatus();
  }

  Future<void> _importPdf() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final token = prefs.getInt(ScheduledFetchService.firstFetchKey);
      if (!mounted || token == null) return;
      final report = await const AttendanceReportSyncService().pickAndSync(
        backup: false,
        confirmReplace: (mismatch) async =>
            mounted && await confirmReportReplace(context, mismatch),
      );
      if (report != null) {
        await ScheduledFetchService.finishFirstReport(
          token,
          null,
          DateTime.now(),
        );
        if (mounted) await _readStatus();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AttendanceReportSyncService.friendlyError(error)),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: GlassAppBar(
        automaticallyImplyLeading: false,
        backgroundColor: Colors.transparent,
        title: const Text('SAP setup'),
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.all(AppDimens.space24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - AppDimens.space24 * 2)
                    .clamp(0.0, double.infinity)
                    .toDouble(),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.primary.withValues(alpha: 0.10),
                            borderRadius: AppDimens.brLg,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(AppDimens.space16),
                            child: Icon(
                              Icons.cloud_download_outlined,
                              size: 32,
                              color: colors.primary,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppDimens.space20),
                      Text(
                        'Your first SAP report',
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: AppDimens.space8),
                      Text(
                        'SAP releases attendance from 6 PM to 7 AM IST.',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: AppDimens.space24),
                      _buildStatus(theme),
                      const SizedBox(height: AppDimens.space16),
                      Text(
                        'You can close AttendEase. If notifications are enabled, '
                        'we’ll tell you when your report is ready.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: AppDimens.space24),
                      GlassGroup(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            OutlinedButton.icon(
                              onPressed: _importing ? null : _importPdf,
                              icon: const Icon(Icons.file_upload_outlined),
                              label: Text(
                                _importing
                                    ? 'Importing report…'
                                    : 'Upload an existing PDF',
                              ),
                            ),
                            const SizedBox(height: AppDimens.space10),
                            OutlinedButton.icon(
                              onPressed: _importing ? null : _openSettings,
                              icon: const Icon(Icons.settings_outlined),
                              label: const Text('SAP settings'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStatus(ThemeData theme) {
    final colors = theme.colorScheme;
    final status = _status;
    final attempt = status?.attempt?.toUtc().add(_ist);
    final detail = status?.detail;
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: Glass.tinted(colors.primary),
        child: Padding(
          padding: const EdgeInsets.all(AppDimens.space20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    status?.icon ?? Icons.schedule_rounded,
                    color: colors.primary,
                  ),
                  const SizedBox(width: AppDimens.space8),
                  Expanded(
                    child: Text(
                      status?.title ?? 'Checking your fetch schedule',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              if (attempt != null) ...[
                const SizedBox(height: AppDimens.space12),
                Text(
                  '${DateFormat('h:mm a').format(attempt)} IST',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  DateFormat('EEE, d MMM').format(attempt),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
              if (detail != null) ...[
                const SizedBox(height: AppDimens.space8),
                Text(detail, style: theme.textTheme.bodyMedium),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
