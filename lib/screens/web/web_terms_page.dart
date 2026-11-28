import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../services/web_report_store.dart';
import '../../theme/app_breakpoints.dart';
import 'web_home_page.dart' show openExternal, kPlayUrl, kSapUrl;
import 'web_ui.dart';

/// Terms and Conditions page for AttendEase Web.
class WebTermsPage extends StatelessWidget {
  const WebTermsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = AppBreakpoints.isWebMobile(context);
    final hasReport = WebReportStore.instance.hasReport;

    return Scaffold(
      backgroundColor: p.paper,
      extendBodyBehindAppBar: true,
      appBar: PreferredSize(
        preferredSize: Size.fromHeight(narrow ? 57 : 69),
        child: const _TermsTopBar(),
      ),
      body: () {
        final scrollContent = SingleChildScrollView(
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          padding: EdgeInsets.fromLTRB(
            narrow ? 20 : 40,
            (narrow ? 56.0 : 68.0) + (narrow ? 28.0 : 48.0),
            narrow ? 20 : 40,
            narrow ? 40 : 64,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 780),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Back button
                  WebButton.secondary(
                    label: hasReport ? 'Back to Dashboard' : 'Back to Home',
                    compact: true,
                    icon: Icons.arrow_back_rounded,
                    onPressed: () =>
                        context.go(hasReport ? '/web/dashboard' : '/web/home'),
                  ),
                  SizedBox(height: narrow ? 24 : 32),

                  // Header
                  Text(
                    'Terms & Conditions',
                    style: display(
                      narrow ? 32 : 44,
                      p.ink,
                      weight: FontWeight.w700,
                      height: 1.1,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Last updated: October 2026  ·  AttendEase App & Web Portal',
                    style: sans(13.5, p.muted),
                  ),
                  SizedBox(height: narrow ? 28 : 40),
                  const Hairline(strong: true),
                  SizedBox(height: narrow ? 24 : 36),

                  // Intro callout
                  Container(
                    padding: EdgeInsets.all(narrow ? 18 : 24),
                    decoration: BoxDecoration(
                      color: p.sunken,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: p.rule),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              size: 20,
                              color: p.ink,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Please read carefully before using AttendEase.',
                                style: sans(
                                  14.5,
                                  p.ink,
                                  weight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'By accessing or using the AttendEase website or mobile app, uploading or '
                          'fetching attendance reports, or utilizing our planning tools, you agree to be '
                          'bound by these terms.',
                          style: sans(13.5, p.muted, height: 1.55),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: narrow ? 28 : 40),

                  // Sections
                  const _Section(
                    number: '01',
                    title: 'Accuracy and Liability Disclaimer',
                    content:
                        'AttendEase is engineered to provide precise, high-fidelity calculations and schedule '
                        'simulations based on the attendance reports you upload. However, our analytics, margin '
                        'calculations, and "bunk budgets" are provided strictly as tools for your personal '
                        'planning and informational convenience.\n\n'
                        'We assume no legal or institutional liability for any discrepancies between our '
                        'calculations and your university portal (such as the SVKM / Mithibai SAP portal), '
                        'nor for any academic consequences, attendance shortages, debarment, or administrative '
                        'disciplinary actions taken against you based on your reliance on these statistics.',
                  ),

                  const _Section(
                    number: '02',
                    title: 'User Responsibility',
                    content:
                        'You are solely responsible for verifying your actual, official attendance status '
                        'directly with your academic institution before making any academic decisions or '
                        'electing to miss any scheduled lectures or laboratory sessions.\n\n'
                        'AttendEase is an independent tool and is not an official system of SVKM, Mithibai '
                        'College, NM College, or any affiliated university or board.',
                  ),

                  const _Section(
                    number: '03',
                    title: 'Local Processing & Data Privacy',
                    content:
                        'AttendEase Web is built local-first. When you upload a standard attendance PDF, '
                        'the file is parsed and analyzed entirely within your browser on your device using '
                        'client-side WebAssembly and Dart code.\n\n'
                        'Your report, subject lists, attendance counts, and manual calendar marks are stored '
                        'exclusively in this browser\'s local storage (localStorage). No user account is created, '
                        'and your files are never transmitted to or stored on any server during standard operation. '
                        'Clearing your browser site data or clicking "Delete" in Profile removes your information instantly.',
                  ),

                  const _Section(
                    number: '04',
                    title: 'Optional AI Analysis Fallback',
                    content:
                        'If you upload a report format that cannot be decoded locally by the client-side parser, '
                        'you may be offered the choice to send the document for automated cloud AI analysis. '
                        'This occurs only after your explicit confirmation.\n\n'
                        'When submitted, the file is processed transiently and securely solely to parse lecture '
                        'and subject rows, and the structured result is returned to your browser. AttendEase does '
                        'not sell, monetize, or publicly distribute your personal academic files.',
                  ),

                  const _Section(
                    number: '05',
                    title: 'Data Security',
                    content:
                        'We implement standard browser sandbox safeguards and privacy-conscious design patterns. '
                        'Because data resides on your client machine, you are responsible for maintaining '
                        'the security of the device and browser profile you use to access AttendEase.',
                  ),

                  const _Section(
                    number: '06',
                    title: 'Modifications to the Service',
                    content:
                        'We reserve the right to improve, modify, or discontinue any aspect of AttendEase, '
                        'the app, or the web portal at any time without notice. We may also revise these '
                        'Terms and Conditions periodically; continued use of the app or website signifies '
                        'acceptance of the updated terms.',
                  ),

                  const _Section(
                    number: '07',
                    title: 'SAP Portal Access & Credentials (App)',
                    content:
                        'The AttendEase app can, at your choice, sign in to your institution\'s SAP student '
                        'portal (such as the SVKM / Mithibai portal) on your behalf to download your '
                        'attendance report. This happens entirely on your device, using the SAP ID and '
                        'password you enter.\n\n'
                        'Your portal credentials are stored only on your device, inside the operating '
                        'system\'s encrypted keystore (such as the Android Keystore). They are never '
                        'transmitted to, or stored on, AttendEase servers, and the sign-in goes directly '
                        'from your device to the portal. The fetch is read-only: the app only downloads your '
                        'own attendance report and never modifies or submits anything on the portal. You may '
                        'decline this feature and upload a PDF manually instead, and you can remove stored '
                        'credentials at any time, which erases them from the device.\n\n'
                        'By enabling portal access you authorize the app to use your credentials for this '
                        'single purpose on your device. You remain responsible for complying with your '
                        'institution\'s portal terms and acceptable-use policies. AttendEase is an '
                        'independent tool, is not affiliated with or endorsed by SVKM or any institution, '
                        'and cannot be held responsible for any action a portal operator may take in '
                        'connection with your account.',
                  ),

                  const _Section(
                    number: '08',
                    title: 'Account & Cloud Backup (App)',
                    content:
                        'When you use the app with an account, your extracted attendance data — not your '
                        'portal password, and not the report file itself — is saved to a private cloud '
                        'backup linked to your account, so you can restore it on another device. This backup '
                        'is protected by access rules that restrict it to your own account; it is not shared '
                        'with other users, your institution, or third parties, and it is never sold.\n\n'
                        'Your SAP report is parsed on your device and then discarded — only the resulting '
                        'attendance figures are stored. You can delete your data at any time from the '
                        'app\'s settings.',
                  ),

                  SizedBox(height: narrow ? 16 : 24),
                  const Hairline(),
                  SizedBox(height: narrow ? 24 : 32),

                  // Bottom action buttons
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    children: [
                      WebButton(
                        label: hasReport ? 'Return to Dashboard' : 'Go to Home',
                        icon: Icons.check_circle_outline_rounded,
                        onPressed: () => context.go(
                          hasReport ? '/web/dashboard' : '/web/home',
                        ),
                      ),
                      WebButton.secondary(
                        label: 'Android app',
                        leading: const GooglePlayIcon(size: 15),
                        trailing: const Icon(
                          Icons.arrow_outward_rounded,
                          size: 14,
                        ),
                        onPressed: () => openExternal(kPlayUrl),
                      ),
                      WebButton.secondary(
                        label: 'SAP portal',
                        leading: const SapPortalIcon(width: 22, height: 18),
                        trailing: const Icon(
                          Icons.arrow_outward_rounded,
                          size: 14,
                        ),
                        onPressed: () => openExternal(kSapUrl),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
        return narrow ? scrollContent : SelectionArea(child: scrollContent);
      }(),
    );
  }
}

class _TermsTopBar extends StatelessWidget {
  const _TermsTopBar();

  @override
  Widget build(BuildContext context) {
    final narrow = AppBreakpoints.isWebMobile(context);
    final hasReport = WebReportStore.instance.hasReport;

    return WebBlurBar(
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: narrow ? 20 : 40),
          child: SizedBox(
            height: narrow ? 56 : 68,
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: WebWordmark(
                      onTap: () =>
                          context.go(hasReport ? '/web/dashboard' : '/web/home'),
                    ),
                  ),
                ),
                const WebThemeToggle(),
                if (narrow)
                  AppTooltipIconButton(
                    glass: true,
                    tooltip: hasReport ? 'Dashboard' : 'Home',
                    icon: Icon(
                      hasReport
                          ? Icons.space_dashboard_outlined
                          : Icons.home_outlined,
                    ),
                    onPressed: () =>
                        context.go(hasReport ? '/web/dashboard' : '/web/home'),
                  )
                else ...[
                  const SizedBox(width: 10),
                  WebButton.secondary(
                    label: hasReport ? 'Dashboard' : 'Home',
                    compact: true,
                    icon: hasReport
                        ? Icons.space_dashboard_outlined
                        : Icons.home_outlined,
                    onPressed: () =>
                        context.go(hasReport ? '/web/dashboard' : '/web/home'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String number;
  final String title;
  final String content;

  const _Section({
    required this.number,
    required this.title,
    required this.content,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = AppBreakpoints.isWebMobile(context);

    return Padding(
      padding: EdgeInsets.only(bottom: narrow ? 28 : 36),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                number,
                style: display(
                  15,
                  p.muted,
                  weight: FontWeight.w700,
                  spacing: 0.5,
                ),
              ),
              const SizedBox(width: 10),
              Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  color: p.faint,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: display(
                    narrow ? 19 : 22,
                    p.ink,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(content, style: sans(narrow ? 14 : 15, p.muted, height: 1.65)),
        ],
      ),
    );
  }
}
