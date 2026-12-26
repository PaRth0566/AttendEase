import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_refresh_bus.dart';
import '../services/attendance_report_sync_service.dart';
import '../services/auto_refresh_service.dart';
import '../services/haptics.dart';
import '../services/sounds.dart';
import '../services/portal/portal_credentials_store.dart';
import '../services/review_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_dimens.dart';
import '../theme/app_motion.dart';
import '../theme/glass_nav_theme.dart';
import '../theme/glass_surface.dart';
import 'app_tooltip.dart';
import 'report_replace_dialog.dart';

const _autoRefreshPath = '/app/profile/auto-refresh';

/// A circular "fetch attendance from SAP" button for the dashboard AppBar.
///
/// Opens SAP setup without a saved login. Otherwise it shows a progress ring
/// during the fetch, followed by a brief result icon and a snackbar.
class AutoFetchButton extends StatefulWidget {
  const AutoFetchButton({super.key, this.service = const AutoRefreshService()});

  final AutoRefreshService service;

  @override
  State<AutoFetchButton> createState() => _AutoFetchButtonState();
}

class _AutoFetchButtonState extends State<AutoFetchButton> {
  bool _fetching = false;
  FetchResult? _result;

  static const Duration _resultLinger = Duration(milliseconds: 1600);

  bool get _busy => _fetching || _result != null;

  Future<void> _fetch() async {
    if (_busy) return;
    setState(() => _fetching = true);

    FetchResult result;
    try {
      result = await widget.service.manualFetch();
    } catch (_) {
      result = const FetchResult(
        FetchOutcome.failed,
        'Something went wrong. Please try again.',
      );
    }

    if (!mounted) return;
    if (result.outcome == FetchOutcome.notEnrolled) {
      setState(() => _fetching = false);
      context.push(_autoRefreshPath);
      return;
    }

    setState(() {
      _fetching = false;
      _result = result;
    });
    _showMessage(result);

    await Future<void>.delayed(_resultLinger);
    if (mounted) setState(() => _result = null);
  }

  void _showMessage(FetchResult result) {
    final c = context.appColors;
    final IconData icon;
    final Color color;
    if (result.isSuccess) {
      Haptics.success();
      icon = Icons.check_circle_outline_rounded;
      color = c.success;
    } else if (result.isError) {
      Haptics.error();
      icon = Icons.error_outline_rounded;
      color = c.danger;
    } else {
      Sounds.notify();
      icon = Icons.info_outline_rounded;
      color = c.warning;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(width: AppDimens.space12),
              Expanded(child: Text(result.message)),
            ],
          ),
          duration: Duration(seconds: result.isSuccess ? 3 : 5),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final label =
        result?.message ??
        (_fetching
            ? 'Fetching attendance from SAP'
            : 'Fetch attendance from SAP');
    return _DashboardActionButton(
      label: label,
      tooltip: result?.message ?? (_fetching ? 'Fetching…' : 'Fetch from SAP'),
      onTap: _busy ? null : _fetch,
      child: AnimatedSwitcher(
        duration: AppMotion.duration(context, AppMotion.fast),
        child: _icon(context),
      ),
    );
  }

  Widget _icon(BuildContext context) {
    final content = _actionIconColor(context);
    if (_fetching) {
      return SizedBox.square(
        key: const ValueKey('fetching'),
        dimension: 18,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: content.withValues(alpha: 0.75),
        ),
      );
    }
    final result = _result;
    if (result != null) {
      final completed =
          result.isSuccess || result.outcome == FetchOutcome.nothingNew;
      final colors = context.appColors;
      return Icon(
        completed ? Icons.check_rounded : Icons.close_rounded,
        key: ValueKey(result.outcome),
        size: 20,
        color: completed ? colors.success : colors.danger,
      );
    }
    return Icon(
      Icons.cloud_sync_rounded,
      key: const ValueKey('idle'),
      size: 20,
      color: content.withValues(alpha: 0.85),
    );
  }
}

/// Wraps [AutoFetchButton] with modest spacing for its spot in the AppBar
/// (it sits left of the SAP-portal and sync buttons, so it needs no screen-edge
/// inset of its own).
class AutoFetchAction extends StatelessWidget {
  const AutoFetchAction({super.key});

  /// The space around the button. Public so the feature tour can trim it and
  /// ring the circle itself.
  static const EdgeInsets padding = EdgeInsets.symmetric(
    vertical: AppDimens.space8,
    horizontal: AppDimens.space4,
  );

  @override
  Widget build(BuildContext context) {
    return const Padding(padding: padding, child: AutoFetchButton());
  }
}

/// A circular "open the SAP portal" button for a screen's AppBar.
///
/// The report this app imports comes from SVKM's SAP portal, so the trip to
/// fetch a fresh one starts there. It sits immediately left of
/// [SyncReportButton] in the dashboard's AppBar, in that order because that is
/// the order of the task: download the report from SAP, then sync it here.
///
/// Deliberately the same 40px chip, grey surface and tinted glyph as its
/// neighbour rather than a variation on it — the two are one pair of controls,
/// and any difference in size or weight would read as one being more important
/// than the other.
///
/// The artwork is a transparent-background PNG tinted to the theme's content
/// colour, so it reads white on the dark theme and dark on the light one with
/// nothing of its own drawn behind it.
class SapPortalButton extends StatelessWidget {
  const SapPortalButton({super.key});

  /// The SVKM SAP portal. The same address the Sync New Report screen and the
  /// setup upload screen open.
  static final Uri portalUrl = Uri.parse(
    'https://sdc-sppap1.svkm.ac.in:50001/irj/portal',
  );

  /// Hands the portal to the browser rather than an in-app view: the login is
  /// the university's own, and a session started in the user's real browser is
  /// the one that already holds their credentials.
  Future<void> _open(BuildContext context) async {
    bool launched = false;
    try {
      launched = await launchUrl(
        portalUrl,
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      // A platform channel failure (no browser installed, a blocked intent)
      // throws rather than returning false. Both mean the same thing to the
      // user, so both land on the same message below.
      launched = false;
    }
    if (launched || !context.mounted) return;

    // Keep the status colour on the icon; the snackbar surface follows the
    // active light/dark theme.
    final c = context.appColors;
    Haptics.error();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(Icons.error_outline_rounded, size: 20, color: c.danger),
              const SizedBox(width: AppDimens.space12),
              const Expanded(child: Text('Could not launch SAP Portal.')),
            ],
          ),
          duration: const Duration(seconds: 5),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return _DashboardActionButton(
      label: 'Open SAP Portal',
      tooltip: 'SAP Portal',
      onTap: () => _open(context),
      child: Image.asset(
        'assets/icon/sap_icon.png',
        // The wide SAP logo needs more room than the square upload icon.
        width: 24,
        height: 24,
        color: _actionIconColor(context).withValues(alpha: 0.85),
        colorBlendMode: BlendMode.srcIn,
        filterQuality: FilterQuality.medium,
      ),
    );
  }
}

/// Wraps [SapPortalButton] with the inset that spaces it from the sync button.
///
/// Only a leading gap: the trailing one comes from `SyncReportAction`'s own
/// left padding. Either side of it comes to 8px, near enough that a button
/// can be pulled into the next. See `GlassDrops`.
class SapPortalAction extends StatelessWidget {
  const SapPortalAction({super.key});

  /// The space around the button. Public so the feature tour can trim it and
  /// ring the circle itself.
  static const EdgeInsets padding = EdgeInsets.only(
    left: AppDimens.space4,
    top: AppDimens.space8,
    bottom: AppDimens.space8,
  );

  @override
  Widget build(BuildContext context) {
    return const Padding(padding: padding, child: SapPortalButton());
  }
}

/// A circular "sync a new attendance report" button for a screen's AppBar.
///
/// On the app, opens SAP setup if the user has no saved SVKM login.
///
/// Same job as the Sync New Report screen — pick a PDF, replace that semester's
/// records, back up — reduced to one tap from the dashboard. It moves through
/// three states: the upload icon at rest, a progress ring while the report is
/// being read and written, and a tick briefly afterwards so the sync reads as
/// finished rather than merely stopping.
///
/// A ring rather than the animated GIF this used to play: the GIF's first frame
/// clears its canvas to opaque white with transparency switched off, so it drew
/// its own square over the button's grey chip and looped there forever. The
/// progress ring needs no asset and is theme-coloured for free.
///
/// The resting icon is the bundled PNG, a transparent-background glyph tinted
/// to the theme's content colour, so it reads white on the dark theme and dark
/// on the light one.
///
/// Neutral grey rather than the app's blue: it sits in the AppBar beside the
/// screen title, where blue would read as the primary action of the page. The
/// surface is the same subtle-surface / card-border pair the cards and tiles
/// use, so it belongs to the existing component set in both themes.
class SyncReportButton extends StatefulWidget {
  const SyncReportButton({super.key, this.onSynced});

  /// Called after a successful import, before the tick fades. The whole app is
  /// refreshed through [AppRefreshBus] regardless — this is for anything the
  /// hosting screen wants to do on top.
  final VoidCallback? onSynced;

  @override
  State<SyncReportButton> createState() => _SyncReportButtonState();
}

class _SyncReportButtonState extends State<SyncReportButton> {
  bool _syncing = false;
  bool _justFinished = false;

  /// Guards against a second tap while the picker or the import is in flight.
  /// Separate from [_syncing], which is only true once there is actually a file
  /// being read — the ring must not spin while the OS file picker is open.
  bool _busy = false;

  /// When the ring appeared, so a fast import still shows it long enough to be
  /// seen rather than flashing.
  DateTime? _spinnerStartedAt;

  /// Minimum time the progress ring stays up. A local parse of a small report
  /// finishes in a few hundred milliseconds, which would blink the ring on and
  /// off and read as a glitch rather than as work happening.
  static const Duration _minSpinnerTime = Duration(milliseconds: 900);

  /// How long the tick stays up after a sync. Long enough to register as an
  /// answer to the tap, short enough not to become a permanent state.
  static const Duration _doneLinger = Duration(milliseconds: 1600);

  Future<void> _sync() async {
    if (_busy) return;
    _busy = true;
    setState(() => _justFinished = false);

    try {
      if (!kIsWeb) {
        final hasLogin = await const PortalCredentialsStore().has();
        if (!mounted) return;
        if (!hasLogin) {
          context.push(_autoRefreshPath);
          return;
        }
      }
      final result = await const AttendanceReportSyncService().pickAndSync(
        // The ring starts when the *import* does, not when the button is
        // tapped: everything before this is the OS file picker sitting over the
        // app, where a spinner underneath is both invisible and wrong.
        onStage: (stage) {
          if (!mounted || stage != ReportSyncStage.reading) return;
          _spinnerStartedAt = DateTime.now();
          setState(() => _syncing = true);
        },
        // A report for someone else's course cannot be folded into this one, so
        // the import stops here and asks before anything is written.
        confirmReplace: (mismatch) async {
          if (!mounted) return false;
          return confirmReportReplace(context, mismatch);
        },
      );
      if (!mounted) return;

      // Null is a dismissed file picker, or a declined replacement: nothing was
      // imported either way, so drop straight back to the resting icon with no
      // message. The dialog was the user's answer; a snackbar restating it would
      // only be noise.
      if (result == null) {
        setState(() => _syncing = false);
        return;
      }

      await _holdForMinSpinner();
      if (!mounted) return;

      // Every mounted screen re-reads the database, so the dashboard, calendar
      // and profile all show the new report without being revisited.
      AppRefreshBus.instance.refreshAll();
      widget.onSynced?.call();

      setState(() {
        _syncing = false;
        _justFinished = true;
      });

      _showMessage(
        result.replacedPreviousData
            ? 'Replaced your data with the new report (${result.periodLabel}).'
            : 'Attendance updated from your new report '
                  '(${result.periodLabel}).',
        isError: false,
      );

      // A completed sync is the app's clearest "something good just happened"
      // moment, so it's where we count toward — and occasionally fire — the Play
      // in-app review prompt. Gated inside the service (min actions, not the
      // first one, once per 30 days); a failed sync never reaches here.
      await ReviewService.instance.registerPositiveAction();
      await ReviewService.instance.maybeRequestReview();

      await Future<void>.delayed(_doneLinger);
      if (mounted) setState(() => _justFinished = false);
    } catch (error) {
      if (!mounted) return;
      setState(() => _syncing = false);
      _showMessage(
        AttendanceReportSyncService.friendlyError(error),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Keeps the progress ring up long enough to be seen.
  ///
  /// The import is often faster than the eye, and a spinner that appears and
  /// vanishes inside ~300ms reads as a glitch rather than as progress. Waits
  /// only for the remainder, so a slow parse is never padded.
  Future<void> _holdForMinSpinner() async {
    final startedAt = _spinnerStartedAt;
    if (startedAt == null) return;
    final remaining = _minSpinnerTime - DateTime.now().difference(startedAt);
    if (remaining > Duration.zero) {
      await Future<void>.delayed(remaining);
    }
  }

  /// Shows a message in the app's theme-aware snackbar chip.
  ///
  /// Deliberately not colour-coded green/red. A solid green bar for "done" was
  /// louder than the event deserves and did not match the rest of the app's
  /// messages; the text already says what happened, and an error carries the
  /// danger colour on its icon instead of flooding the whole chip.
  void _showMessage(String text, {required bool isError}) {
    isError ? Haptics.error() : Haptics.success();
    final c = context.appColors;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(
                isError
                    ? Icons.error_outline_rounded
                    : Icons.check_circle_outline_rounded,
                size: 20,
                color: isError ? c.danger : c.success,
              ),
              const SizedBox(width: AppDimens.space12),
              Expanded(child: Text(text)),
            ],
          ),
          duration: Duration(seconds: isError ? 5 : 3),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return _DashboardActionButton(
      label: _syncing
          ? 'Syncing attendance report'
          : 'Sync new attendance report',
      tooltip: _syncing ? 'Syncing…' : 'Sync new report',
      onTap: _busy ? null : _sync,
      child: AnimatedSwitcher(
        duration: AppMotion.duration(context, AppMotion.fast),
        child: _icon(_actionIconColor(context), context.appColors.success),
      ),
    );
  }

  /// The button's centre: a progress ring mid-sync, a tick just after, and the
  /// upload icon at rest.
  Widget _icon(Color content, Color success) {
    if (_syncing) {
      return SizedBox.square(
        key: const ValueKey('syncing'),
        // Inset from the 40px chip so the ring reads as sitting inside the
        // button rather than tracing its border.
        dimension: 18,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          // Matches the resting icon's weight, so the swap changes the shape
          // without changing how heavy the button looks.
          color: content.withValues(alpha: 0.75),
        ),
      );
    }
    if (_justFinished) {
      return Icon(
        Icons.check_rounded,
        key: const ValueKey('done'),
        size: 20,
        color: success,
      );
    }
    // The artwork is a bare glyph on a transparent background, so a plain srcIn
    // tint is all it needs: the alpha channel already separates arrow from
    // nothing, and every visible pixel takes the theme's content colour. It
    // reads white on the dark theme and dark on the light one.
    return Image.asset(
      'assets/icon/upload_pdf_icon.png',
      key: const ValueKey('idle'),
      width: 20,
      height: 20,
      color: content.withValues(alpha: 0.85),
      colorBlendMode: BlendMode.srcIn,
      // The source is much larger than 20px, so it is filtered on the way down
      // rather than left to alias along the arrow's diagonals.
      filterQuality: FilterQuality.medium,
      // Decode at the size it is drawn, not the source's 1024x1024: a 4 MB
      // texture for a 20px glyph costs decode time on the dashboard's first
      // frame and GPU memory for as long as the app runs.
      cacheWidth: (20 * MediaQuery.devicePixelRatioOf(context)).ceil(),
    );
  }
}

/// Wraps [SyncReportButton] with the inset that keeps it off the screen edge.
///
/// An `AppBar` action sits flush against the trailing edge by default, which on
/// a circular button reads as it having been pushed off the screen. The trailing
/// gap matches the dashboard's own horizontal content padding so the button
/// lines up with the cards below it rather than floating past them.
class SyncReportAction extends StatelessWidget {
  const SyncReportAction({super.key, this.onSynced});

  final VoidCallback? onSynced;

  /// The space around the button — wider on the right on a wide screen, to
  /// keep it off the edge. Public so the feature tour can trim it and ring the
  /// circle itself.
  static EdgeInsets paddingOf(BuildContext context) {
    final bool wide = MediaQuery.sizeOf(context).width > 600;
    return EdgeInsets.only(
      right: wide ? AppDimens.space32 : AppDimens.space16,
      left: AppDimens.space8,
      top: AppDimens.space8,
      bottom: AppDimens.space8,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: paddingOf(context),
      child: SyncReportButton(onSynced: onSynced),
    );
  }
}

Color _actionIconColor(BuildContext context) {
  final theme = Theme.of(context);
  return theme.textTheme.bodyLarge?.color ?? theme.colorScheme.onSurface;
}

/// Shared appearance and interaction for the dashboard's circular actions.
class _DashboardActionButton extends StatelessWidget {
  const _DashboardActionButton({
    required this.label,
    required this.tooltip,
    required this.onTap,
    required this.child,
  });

  final String label;
  final String tooltip;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final bool clear = GlassNavTheme.isClear(context);
    final Widget button = Material(
      color: clear ? Colors.transparent : colors.subtleSurface,
      shape: CircleBorder(
        side: clear ? BorderSide.none : BorderSide(color: colors.cardBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap == null
            ? null
            : () {
                Sounds.tap();
                onTap!();
              },
        customBorder: const CircleBorder(),
        // The glass itself answers a touch.
        splashFactory: clear ? NoSplash.splashFactory : null,
        highlightColor: clear ? Colors.transparent : null,
        child: Center(child: child),
      ),
    );
    return Semantics(
      button: true,
      label: label,
      child: AppTooltip(
        message: tooltip,
        child: clear
            ? GlassCircle(child: button)
            : SizedBox.square(dimension: 40, child: button),
      ),
    );
  }
}
