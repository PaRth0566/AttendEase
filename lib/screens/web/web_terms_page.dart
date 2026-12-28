import 'package:flutter/material.dart';

import 'web_help_layout.dart';
import 'web_ui.dart';

class WebTermsPage extends StatelessWidget {
  const WebTermsPage({super.key});

  static const _sections = [
    (
      'Attendance estimates and official records',
      'AttendEase is an independent planning tool. SVKM, its colleges and affiliated institutions do not operate or endorse it. Your institution controls official attendance and academic eligibility. Check its records and attendance rules before deciding to miss a lecture.\n\n'
          'Skip budgets and term projections depend on the report, attendance targets, timetable and term end date you use. Holidays, timetable changes and late attendance updates can change the result. Calendar edits and saved simulations apply inside AttendEase only.',
    ),
    (
      'Reports you import',
      'Import only reports you own or have permission to use. Supported SAP attendance PDFs are processed on your device. On the public website, the parsed report, settings and edits remain in the browser profile where you imported them.\n\n'
          'If a PDF format is unsupported, the website may offer optional AI analysis after you sign in. If you approve the upload, the analysis service and Google Gemini process the PDF and return subject totals. Review them against the source report before relying on them.',
    ),
    (
      'Connecting to SAP on Android',
      'You may authorize AttendEase to download your own attendance report directly from the SVKM portal. Direct fetch is read-only and subject to SAP availability and your institution’s portal rules. You can also download the PDF yourself and import it.\n\n'
          'If you save your SAP login, Android stores it in encrypted storage on your phone. Automatic checks and nightly fetch use that login from your device. Pause automatic checks or choose Disconnect SAP Portal in Profile to remove the saved login.',
    ),
    (
      'Accounts, backups and deletion',
      'The public website works without an AttendEase account. Android and the signed-in web app support Firebase sign-in and attendance backup and restore. Keep your account and device secure, especially on shared computers.\n\n'
          'You can delete a browser report from the public website’s Profile or close your AttendEase account through Account Settings. See Delete Account & Data for the steps and what happens to your records.',
    ),
    (
      'Availability and changes',
      'The service and its estimates are provided as available. Features may change or become unavailable, including when SAP, another provider or your device changes how it works. To the extent permitted by applicable law, AttendEase is not responsible for academic decisions or consequences arising from use of its estimates. Your rights under applicable law still apply.\n\n'
          'We publish changes to these terms on this page and update the date above.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return WebHelpLayout(
      title: 'Terms & Conditions',
      description: 'AttendEase for Android and web · Updated 5 December 2026',
      currentPath: '/web/terms',
      children: [
        SelectionArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              WebPanel(
                padding: EdgeInsets.all(webNarrow(context) ? 14 : 18),
                child: Text(
                  'By using AttendEase, you agree to these terms. Use your college’s official attendance records when making academic decisions.',
                  style: sans(15, p.ink, height: 1.55),
                ),
              ),
              for (final (title, body) in _sections) ...[
                const SizedBox(height: 24),
                const Hairline(),
                const SizedBox(height: 14),
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: display(21, p.ink, weight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: 8),
                Text(body, style: sans(15, p.muted, height: 1.65)),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
