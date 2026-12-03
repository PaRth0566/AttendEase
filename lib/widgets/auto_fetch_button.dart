import 'package:flutter/material.dart';

import '../services/auto_refresh_service.dart';
import '../services/haptics.dart';
import '../theme/app_colors.dart';
import '../theme/app_dimens.dart';
import '../theme/app_motion.dart';
import 'app_tooltip.dart';

/// A circular "fetch attendance from SAP" button for the dashboard AppBar.
///
/// Runs the on-device portal fetch ([AutoRefreshService.manualFetch]) — which
/// enforces the portal's 6 PM–7 AM download window and a cooldown between
/// fetches — then reports the outcome in a snackbar. Three states, like its
/// sibling `SyncReportButton`: a cloud icon at rest, a progress ring while
/// fetching, and a tick briefly after a successful import.
class AutoFetchButton extends StatefulWidget {
  const AutoFetchButton({super.key});

  static const double _size = 40;

  @override
  State<AutoFetchButton> createState() => _AutoFetchButtonState();
}

class _AutoFetchButtonState extends State<AutoFetchButton> {
  bool _fetching = false;
  bool _justFinished = false;
  bool _busy = false;

  static const Duration _minSpinner = Duration(milliseconds: 900);
  static const Duration _doneLinger = Duration(milliseconds: 1600);

  Future<void> _fetch() async {
    if (_busy) return;
    _busy = true;
    final startedAt = DateTime.now();
    setState(() {
      _fetching = true;
      _justFinished = false;
    });

    FetchResult result;
    try {
      result = await const AutoRefreshService().manualFetch();
    } catch (_) {
      result = const FetchResult(
          FetchOutcome.failed, 'Something went wrong. Please try again.');
    }

    // Keep the ring up long enough to read as work, not a flicker.
    final remaining = _minSpinner - DateTime.now().difference(startedAt);
    if (remaining > Duration.zero) await Future<void>.delayed(remaining);
    if (!mounted) {
      _busy = false;
      return;
    }

    setState(() {
      _fetching = false;
      _justFinished = result.isSuccess;
    });
    _showMessage(result);

    if (result.isSuccess) {
      await Future<void>.delayed(_doneLinger);
      if (mounted) setState(() => _justFinished = false);
    }
    _busy = false;
  }

  // PLACEHOLDER_FETCH_BUTTON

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
    final theme = Theme.of(context);
    final c = context.appColors;
    final content =
        theme.textTheme.bodyLarge?.color ?? theme.colorScheme.onSurface;
    return Semantics(
      button: true,
      label: _fetching ? 'Fetching attendance from SAP' : 'Fetch attendance from SAP',
      child: AppTooltip(
        message: _fetching ? 'Fetching…' : 'Fetch from SAP',
        child: SizedBox.square(
          dimension: AutoFetchButton._size,
          child: Material(
            color: c.subtleSurface,
            shape: CircleBorder(side: BorderSide(color: c.cardBorder)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _busy ? null : _fetch,
              customBorder: const CircleBorder(),
              child: Center(
                child: AnimatedSwitcher(
                  duration: AppMotion.duration(context, AppMotion.fast),
                  child: _icon(content, c.success),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _icon(Color content, Color success) {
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
    if (_justFinished) {
      return Icon(Icons.check_rounded,
          key: const ValueKey('done'), size: 20, color: success);
    }
    return Icon(Icons.cloud_sync_rounded,
        key: const ValueKey('idle'), size: 20, color: content.withValues(alpha: 0.85));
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

