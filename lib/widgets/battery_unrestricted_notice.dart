import 'package:flutter/material.dart';

import '../services/battery_settings.dart';
import '../theme/app_colors.dart';
import '../theme/app_dimens.dart';

/// A warning, shown only while AttendEase is battery-optimized, that the
/// nightly fetch may run late or not at all — with a button to App info, where
/// Battery → Unrestricted fixes it. Re-checks when the student comes back
/// from Android's settings, and disappears once it's set.
class BatteryUnrestrictedNotice extends StatefulWidget {
  const BatteryUnrestrictedNotice({super.key});

  @override
  State<BatteryUnrestrictedNotice> createState() => _BatteryUnrestrictedNoticeState();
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

  Future<void> _open() async {
    final opened = await BatterySettings.openAppSettings();
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Open Settings → Apps → AttendEase → Battery and choose Unrestricted.'),
      ));
    }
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
        AppDimens.space4,
      ),
      decoration: BoxDecoration(
        color: warning.withValues(alpha: 0.10),
        borderRadius: AppDimens.brMd,
        border: Border.all(color: warning.withValues(alpha: 0.40)),
      ),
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
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _open,
              child: const Text('Open battery settings'),
            ),
          ),
        ],
      ),
    );
  }
}
