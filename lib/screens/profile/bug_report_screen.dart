import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../services/haptics.dart';
import '../../theme/app_breakpoints.dart';
import '../../theme/app_dimens.dart';
import '../../widgets/app_buttons.dart';
import '../../widgets/callout_box.dart';
import '../../widgets/glass_app_bar.dart';
import '../../widgets/pdf_source_widgets.dart';
import '../../theme/glass_surface.dart';

class BugReportScreen extends StatefulWidget {
  const BugReportScreen({super.key});

  @override
  State<BugReportScreen> createState() => _BugReportScreenState();
}

class _BugReportScreenState extends State<BugReportScreen> {
  final _titleController = TextEditingController();
  final _descController = TextEditingController();
  bool _isSubmitting = false;

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _submitBugReport() async {
    if (_isSubmitting) return;
    final title = _titleController.text.trim();
    final desc = _descController.text.trim();

    if (title.isEmpty || desc.isEmpty) {
      Haptics.error();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please fill out both the title and description.')),
      );
      return;
    }

    if (title.length > 200 || desc.length > 5000) {
      Haptics.error();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Title or description is too long.')),
      );
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      // Offline, Firestore keeps the report and never answers, which left this
      // button spinning for good.
      final connection = await Connectivity().checkConnectivity();
      if (connection.contains(ConnectivityResult.none)) {
        if (!mounted) return;
        Haptics.error();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No internet connection. Your report is still here, so try again once you are online.')),
        );
        return;
      }
      final user = FirebaseAuth.instance.currentUser;
      final uid = user?.uid ?? 'unknown_uid';
      await FirebaseFirestore.instance.collection('bug_reports').add({
        'title': title,
        'description': desc,
        'uid': uid,
        'timestamp': FieldValue.serverTimestamp(),
        'status': 'open',
      }).timeout(const Duration(seconds: 20));

      if (!mounted) return;
      Haptics.success();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bug report submitted successfully! Thank you.')),
      );
      _close();
    } on TimeoutException {
      // Firestore has it queued and sends it by itself; sending again would
      // file it twice.
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Your connection is slow. The report will be sent as soon as it gets through.')),
      );
      _close();
    } catch (e) {
      if (!mounted) return;
      Haptics.error();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to submit bug report. Please check your connection and try again.')),
      );
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  /// Leaves the page, unless the student already has.
  void _close() {
    if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      resizeToAvoidBottomInset: true,
      extendBodyBehindAppBar: true,
      appBar: GlassAppBar(
        flexibleSpace: const GlassTopBar(),
        title: const Text('Report a Bug'),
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Sibling of the Sync / Upload screens (§11): same hero card,
                  // no step indicator — this is a one-step form.
                  const PdfSourceHeroCard(
                    icon: Icons.bug_report_rounded,
                    title: 'Found a problem?',
                    subtitle:
                        "Tell us what went wrong and we'll look into it.",
                  ),
                  const SizedBox(height: AppDimens.space16),

                  // Only the account id is attached (see _submitBugReport) — do
                  // not claim device/version details that are not sent.
                  const CalloutBox(
                    kind: CalloutKind.info,
                    title: 'Note:',
                    message:
                        'Your account is attached so we can follow up on your '
                        'report.',
                  ),
                  const SizedBox(height: AppDimens.space24),

                  Text(
                    'Describe the issue',
                    style: theme.textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: AppDimens.space16),

                  Container(
                    padding: const EdgeInsets.all(AppDimens.space16),
                    decoration: Glass.card(context),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _fieldLabel('Brief Title', theme),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _titleController,
                          maxLength: 200,
                          textInputAction: TextInputAction.next,
                          decoration: _fieldDecoration(
                            theme,
                            hint: 'E.g. App crashes on login',
                          ),
                        ),
                        const SizedBox(height: AppDimens.space12),
                        _fieldLabel('Detailed Description', theme),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _descController,
                          minLines: 4,
                          maxLines: 6,
                          maxLength: 5000,
                          textInputAction: TextInputAction.newline,
                          decoration: _fieldDecoration(
                            theme,
                            hint:
                                'Please describe the bug and how to reproduce '
                                'it...',
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppDimens.space24),

                  PrimaryButton(
                    label: 'Submit Bug Report',
                    icon: Icons.send_rounded,
                    loading: _isSubmitting,
                    onPressed: _submitBugReport,
                  ),
                  const SizedBox(height: AppDimens.space24),

                  const ReassuranceCard(
                    title: 'We only receive what you type here.',
                    subtitle: 'No screenshots or files are sent automatically.',
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fieldLabel(String text, ThemeData theme) {
    return Text(
      text,
      style: theme.textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w600,
        color: theme.textTheme.bodyMedium?.color,
      ),
    );
  }

  InputDecoration _fieldDecoration(ThemeData theme, {required String hint}) {
    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppDimens.radiusMd),
          borderSide: BorderSide(color: color, width: width),
        );
    return InputDecoration(
      hintText: hint,
      filled: true,
      fillColor: Glass.sunken(theme.brightness),
      border: border(theme.dividerColor),
      enabledBorder: border(theme.dividerColor),
      focusedBorder: border(theme.colorScheme.primary, 1.5),
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    );
  }
}
