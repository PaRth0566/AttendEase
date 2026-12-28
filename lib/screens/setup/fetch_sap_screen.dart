import 'dart:async';
import 'dart:math' show Random;

import '../../router/app_router.dart';
import '../../widgets/glass_app_bar.dart';
import 'sap_pending_screen.dart';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../services/auto_refresh_service.dart';
import '../../services/haptics.dart';
import '../../services/local_pdf_parser.dart';
import '../../services/notification_service.dart';
import '../../services/portal/portal_credentials_store.dart';
import '../../services/portal/portal_scraper.dart';
import '../../services/scheduled_fetch_service.dart';
import '../../theme/app_breakpoints.dart';
import '../../theme/app_dimens.dart';
import '../../widgets/app_time_picker.dart';
import '../../widgets/battery_notices.dart';
import '../../widgets/callout_box.dart';
import '../../widgets/pdf_source_widgets.dart';
import '../../theme/glass_surface.dart';

/// Setup option: fetch attendance straight from the SVKM portal with the
/// student's id + password, on this device. Scrapes the portal, parses the PDF
/// locally, and hands the parsed data to the same `/setup/basic` wizard the
/// "Smart PDF Extraction" path uses — so the only difference is where the PDF
/// came from. Credentials are optionally kept in the device keystore to power
/// ongoing auto-refresh; nothing is ever sent to a server.
class FetchSapScreen extends StatefulWidget {
  const FetchSapScreen({super.key, this.now});
  final DateTime Function()? now;

  @override
  State<FetchSapScreen> createState() => _FetchSapScreenState();
}

class _FetchSapScreenState extends State<FetchSapScreen> {
  final _formKey = GlobalKey<FormState>();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _busy = false;
  DateTime get _now => widget.now?.call() ?? DateTime.now();
  late DateTime _opened;
  late bool _daytime;
  TimeOfDay _firstTime = ScheduledFetchService.randomFirstTime(Random());
  bool _obscure = true;
  bool _keepSignedIn = true;

  // The nightly fetch, offered here so it's set up with the login. It needs
  // the saved login, so it only applies while "Keep me signed in" is ticked.
  bool _nightly = true;
  // This phone's own random time, until the student picks another.
  TimeOfDay? _nightlyTime;
  bool _timePicked = false;

  static const Duration _parseTimeout = Duration(seconds: 25);

  @override
  void initState() {
    super.initState();
    _opened = _now;
    _daytime = !const AutoRefreshService().isWithinFetchWindow(_opened);
    ScheduledFetchService.load().then((schedule) {
      if (mounted) setState(() => _nightlyTime ??= schedule.time);
    });
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  /// Every message here is a problem, so each one carries the error haptic.
  void _snack(String text) {
    if (!mounted) return;
    Haptics.error();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 4)),
    );
  }

  Future<void> _fetch() async {
    if (!_formKey.currentState!.validate()) {
      Haptics.error();
      return;
    }
    if (_busy) return;
    if (!_daytime && !const AutoRefreshService().isWithinFetchWindow(_now)) {
      setState(() {
        _opened = _now;
        _daytime = true;
      });
      return;
    }
    setState(() => _busy = true);
    try {
      final id = _usernameController.text.trim();
      final pass = _passwordController.text;

      if (_daytime) {
        final warning = await const AutoRefreshService().enroll(id, pass);
        if (!mounted) return;
        await ScheduledFetchService.queueFirstFetch(_opened, _firstTime);
        if (!mounted) return;
        try {
          await NotificationService.requestPermission();
        } catch (error) {
          debugPrint('Notification permission unavailable: $error');
        }
        if (!mounted) return;
        AppRouter.invalidateDataCache();
        Haptics.success();
        if (warning != null) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(warning)));
        }
        context.go(SapPendingScreen.routePath);
        return;
      }
      // Degree or junior college, the current semester or term, and its dates
      // all come from the portal's own dropdowns and the semester calendar —
      // nothing for the student to pick.
      final report = await const PortalScraper().fetchSemesterReport(id, pass);
      final data =
          await LocalPdfParser.extractAttendanceFromPdf(report.bytes).timeout(_parseTimeout);
      // The portal named the semester; a header without one still lands right.
      if (isJuniorTerm(report.semester)) {
        data['collegeType'] = 'junior';
        data['term'] ??= periodName(report.semester);
      } else if (data['semesterNumber'] == null) {
        data['semesterNumber'] = report.semester;
        data['semester'] = 'Semester ${report.semester}';
      }

      // Remember which semester is current (older ones can be fetched later
      // from their empty dashboard) and, unless the student opted out, keep
      // the login on-device for auto-refresh. Nothing leaves the phone.
      await const AutoRefreshService().setCurrentSemester(report.semester);
      if (_keepSignedIn) await const PortalCredentialsStore().write(id, pass);
      if (_keepSignedIn && _nightly) await _scheduleNightly();

      if (!mounted) return;
      Haptics.success();
      // Same destination as the PDF-upload path: the parsed data prefills the
      // setup wizard for the student to confirm.
      context.go('/setup/basic', extra: data);
    } on PortalException catch (e) {
      _snack(e.userMessage);
    } on FormatException catch (e) {
      _snack(e.message);
    } on TimeoutException {
      _snack('The report took too long to read. Please try again.');
    } catch (_) {
      _snack('Something went wrong. Please try again.');
    } finally {
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  /// Turns the nightly fetch on for the chosen time once the login is saved.
  /// Best effort: setup carries on whatever happens here, and it can be
  /// changed later in Profile → Auto-Refresh from SAP.
  Future<void> _scheduleNightly() async {
    try {
      await NotificationService.requestPermission();
      await ScheduledFetchService.enable(
        _nightlyTime ?? (await ScheduledFetchService.load()).time,
      );
    } catch (e) {
      debugPrint('[Setup] nightly fetch not scheduled: $e');
    }
  }

  /// Picks the nightly time; only 6:00 PM – 6:59 AM, when the portal serves
  /// reports.
  Future<void> _pickNightlyTime() async {
    final current = _nightlyTime;
    if (current == null) return;
    final picked = await showAppTimePicker(
      context: context,
      initialTime: current,
      helpText: 'Fetch every night at (6 PM – 7 AM)',
    );
    if (picked == null || !mounted) return;
    if (!ScheduledFetchService.isAllowedTime(picked)) {
      _snack('Pick a time between 6:00 PM and 6:59 AM — the SVKM portal only '
          'allows attendance downloads then.');
      return;
    }
    setState(() {
      _nightlyTime = picked;
      _timePicked = true;
    });
  }

  Widget _nightlyOption(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CheckboxListTile(
          value: _nightly,
          onChanged: (v) {
            Haptics.selection();
            setState(() => _nightly = v ?? true);
          },
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          title: const Text('Fetch automatically every night'),
          subtitle: const Text(
            'And send me a notification, even if I forget to open the app. '
            'It\'s silent from 10 PM to 7 AM.',
          ),
        ),
        if (_nightly) ...[
          const SizedBox(height: AppDimens.space4),
          _nightlyTimeCard(theme),
          const BatteryUnrestrictedNotice(),
        ],
      ],
    );
  }

  Widget _nightlyTimeCard(ThemeData theme) {
    final accent = theme.colorScheme.primary;
    final time = _nightlyTime;
    return Material(
      color: accent.withValues(alpha: 0.10),
      shape: GlassBorder(
        borderRadius: AppDimens.brMd,
        brightness: theme.brightness,
        tint: accent,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: time == null ? null : _pickNightlyTime,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppDimens.space12,
            vertical: AppDimens.space8,
          ),
          child: Row(
            children: [
              Icon(Icons.schedule_rounded, size: 22, color: accent),
              const SizedBox(width: AppDimens.space12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Nightly time', style: theme.textTheme.titleSmall),
                    const SizedBox(height: AppDimens.space2),
                    Wrap(
                      spacing: AppDimens.space8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          time?.format(context) ?? '…',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          _timePicked ? 'Custom time' : 'Auto-assigned',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppDimens.space8),
              Tooltip(
                message: 'Change nightly fetch time',
                child: Icon(Icons.edit_outlined, size: 20, color: accent),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(canPop: !_busy, child: Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      extendBodyBehindAppBar: true,
      appBar: GlassAppBar(
        flexibleSpace: const GlassTopBar(),
        title: const Text('Fetch from SAP'),
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: theme.textTheme.bodyLarge?.color,
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                AppBreakpoints.isMobile(context) ? 20 : 40,
                GlassTopBar.inset(context) + 12,
                AppBreakpoints.isMobile(context) ? 20 : 40,
                24 + MediaQuery.viewPaddingOf(context).bottom,
              ),
              child: _busy ? _busyView(theme) : _formView(theme),
            ),
          ),
        ),
      ),
    ));
  }

  Widget _busyView(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.only(top: 80),
      child: Column(
        children: [
          CircularProgressIndicator(color: theme.colorScheme.primary),
          const SizedBox(height: 16),
          Text(
            _daytime ? 'Setting up your first SAP fetch...' : 'Signing in and fetching from SAP…',
            style: TextStyle(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickFirstFetchTime() async {
    final time = await showAppTimePicker(
      context: context,
      initialTime: _firstTime,
      helpText: 'First fetch in IST (6 PM to 7 AM)',
    );
    if (time == null || !mounted) return;
    if (!ScheduledFetchService.isAllowedTime(time)) {
      _snack('Choose a time from 6:00 PM to 6:59 AM IST.');
      return;
    }
    setState(() => _firstTime = time);
  }

  Widget _firstFetchCard(ThemeData theme) {
    final day = _firstTime.hour < 7 ? 'Tomorrow' : 'Today';
    return CalloutBox(
      kind: CalloutKind.info,
      icon: Icons.schedule_rounded,
      title: 'First fetch time (IST)',
      badge: 'One-time',
      message: '$day at ${_firstTime.format(context)}',
      onTap: _pickFirstFetchTime,
      trailing: Tooltip(
        message: 'Change time',
        child: Icon(
          Icons.edit_outlined,
          color: theme.colorScheme.primary,
          size: 20,
        ),
      ),
    );
  }

  Widget _formView(ThemeData theme) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_daytime)
            const PdfSourceHeroCard(
              icon: Icons.schedule_rounded,
              title: 'Schedule your first fetch',
              subtitle: 'SAP only releases attendance between 6 PM and 7 AM IST. '
                  'We will fetch your report when the portal opens.',
            )
          else const PdfSourceHeroCard(
            icon: Icons.cloud_download_rounded,
            title: 'Fetch from SAP',
            subtitle:
                'Sign in with your SVKM portal ID and password, and AttendEase '
                'pulls your attendance for you — right on your phone.',
            steps: [
              PdfSourceStep('Sign in'),
              PdfSourceStep('Details'),
              PdfSourceStep('Done'),
            ],
            currentStep: 1,
          ),
          const SizedBox(height: AppDimens.space16),
          const CalloutBox(
            kind: CalloutKind.info,
            title: 'Private:',
            message:
                'Your password is used only on this device to sign in to the '
                'SVKM portal. It is never sent to any server.',
          ),
          const SizedBox(height: AppDimens.space24),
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
                icon: Icon(_obscure
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
            validator: (v) =>
                (v == null || v.isEmpty) ? 'Enter your portal password.' : null,
            onFieldSubmitted: (_) => _busy ? null : _fetch(),
          ),
          const SizedBox(height: AppDimens.space8),
          if (_daytime) ...[
            const SizedBox(height: AppDimens.space16),
            _firstFetchCard(theme),
            const SizedBox(height: AppDimens.space12),
            const Text('Scheduling saves your SAP login securely on this phone and enables '
                'nightly updates at a separate time. You can disconnect in Profile.'),
            const BatteryUnrestrictedNotice(),
          ] else CheckboxListTile(
            value: _keepSignedIn,
            onChanged: (v) {
              Haptics.selection();
              setState(() => _keepSignedIn = v ?? true);
            },
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            title: const Text('Keep me signed in to auto-refresh attendance'),
            subtitle: const Text(
              'Stored only on this device, in its secure keystore.',
            ),
          ),
          if (!_daytime && _keepSignedIn) _nightlyOption(theme),
          const SizedBox(height: AppDimens.space8),
          Text(
            'Degree or Junior College, AttendEase works it out from your login and '
            'fetches your current semester or year. Older ones can be fetched '
            'later from their dashboard.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: AppDimens.space16),
          FilledButton.icon(
            onPressed: _busy ? null : _fetch,
            icon: const Icon(Icons.cloud_download_outlined),
            label: Text(_daytime ? 'Schedule first fetch' : 'Fetch & Continue'),
          ),
        ],
      ),
    );
  }
}


