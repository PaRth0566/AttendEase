import 'dart:async' show scheduleMicrotask;

import 'package:flutter/material.dart';

import '../../services/app_refresh_bus.dart';
import '../../services/auto_refresh_service.dart';
import '../../services/haptics.dart';
import '../../services/sounds.dart';
import '../../services/notification_service.dart';
import '../../services/scheduled_fetch_service.dart';
import '../../theme/app_breakpoints.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_dimens.dart';
import '../../widgets/app_time_picker.dart';
import '../../widgets/battery_notices.dart';
import '../../widgets/callout_box.dart';
import '../../widgets/glass_app_bar.dart';
import '../../widgets/lens_switch.dart';
import '../../widgets/pdf_source_widgets.dart';
import '../../widgets/app_overlays.dart';
import '../../theme/glass_surface.dart';
import '../../theme/glass_button.dart';
import '../../widgets/app_buttons.dart';
import '../../widgets/glass_group.dart';

/// Opt-in attendance refresh from the SVKM portal, done entirely on-device.
///
/// The screen asks for the portal ID and password, verifies them against the
/// live portal, and stores them only in this device's secure keystore. From
/// then on the app itself signs in and refreshes attendance when you open it —
/// nothing is ever sent to an AttendEase server. Pausing keeps the login saved.
/// Disconnecting SAP Portal wipes the credentials from the device.
class AutoRefreshSettingsScreen extends StatefulWidget {
  const AutoRefreshSettingsScreen({super.key, this.suggestNewTime = false});

  /// Opened from the "fetch was missed" pop-up: scrolls to the nightly time and
  /// asks for a better one.
  final bool suggestNewTime;

  @override
  State<AutoRefreshSettingsScreen> createState() =>
      _AutoRefreshSettingsScreenState();
}

class _AutoRefreshSettingsScreenState extends State<AutoRefreshSettingsScreen> {
  final AutoRefreshService _service = AutoRefreshService();
  final _formKey = GlobalKey<FormState>();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _loading = true;
  bool _busy = false;
  bool _obscure = true;
  bool _disclosed = false; // the user expanded the "what this means" note
  Map<String, dynamic> _status = {'enrolled': false};

  /// Whether the connected login is a junior college one, for the wording.
  bool _junior = false;
  // Replaced by the saved schedule before anything shows it.
  NightlySchedule _nightly = const NightlySchedule(
    enabled: false,
    time: TimeOfDay(hour: 0, minute: 0),
  );

  /// Until a new time is picked; see [AutoRefreshSettingsScreen.suggestNewTime].
  late bool _suggestNewTime = widget.suggestNewTime;
  final GlobalKey _timeKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  @override
  void dispose() {
    // Profile, behind this page, says when the nightly fetch runs.
    scheduleMicrotask(AppRefreshBus.instance.refreshAll);
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _loadStatus() async {
    try {
      final status = await _service.status();
      final nightly = await ScheduledFetchService.load();
      final junior = await _service.isJuniorLogin();
      if (!mounted) return;
      setState(() {
        _status = status;
        _junior = junior;
        _nightly = nightly;
        _loading = false;
      });
      if (_suggestNewTime) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final target = _timeKey.currentContext;
          if (target == null) return;
          Scrollable.ensureVisible(
            target,
            alignment: 0.4,
            duration: const Duration(milliseconds: 350),
            curve: Curves.easeOutCubic,
          );
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  void _showSnackBar(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Turns the nightly fetch on or off. Turning it on asks for notification
  /// permission (Android 13+); it still runs without it, just silently.
  Future<void> _setNightly(bool on) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (on) {
        final time = (await ScheduledFetchService.load()).time;
        if (!mounted) return;
        final timeLabel = time.format(context);
        final allowed = await NotificationService.requestPermission();
        await ScheduledFetchService.enable(time);
        _showSnackBar(allowed
            ? 'Nightly fetch is on for $timeLabel.'
            : 'Nightly fetch is on, but notifications are off — turn them on in '
                'Android settings to hear when it runs.');
      } else {
        await ScheduledFetchService.disable();
        _showSnackBar('Nightly fetch is off.');
      }
      final nightly = await ScheduledFetchService.load();
      if (mounted) setState(() => _nightly = nightly);
    } catch (error) {
      debugPrint('Nightly fetch setting failed: $error');
      Haptics.error();
      _showSnackBar('Could not change the nightly fetch. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Picks the nightly time; only 6:00 PM – 6:59 AM, when the portal serves
  /// reports.
  Future<void> _pickNightlyTime() async {
    final picked = await showAppTimePicker(
      context: context,
      initialTime: _nightly.time,
      helpText: 'Fetch every night at (6 PM – 7 AM)',
    );
    if (picked == null || !mounted) return;
    if (!ScheduledFetchService.isAllowedTime(picked)) {
      Haptics.error();
      _showSnackBar('Pick a time between 6:00 PM and 6:59 AM — the SVKM portal '
          'only allows attendance downloads then.');
      return;
    }
    await ScheduledFetchService.enable(picked);
    final nightly = await ScheduledFetchService.load();
    if (!mounted) return;
    setState(() {
      _nightly = nightly;
      _suggestNewTime = false;
    });
    _showSnackBar('Nightly fetch moved to ${picked.format(context)}.');
  }

  Widget _nightlySection(ThemeData theme) {
    final on = _nightly.enabled;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MergeSemantics(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            onTap: _busy
                ? null
                : () {
                    Haptics.selection();
                    Sounds.toggle(!on);
                    _setNightly(!on);
                  },
            trailing: LensSwitch(
              value: on,
              onChanged: _busy ? null : _setNightly,
            ),
            leading: Icon(Icons.nightlight_round, color: theme.colorScheme.primary),
            title: const Text('Nightly fetch', style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              'Fetch automatically every night and get a notification — even if '
              'you forget to open the app. It\'s silent from 10 PM to 7 AM.',
              style: theme.textTheme.bodySmall,
            ),
          ),
        ),
        if (on) ...[
          if (_suggestNewTime)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: AppDimens.space8),
              child: CalloutBox(
                kind: CalloutKind.info,
                message: 'Tap Time below and pick when your internet is usually on. '
                    '6 PM to 10 PM works for most students.',
              ),
            ),
          ListTile(
            key: _timeKey,
            contentPadding: EdgeInsets.zero,
            enabled: !_busy,
            onTap: _pickNightlyTime,
            leading: const Icon(Icons.schedule_rounded),
            title: const Text('Time'),
            subtitle: Text(
              'Between 6:00 PM and 6:59 AM. Runs right on time with battery set to Unrestricted.',
              style: theme.textTheme.bodySmall,
            ),
            trailing: Text(
              _nightly.time.format(context),
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const BatteryUnrestrictedNotice(),
        ],
      ],
    );
  }

  Future<void> _enroll() async {
    if (_busy) return;
    if (!_formKey.currentState!.validate()) {
      Haptics.error();
      return;
    }
    setState(() => _busy = true);
    try {
      final warning = await _service.enroll(
        _usernameController.text,
        _passwordController.text,
      );
      if (!mounted) return;
      _passwordController.clear();
      Haptics.success();
      if (warning != null) {
        _showSnackBar('Saved. $warning');
      } else {
        _showSnackBar('Auto-refresh is on. Your attendance updates when you open the app.');
      }
      await _loadStatus();
    } on FormatException catch (e) {
      Haptics.error();
      _showSnackBar(e.message);
    } catch (_) {
      Haptics.error();
      _showSnackBar('Could not enable auto-refresh. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setPaused(bool paused) async {
    setState(() => _busy = true);
    try {
      await _service.setPaused(paused);
      if (paused) {
        await ScheduledFetchService.cancelPending();
      } else {
        await ScheduledFetchService.ensureScheduled();
      }
      _showSnackBar(paused ? 'Auto-refresh paused.' : 'Auto-refresh resumed.');
    } catch (_) {
      Haptics.error();
      _showSnackBar('Could not ${paused ? 'pause' : 'resume'} auto-refresh. Try again.');
    } finally {
      await _loadStatus();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Disconnect SAP Portal?'),
        content: const Text(
          'This removes your saved SVKM login from this device and stops '
          'automatic updates. Your existing attendance stays in AttendEase.',
        ),
        actions: dialogActions([
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            style: GlassButtons.destructive(context),
            onPressed: () {
              Haptics.heavy();
              Navigator.of(context).pop(true);
            },
            child: const Text('Disconnect'),
          ),
        ]),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await _service.disenroll();
      // No saved login, nothing to fetch with.
      await ScheduledFetchService.disable();
      _showSnackBar('SAP Portal disconnected. Your saved login was removed.');
    } catch (_) {
      Haptics.error();
      _showSnackBar('Could not disconnect SAP Portal. Try again.');
    } finally {
      await _loadStatus();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The "Fetch Now" button: a manual fetch (time-window + cooldown enforced),
  /// then reload. Shows what happened.
  Future<void> _refreshNow() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await _service.manualFetch();
      if (result.isSuccess) Haptics.success();
      if (result.isError) Haptics.error();
      if (!result.isSuccess && !result.isError) Sounds.notify();
      _showSnackBar(result.message);
      await _loadStatus();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Re-enter the SVKM password after changing it on the portal. Verified
  /// against the portal; the SVKM ID is kept.
  Future<void> _updatePassword() async {
    final newPass = await showAppDialog<String>(
      context: context,
      builder: (_) => const _UpdatePasswordDialog(),
    );
    if (newPass == null || newPass.isEmpty || !mounted) return;

    setState(() => _busy = true);
    try {
      final warning = await _service.updatePassword(newPass);
      Haptics.success();
      _showSnackBar(warning ?? 'Password updated.');
      await _loadStatus();
    } on FormatException catch (e) {
      Haptics.error();
      _showSnackBar(e.message);
    } catch (_) {
      Haptics.error();
      _showSnackBar('Could not update the password. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.extension<AppColors>()!;
    final enrolled = _status['enrolled'] == true;
    final paused = _status['paused'] == true;
    final lastError = _status['lastError'] as String?;
    final topInset = GlassTopBar.inset(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      extendBodyBehindAppBar: true,
      appBar: GlassAppBar(
        title: const Text('Auto-Refresh'),
        backgroundColor: Colors.transparent,
        flexibleSpace: const GlassTopBar(),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    AppBreakpoints.isMobile(context)
                        ? AppDimens.space16
                        : AppDimens.space32,
                    topInset + AppDimens.headerContentGap,
                    AppBreakpoints.isMobile(context)
                        ? AppDimens.space16
                        : AppDimens.space32,
                    AppDimens.space24,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth > 720 ? 640 : double.infinity,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        PdfSourceHeroCard(
                          icon: Icons.update,
                          title: 'SAP Attendance Sync',
                          subtitle: paused
                              ? 'Automatic checks are paused. You can still fetch attendance manually.'
                              : enrolled
                              ? 'Your attendance refreshes on this device when you open the app.'
                              : 'Let AttendEase fetch your attendance for you, right on your phone.',
                        ),
                        const SizedBox(height: AppDimens.space24),

                        if (lastError == 'invalid_credentials')
                          Padding(
                            padding: const EdgeInsets.only(bottom: AppDimens.space16),
                            child: _noticeCard(
                              theme,
                              c.danger,
                              Icons.error_outline,
                              'The portal rejected your saved password. Update '
                              'it below to fetch attendance from SAP.',
                            ),
                          ),

                        _sectionHeader('HOW IT WORKS', theme),
                        const SizedBox(height: AppDimens.space10),
                        _howItWorksCard(theme),

                        const SizedBox(height: AppDimens.space24),
                        _sectionHeader(
                          enrolled ? 'YOUR SVKM ACCOUNT' : 'CONNECT YOUR SVKM ACCOUNT',
                          theme,
                        ),
                        const SizedBox(height: AppDimens.space10),
                        enrolled
                            ? _enrolledCard(theme, paused: paused)
                            : _enrollForm(theme),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _sectionHeader(String text, ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.only(left: AppDimens.space4),
      child: Text(
        text,
        style: theme.textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
        ),
      ),
    );
  }

  Widget _card({required ThemeData theme, required Widget child}) {
    return Material(
      color: theme.cardColor,
      shape: GlassBorder(
        borderRadius: AppDimens.brLg,
        brightness: theme.brightness,
      ),
      child: child,
    );
  }

  Widget _howItWorksCard(ThemeData theme) {
    return _card(
      theme: theme,
      child: Padding(
        padding: const EdgeInsets.all(AppDimens.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'When you open AttendEase, the app signs in to the SVKM portal as '
              'you, downloads your attendance report and updates your numbers — '
              'all on your phone, with no manual download. It only refreshes '
              'when your data has gone stale (and between 6 PM and 7 AM, when '
              'the portal allows downloads), so it stays light on the portal.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: AppDimens.space12),
            // The disclosure is collapsed by default: the trade-off is stated
            // in one line, and the details are there for anyone who wants them.
            InkWell(
              borderRadius: AppDimens.brSm,
              onTap: () => setState(() => _disclosed = !_disclosed),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppDimens.space4),
                child: Row(
                  children: [
                    Icon(
                      _disclosed
                          ? Icons.expand_less
                          : Icons.expand_more,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: AppDimens.space8),
                    Text(
                      'What happens to my SVKM password?',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            AnimatedCrossFade(
              duration: const Duration(milliseconds: 180),
              crossFadeState: _disclosed
                  ? CrossFadeState.showSecond
                  : CrossFadeState.showFirst,
              firstChild: const SizedBox(width: double.infinity),
              secondChild: Padding(
                padding: const EdgeInsets.only(top: AppDimens.space8),
                child: Text(
                  'Your password is stored only on this device, in its secure '
                  'keystore (Android Keystore / iOS Keychain) — it is never sent '
                  'to any server and never leaves your phone. It is used only to '
                  'sign in to the SVKM portal directly from your device. '
                  'Disconnecting SAP Portal removes it, and the downloaded PDF '
                  'is parsed on-device and never saved.',
                  style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _enrollForm(ThemeData theme) {
    return _card(
      theme: theme,
      child: Padding(
        padding: const EdgeInsets.all(AppDimens.space16),
        child: Form(
          key: _formKey,
          child: Column(
            children: [
              TextFormField(
                controller: _usernameController,
                decoration: const InputDecoration(
                  labelText: 'SVKM ID',
                  hintText: 'e.g. 40721240035',
                  prefixIcon: Icon(Icons.badge_outlined),
                ),
                textInputAction: TextInputAction.next,
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Enter your SVKM ID.' : null,
              ),
              const SizedBox(height: AppDimens.space16),
              TextFormField(
                controller: _passwordController,
                obscureText: _obscure,
                decoration: InputDecoration(
                  labelText: 'SVKM Portal Password',
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                    ),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
                validator: (v) =>
                    (v == null || v.isEmpty) ? 'Enter your portal password.' : null,
                onFieldSubmitted: (_) => _busy ? null : _enroll(),
              ),
              const SizedBox(height: AppDimens.space20),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _busy ? null : _enroll,
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync),
                  label: const Text('Enable Auto-Refresh'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _enrolledCard(ThemeData theme, {required bool paused}) {
    final masked = (_status['usernameMasked'] as String?) ?? '••••';
    return _card(
      theme: theme,
      child: Padding(
        padding: const EdgeInsets.all(AppDimens.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  paused ? Icons.pause_circle_outline : Icons.check_circle,
                  color: paused ? theme.colorScheme.primary : Colors.green.shade600,
                  size: 20,
                ),
                const SizedBox(width: AppDimens.space8),
                Expanded(
                  child: Text(
                    paused
                        ? 'Auto-refresh is paused for $masked'
                        : 'Auto-refresh is on for $masked',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppDimens.space8),
            Text(
              paused
                  ? 'Your SAP login is saved. Automatic checks stay paused until you resume.'
                  : _junior
                  ? 'Junior College: fetches your current year, FYJC or SYJC, from '
                      '1 June to today.'
                  : 'Fetches your current semester. Semester dates follow the SVKM '
                      'calendar: odd semesters June–October, even semesters '
                      'November–March.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: AppDimens.space12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _busy ? null : () => _setPaused(!paused),
                style: _actionButtonStyle,
                icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                label: _oneLine(paused ? 'Resume Auto-Refresh' : 'Pause Auto-Refresh'),
              ),
            ),
            if (!paused) ...[
              const Divider(height: AppDimens.space24),
              _nightlySection(theme),
            ],
            const Divider(height: AppDimens.space24),
            GlassGroup(child: Column(children: [Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _refreshNow,
                    style: _actionButtonStyle,
                    icon: const Icon(Icons.cloud_download_outlined),
                    label: _oneLine('Fetch Now'),
                  ),
                ),
                const SizedBox(width: AppDimens.space12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _updatePassword,
                    style: _actionButtonStyle,
                    icon: const Icon(Icons.password),
                    label: _oneLine('Password'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppDimens.space12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _disconnect,
                style: _actionButtonStyle.copyWith(
                  foregroundColor: WidgetStatePropertyAll(
                    GlassButtons.danger(theme.brightness),
                  ),
                ),
                icon: const Icon(Icons.link_off),
                label: _oneLine('Disconnect SAP Portal'),
              ),
            ),
            ])),
          ],
        ),
      ),
    );
  }

  /// Shared by the account card's buttons so they're all the same height. The
  /// theme's 24px side padding plus the icon left too little room in a
  /// half-width button: "Fetch Now" wrapped to two lines and its button grew
  /// taller than "Password" beside it.
  static final ButtonStyle _actionButtonStyle = OutlinedButton.styleFrom(
    minimumSize: const Size.fromHeight(52),
    padding: const EdgeInsets.symmetric(horizontal: 12),
  );

  /// A button label that never wraps; it shrinks to fit on very narrow
  /// screens or with large system font sizes instead.
  static Widget _oneLine(String text) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(text, maxLines: 1, softWrap: false),
  );

  Widget _noticeCard(
    ThemeData theme,
    Color color,
    IconData icon,
    String text,
  ) {
    return Container(
      padding: const EdgeInsets.all(AppDimens.space12),
      decoration: Glass.tinted(color),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: AppDimens.space8),
          Expanded(
            child: Text(text, style: theme.textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}

/// Owns its own TextEditingController so the field's controller is disposed by
/// the dialog's own State (after the close animation), not eagerly by the
/// caller — eager disposal was leaving the exiting TextField with a dead
/// controller and freezing the app on Cancel.
class _UpdatePasswordDialog extends StatefulWidget {
  const _UpdatePasswordDialog();

  @override
  State<_UpdatePasswordDialog> createState() => _UpdatePasswordDialogState();
}

class _UpdatePasswordDialogState extends State<_UpdatePasswordDialog> {
  final _controller = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Update SAP password'),
      content: TextField(
        controller: _controller,
        obscureText: _obscure,
        autofocus: true,
        onSubmitted: (v) => Navigator.of(context).pop(v),
        decoration: InputDecoration(
          labelText: 'New SVKM portal password',
          suffixIcon: IconButton(
            icon: Icon(_obscure
                ? Icons.visibility_outlined
                : Icons.visibility_off_outlined),
            onPressed: () => setState(() => _obscure = !_obscure),
          ),
        ),
      ),
      actions: dialogActions([
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Update'),
        ),
      ]),
    );
  }
}
