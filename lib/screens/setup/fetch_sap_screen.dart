import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../services/auto_refresh_service.dart';
import '../../services/local_pdf_parser.dart';
import '../../services/portal/portal_credentials_store.dart';
import '../../services/portal/portal_scraper.dart';
import '../../theme/app_breakpoints.dart';
import '../../theme/app_dimens.dart';
import '../../widgets/callout_box.dart';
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

  // When the current semester started — the fetch runs from here to today. The
  // student sets it here and can change it later in Settings.
  late DateTime _termStart;

  static const Duration _parseTimeout = Duration(seconds: 25);

  @override
  void initState() {
    super.initState();
    _termStart = currentTermWindow().from;
    // Prefer a term start already saved (e.g. changed in Settings).
    AutoRefreshService().getTermStart().then((d) {
      if (d != null && mounted) setState(() => _termStart = d);
    });
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 4)),
    );
  }

  // PLACEHOLDER_FETCH_BODY

  Future<void> _fetch() async {
    if (!_formKey.currentState!.validate()) return;
    if (!const AutoRefreshService().isWithinFetchWindow()) {
      _snack('The SVKM portal only allows downloads between 6 PM and 7 AM. '
          'Try this evening, or use "Smart PDF Extraction" or "Manual" for now.');
      return;
    }
    setState(() => _busy = true);
    try {
      final id = _usernameController.text.trim();
      final pass = _passwordController.text;

      final bytes = await const PortalScraper().fetchAttendancePdf(
        id,
        pass,
        window: (
          from: formatPortalDate(_termStart),
          to: formatPortalDate(currentTermWindow().to),
        ),
      );
      final data =
          await LocalPdfParser.extractAttendanceFromPdf(bytes).timeout(_parseTimeout);

      // Remember the term start (every future fetch runs from it) and, unless
      // the student opted out, keep the login on-device for auto-refresh.
      // Either way nothing leaves the phone.
      await AutoRefreshService().setTermStart(_termStart);
      if (_keepSignedIn) await const PortalCredentialsStore().write(id, pass);

      if (!mounted) return;
      // Same destination as the PDF-upload path: the parsed data prefills the
      // setup wizard for the student to confirm.
      context.go('/setup/basic', extra: data);
    } on PortalException catch (e) {
      _snack(switch (e.code) {
        'invalid_credentials' => 'The SVKM portal rejected your ID or password.',
        'no_pdf' => 'No attendance report was found for the current term.',
        _ => 'Could not reach the SVKM portal. Check your connection and try again.',
      });
    } on TimeoutException {
      _snack('The report took too long to read. Please try again.');
    } catch (_) {
      _snack('Something went wrong. Please try again.');
    } finally {
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  Future<void> _pickTermStart() async {
    final latest = currentTermWindow().to;
    final picked = await showDatePicker(
      context: context,
      initialDate: _termStart,
      firstDate: DateTime(latest.year - 4, 1, 1),
      lastDate: latest,
    );
    if (picked != null) setState(() => _termStart = picked);
  }

  Widget _dateTile(ThemeData theme, String label, DateTime date, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: const Icon(Icons.event_outlined),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        ),
        child: Text(DateFormat('dd MMM yyyy').format(date)),
      ),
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
            onChanged: (v) => setState(() => _keepSignedIn = v ?? true),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            title: const Text('Keep me signed in to auto-refresh attendance'),
            subtitle: const Text(
              'Stored only on this device, in its secure keystore.',
            ),
          ),
          const SizedBox(height: AppDimens.space16),
          Text(
            'Semester start date',
            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppDimens.space4),
          Text(
            'When your current term began. AttendEase fetches from this date up '
            'to today. You can change it later in Settings.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: AppDimens.space12),
          _dateTile(theme, 'Start date', _termStart, _pickTermStart),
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


