import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/web_report_store.dart';
import '../../theme/app_breakpoints.dart';
import 'android_app_prompt.dart';
import 'web_ui.dart';
import 'web_upload_panel.dart';

const kPlayUrl =
    'https://play.google.com/store/apps/details?id=com.parthm.attendease';
const kSapUrl = 'https://sdc-sppap1.svkm.ac.in:50001/irj/portal';

Future<void> openExternal(String url) =>
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

/// The public landing page. Uploading happens right here, then the visitor is
/// taken into the dashboard / calendar / profile shell.
class WebHomePage extends StatefulWidget {
  const WebHomePage({super.key});

  @override
  State<WebHomePage> createState() => _WebHomePageState();
}

class _WebHomePageState extends State<WebHomePage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => maybePromptAndroidApp(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return ListenableBuilder(
      listenable: WebReportStore.instance,
      builder: (context, _) => Scaffold(
        backgroundColor: p.paper,
        // The bar floats over the page so the hero blurs as it scrolls under.
        extendBodyBehindAppBar: true,
        appBar: PreferredSize(
          preferredSize: Size.fromHeight(webNarrow(context) ? 57 : 69),
          child: const _TopBar(),
        ),
        body: SingleChildScrollView(
          padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
          child: const Column(
            children: [_Hero(), _Specimen(), _Questions(), _Footer()],
          ),
        ),
      ),
    );
  }
}

/// Page-width column with responsive gutters.
class _Measure extends StatelessWidget {
  final Widget child;
  final double top;
  final double bottom;
  const _Measure({required this.child, this.top = 0, this.bottom = 0});

  @override
  Widget build(BuildContext context) {
    final g = AppBreakpoints.isWebMobile(context)
        ? 20.0
        : (AppBreakpoints.isWebDesktop(context) ? 56.0 : 36.0);
    return Padding(
      padding: EdgeInsets.fromLTRB(g, top, g, bottom),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: child,
        ),
      ),
    );
  }
}

/// Guarded: tests and misconfigured hosts run without Firebase initialised.
bool _signedIn() {
  try {
    return FirebaseAuth.instance.currentUser != null;
  } catch (_) {
    return false;
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar();

  @override
  Widget build(BuildContext context) {
    final narrow = AppBreakpoints.isWebMobile(context);
    final hasReport = WebReportStore.instance.hasReport;
    final signedIn = _signedIn();
    return WebBlurBar(
      child: SafeArea(
        bottom: false,
        child: _Measure(
          child: SizedBox(
            height: narrow ? 56 : 68,
            child: Row(
              children: [
                WebWordmark(size: narrow ? 22 : 25),
                const Spacer(),
                if (!narrow) ...[
                  WebLink(
                    label: 'Android app',
                    external: true,
                    size: 13.5,
                    onTap: () => openExternal(kPlayUrl),
                  ),
                  const SizedBox(width: 10),
                ],
                const WebThemeToggle(),
                const SizedBox(width: 8),
                // Optional: the synced, account-based app. The upload flow on
                // this page never needs it and never creates an account.
                WebLink(
                  label: signedIn ? 'Your account' : 'Log in',
                  size: 13.5,
                  onTap: () => context.go(signedIn ? '/app/dashboard' : '/login'),
                ),
                if (hasReport) ...[
                  const SizedBox(width: 8),
                  WebButton(
                    label: narrow ? 'Open' : 'Open your register',
                    compact: true,
                    onPressed: () => context.go('/web/dashboard'),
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

class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final wide = AppBreakpoints.isWebDesktop(context);
    final narrow = AppBreakpoints.isWebMobile(context);

    final headline = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('FOR SVKM & MITHIBAI STUDENTS', style: caps(p.muted)),
        SizedBox(height: narrow ? 14 : 20),
        Text.rich(
          TextSpan(
            text: 'Can I ',
            children: [
              TextSpan(
                text: 'skip',
                style: serif(narrow ? 60 : 104, p.ink, italic: true, height: 0.92),
              ),
              const TextSpan(text: '\ntomorrow?'),
            ],
          ),
          style: serif(narrow ? 60 : 104, p.ink, height: 0.92),
        ),
        SizedBox(height: narrow ? 20 : 28),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 470),
          child: Text(
            'Give AttendEase the attendance report from the SAP portal. It reads '
            'every lecture, subject by subject, and tells you how many you can '
            'miss and which days this week are safe to take off.',
            style: sans(narrow ? 16 : 17.5, p.muted, height: 1.6),
          ),
        ),
      ],
    );

    final spec = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 470),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (k, v) in const [
            ('READS', 'Every lecture row, exactly as the portal records it.'),
            ('KEEPS', 'Everything in this browser. No account, no cloud.'),
            ('COSTS', 'Nothing.'),
          ]) ...[
            const Hairline(),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 11),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 78,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(k, style: caps(p.faint)),
                    ),
                  ),
                  Expanded(
                    child: Text(v, style: sans(14, p.ink, height: 1.45)),
                  ),
                ],
              ),
            ),
          ],
          const Hairline(),
          const SizedBox(height: 18),
          Align(
            alignment: Alignment.centerLeft,
            child: WebLink(
              label: 'Get your report from the SAP portal',
              external: true,
              size: 13.5,
              onTap: () => openExternal(kSapUrl),
            ),
          ),
        ],
      ),
    );

    final panel = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (WebReportStore.instance.hasReport) ...[
          const _WelcomeBack(),
          const SizedBox(height: 14),
        ],
        WebUploadPanel(onImported: () => context.go('/web/dashboard')),
      ],
    );

    if (wide) {
      return _Measure(
        top: 80,
        bottom: webNarrow(context) ? 56 : 96,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 13,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [headline, const SizedBox(height: 40), spec],
              ),
            ),
            const SizedBox(width: 64),
            Expanded(
              flex: 10,
              child: Padding(
                padding: const EdgeInsets.only(top: 36),
                child: panel,
              ),
            ),
          ],
        ),
      );
    }
    // Stacked: the uploader follows the headline so the main action is above
    // the fold on a phone; the spec list moves below it.
    return _Measure(
      top: narrow ? 28 : 56,
      bottom: narrow ? 48 : 64,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          headline,
          const SizedBox(height: 30),
          panel,
          const SizedBox(height: 36),
          spec,
        ],
      ),
    );
  }
}

class _WelcomeBack extends StatelessWidget {
  const _WelcomeBack();

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final r = WebReportStore.instance.report!;
    final name = firstNameOf(r.studentName);
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
      decoration: BoxDecoration(
        color: p.sunken,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name.isEmpty ? 'Welcome back.' : 'Welcome back, $name.',
                  style: serif(21, p.ink),
                ),
                const SizedBox(height: 2),
                Text(
                  'Your report is still saved here.',
                  style: sans(13, p.muted),
                ),
              ],
            ),
          ),
          WebButton.secondary(
            label: 'Open',
            compact: true,
            onPressed: () => context.go('/web/dashboard'),
          ),
        ],
      ),
    );
  }
}

/// A miniature of the dashboard with made-up numbers, so a first-time visitor
/// sees what they will get instead of reading feature bullets.
class _Specimen extends StatelessWidget {
  const _Specimen();

  static const _rows = [
    ('Computer Networks', 'PAPPAPAPPAPPAP', 65.7),
    ('Operating Systems', 'PPPPAPPPPPAPPP', 83.3),
    ('Data Structures', 'PPPAPPPPPPPPAP', 86.1),
    ('Discrete Mathematics', 'PPPPPPAPPPPPPP', 88.9),
    ('Database Systems', 'PPPPPPPPPPPPPP', 100.0),
  ];

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final wide = AppBreakpoints.isWebDesktop(context);
    final narrow = AppBreakpoints.isWebMobile(context);
    final marks = narrow ? 7 : 14;

    final headline = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('OVERALL', style: caps(p.muted)),
        const SizedBox(height: 8),
        Text('86.5%', style: serif(narrow ? 64 : 84, p.ink, height: 1)),
        const SizedBox(height: 10),
        Text(
          'You can miss 27 more lectures.',
          style: serif(narrow ? 22 : 26, p.ink, italic: true, height: 1.2),
        ),
        const SizedBox(height: 14),
        const WebTag(label: 'On track', tone: WebTone.good),
      ],
    );

    final register = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text('SUBJECT', style: caps(p.faint))),
            Text('LAST $marks LECTURES', style: caps(p.faint)),
            const SizedBox(width: 18),
            SizedBox(
              width: 48,
              child: Text(
                '%',
                textAlign: TextAlign.right,
                style: caps(p.faint),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (final r in _rows) ...[
          const Hairline(),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    r.$1,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(14, p.ink),
                  ),
                ),
                for (final c in r.$2.substring(0, marks).split(''))
                  WebMark(status: c, size: 17),
                const SizedBox(width: 18),
                SizedBox(
                  width: 48,
                  child: Text(
                    r.$3.toStringAsFixed(1),
                    textAlign: TextAlign.right,
                    style: sans(
                      14,
                      r.$3 < 75 ? p.bad : p.ink,
                      weight: FontWeight.w600,
                      tabular: true,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const Hairline(),
      ],
    );

    return _Measure(
      bottom: webNarrow(context) ? 56 : 96,
      child: WebSection(
        title: 'What you\'ll see',
        note: 'A sample with made-up numbers. Yours appear once you add a report.',
        gap: 28,
        child: WebPanel(
          padding: EdgeInsets.all(narrow ? 20 : 36),
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 4, child: headline),
                    const SizedBox(width: 48),
                    Expanded(flex: 7, child: register),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [headline, const SizedBox(height: 32), register],
                ),
        ),
      ),
    );
  }
}

class _Questions extends StatelessWidget {
  const _Questions();

  static const _qa = [
    (
      'Which reports work?',
      'The detailed attendance report SVKM and Mithibai students download from '
          'the SAP portal. It is read entirely inside your browser.',
    ),
    (
      'Where does my data go?',
      'Nowhere. The report is saved in this browser\'s local storage: no account, '
          'no server. Delete it any time from Profile.',
    ),
    (
      'How is "can miss" worked out?',
      'For each subject, the number of lectures you could skip and still sit at '
          'or above your target. The weekly planner checks every subject and your '
          'overall together before calling a day safe.',
    ),
    (
      'The portal hasn\'t marked a lecture yet.',
      'Mark it yourself in the Calendar. Your change stays in this browser and '
          'every number updates straight away.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = AppBreakpoints.isWebMobile(context);
    return _Measure(
      bottom: webNarrow(context) ? 52 : 88,
      child: WebSection(
        title: 'Questions',
        gap: 8,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, qa) in _qa.indexed) ...[
              if (i > 0) const Hairline(),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 22),
                child: narrow
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(qa.$1, style: serif(22, p.ink)),
                          const SizedBox(height: 8),
                          Text(qa.$2, style: sans(14.5, p.muted, height: 1.6)),
                        ],
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 4,
                            child: Text(qa.$1, style: serif(24, p.ink)),
                          ),
                          const SizedBox(width: 40),
                          Expanded(
                            flex: 6,
                            child: Text(
                              qa.$2,
                              style: sans(15, p.muted, height: 1.6),
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer();

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Container(
      decoration: BoxDecoration(border: Border(top: BorderSide(color: p.rule))),
      child: _Measure(
        top: 28,
        bottom: 36,
        child: Wrap(
          spacing: 24,
          runSpacing: 14,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Text(
                'AttendEase is an automated tool and can make mistakes. Always '
                'check your attendance against official college records.',
                style: sans(12.5, p.faint, height: 1.5),
              ),
            ),
            Wrap(
              spacing: 20,
              children: [
                WebLink(
                  label: 'Android app',
                  size: 13,
                  color: p.muted,
                  onTap: () => openExternal(kPlayUrl),
                ),
                WebLink(
                  label: 'SAP portal',
                  size: 13,
                  color: p.muted,
                  onTap: () => openExternal(kSapUrl),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
