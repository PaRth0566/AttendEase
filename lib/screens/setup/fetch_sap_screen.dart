import 'dart:async';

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
import '../../widgets/battery_unrestricted_notice.dart';
import '../../widgets/callout_box.dart';
import '../../widgets/college_section_selector.dart';
import '../../widgets/pdf_source_widgets.dart';

/// Setup option: fetch attendance straight from the SVKM portal with the
/// student's id + password, on this device. Scrapes the portal, parses the PDF
/// locally, and hands the parsed data to the same `/setup/basic` wizard the
/// "Smart PDF Extraction" path uses — so the only difference is where the PDF
/// came from. Credentials are optionally kept in the device keystore to power
/// ongoing auto-refresh; nothing is ever sent to a server.
class FetchSapScreen extends StatefulWidget {
  const FetchSapScreen({super.key});

  @override
  State<FetchSapScreen> createState() => _FetchSapScreenState();
}

class _FetchSapScreenState extends State<FetchSapScreen> {
  final _formKey = GlobalKey<FormState>();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  bool _keepSignedIn = true;

  /// Junior college (11th/12th) and degree use different forms on the portal.
  PortalProgram _program = PortalProgram.degree;
  bool get _isJunior => _program == PortalProgram.junior;

  // The nightly fetch, offered here so it's set up with the login. It needs
  // the saved login, so it only applies while "Keep me signed in" is ticked.
  bool _nightly = true;
  TimeOfDay _nightlyTime = ScheduledFetchService.defaultTime;

  static const Duration _parseTimeout = Duration(seconds: 25);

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

  // PLACEHOLDER_FETCH_BODY

  Future<void> _fetch() async {
    if (!_formKey.currentState!.validate()) {
      Haptics.error();
      return;
    }
    if (!const AutoRefreshService().isWithinFetchWindow()) {
      _snack('The SVKM portal only allows downloads between 6 PM and 7 AM. '
          'Try this evening, or use "Smart PDF Extraction" or "Manual" for now.');
      return;
    }
    setState(() => _busy = true);
    try {
      final id = _usernameController.text.trim();
      final pass = _passwordController.text;

      // The current semester and its dates come from the portal's own
      // dropdowns and the semester calendar — nothing for the student to pick.
      final report = await const PortalScraper()
          .fetchSemesterReport(id, pass, program: _program);
      final data =
          await LocalPdfParser.extractAttendanceFromPdf(report.bytes).timeout(_parseTimeout);
      // The portal named the semester; a header without one still lands right.
      if (_isJunior) {
        data['collegeType'] = 'junior';
        data['term'] ??= periodName(report.semester);
      } else if (data['semesterNumber'] == null) {
        data['semesterNumber'] = report.semester;
        data['semester'] = 'Semester ${report.semester}';
      }

      // Remember which semester is current (older ones can be fetched later
      // from their empty dashboard) and, unless the student opted out, keep
      // the login on-device for auto-refresh. Nothing leaves the phone.
      await const AutoRefreshService().setProgram(_program);
      await const AutoRefreshService().setCurrentSemester(report.semester);
      if (_keepSignedIn) await const PortalCredentialsStore().write(id, pass);
      if (_keepSignedIn && _nightly) await _scheduleNightly();

      if (!mounted) return;
      Haptics.success();
      // Same destination as the PDF-upload path: the parsed data prefills the
      // setup wizard for the student to confirm.
      context.go('/setup/basic', extra: data);
    } on PortalException catch (e) {
      _snack(switch (e.code) {
        'wrong_program' => '${e.userMessage} Change College Section and try again.',
        _ => e.userMessage,
      });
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
      await ScheduledFetchService.enable(_nightlyTime);
    } catch (e) {
      debugPrint('[Setup] nightly fetch not scheduled: $e');
    }
  }

  /// Picks the nightly time; only 6:00 PM – 6:59 AM, when the portal serves
  /// reports.
  Future<void> _pickNightlyTime() async {
    final picked = await showAppTimePicker(
      context: context,
      initialTime: _nightlyTime,
      helpText: 'Fetch every night at (6 PM – 7 AM)',
    );
    if (picked == null || !mounted) return;
    if (!ScheduledFetchService.isAllowedTime(picked)) {
      _snack('Pick a time between 6:00 PM and 6:59 AM — the SVKM portal only '
          'allows attendance downloads then.');
      return;
    }
    setState(() => _nightlyTime = picked);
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
            'And send me a notification, even if I forget to open the app.',
          ),
        ),
        if (_nightly)
          ListTile(
            contentPadding: const EdgeInsets.only(left: 56),
            onTap: _pickNightlyTime,
            leading: const Icon(Icons.schedule_rounded),
            title: const Text('Time'),
            subtitle: Text(
              'Between 6:00 PM and 6:59 AM',
              style: theme.textTheme.bodySmall,
            ),
            trailing: Text(
              _nightlyTime.format(context),
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        if (_nightly) const BatteryUnrestrictedNotice(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: const Text('Fetch from SAP'),
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: theme.textTheme.bodyLarge?.color,
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(
                horizontal: AppBreakpoints.isMobile(context) ? 24 : 40,
                vertical: 24,
              ),
              child: _busy ? _busyView(theme) : _formView(theme),
            ),
          ),
        ),
      ),
    );
  }

  Widget _busyView(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.only(top: 80),
      child: Column(
        children: [
          CircularProgressIndicator(color: theme.colorScheme.primary),
          const SizedBox(height: 16),
          Text(
            'Signing in and fetching from SAP…',
            style: TextStyle(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  // PLACEHOLDER_FETCH_FORM

  Widget _formView(ThemeData theme) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PdfSourceHeroCard(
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
          CollegeSectionSelector(
            isJunior: _isJunior,
            onChanged: (junior) => setState(() =>
                _program = junior ? PortalProgram.junior : PortalProgram.degree),
          ),
          const SizedBox(height: AppDimens.space16),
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
          CheckboxListTile(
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
          if (_keepSignedIn) _nightlyOption(theme),
          const SizedBox(height: AppDimens.space8),
          Text(
            _isJunior
                ? 'AttendEase fetches your current year, FYJC or SYJC, from 1 June '
                    'to today.'
                : 'AttendEase fetches your current semester. Older semesters can be '
                    'fetched later from their dashboard.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: AppDimens.space16),
          FilledButton.icon(
            onPressed: _busy ? null : _fetch,
            icon: const Icon(Icons.cloud_download_outlined),
            label: const Text('Fetch & Continue'),
          ),
        ],
      ),
    );
  }
}


