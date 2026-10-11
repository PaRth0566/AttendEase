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
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => maybePromptAndroidApp(context),
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _toTop() => _scroll.animateTo(
    0,
    duration: const Duration(milliseconds: 600),
    curve: Curves.easeOutCubic,
  );

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final isMobile = AppBreakpoints.isWebMobile(context);
    final scrollContent = SingleChildScrollView(
      controller: _scroll,
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
      child: Column(
        children: [
          const RepaintBoundary(child: _Hero()),
          const RepaintBoundary(child: _Specimen()),
          const RepaintBoundary(child: _Questions()),
          RepaintBoundary(child: _Cta(onTop: _toTop)),
          const RepaintBoundary(child: _Footer()),
        ],
      ),
    );

    return ListenableBuilder(
      listenable: WebReportStore.instance,
      builder: (context, _) => Scaffold(
        backgroundColor: p.paper,
        extendBodyBehindAppBar: true,
        appBar: PreferredSize(
          preferredSize: Size.fromHeight(webNarrow(context) ? 57 : 69),
          child: const _TopBar(),
        ),
        // On mobile touch devices, SelectionArea's gesture recognizers compete
        // with scroll drag gestures, causing touch stutter. We enable SelectionArea
        // on desktop where mouse drag selection is expected.
        body: isMobile ? scrollContent : SelectionArea(child: scrollContent),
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

/// Square icon button used by the top bar when there is no room for a label,
/// so actions collapse instead of disappearing.
class _BarIcon extends StatelessWidget {
  final Widget child;
  final String tooltip;
  final VoidCallback onTap;
  final bool primary;
  const _BarIcon({
    required this.child,
    required this.tooltip,
    required this.onTap,
    this.primary = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: primary
          ? BorderSide.none
          : BorderSide(color: p.ruleStrong, width: 1.2),
    );
    final btn = Material(
      color: primary ? p.ink : p.raised,
      shape: shape,
      child: InkWell(
        customBorder: shape,
        onTap: onTap,
        child: SizedBox(
          width: 38,
          height: 38,
          child: Center(
            child: IconTheme(
              data: IconThemeData(color: primary ? p.onInk : p.ink, size: 18),
              child: child,
            ),
          ),
        ),
      ),
    );
    if (webNarrow(context)) return btn;
    return Tooltip(message: tooltip, child: btn);
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar();

  @override
  Widget build(BuildContext context) {
    final narrow = AppBreakpoints.isWebMobile(context);
    final tiny = MediaQuery.sizeOf(context).width < 460;
    final hasReport = WebReportStore.instance.hasReport;
    final signedIn = _signedIn();
    final accountLabel = signedIn ? 'Your account' : 'Log in';
    final accountIcon = signedIn
        ? Icons.person_outline_rounded
        : Icons.login_rounded;
    void goAccount() => context.go(signedIn ? '/app/dashboard' : '/login');
    return WebBlurBar(
      child: SafeArea(
        bottom: false,
        child: _Measure(
          child: SizedBox(
            height: narrow ? 56 : 68,
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: WebWordmark(size: narrow ? 22 : 25),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                if (narrow)
                  _BarIcon(
                    tooltip: 'Android app',
                    onTap: () => openExternal(kPlayUrl),
                    child: const GooglePlayIcon(size: 16),
                  )
                else
                  WebButton.secondary(
                    label: 'Android app',
                    compact: true,
                    leading: const GooglePlayIcon(size: 15),
                    trailing: const Icon(Icons.arrow_outward_rounded, size: 14),
                    onPressed: () => openExternal(kPlayUrl),
                  ),
                const SizedBox(width: 8),
                const WebThemeToggle(),
                const SizedBox(width: 8),
                if (tiny)
                  _BarIcon(
                    tooltip: accountLabel,
                    onTap: goAccount,
                    child: Icon(accountIcon),
                  )
                else
                  WebButton.secondary(
                    label: accountLabel,
                    compact: true,
                    icon: accountIcon,
                    onPressed: goAccount,
                  ),
                if (hasReport) ...[
                  const SizedBox(width: 8),
                  if (tiny)
                    _BarIcon(
                      primary: true,
                      tooltip: 'Open your register',
                      onTap: () => context.go('/web/dashboard'),
                      child: const Icon(Icons.arrow_forward_rounded),
                    )
                  else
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

/// Closing call to action.
class _Cta extends StatelessWidget {
  final VoidCallback onTop;
  const _Cta({required this.onTop});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = AppBreakpoints.isWebMobile(context);
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Know before you bunk.',
          style: display(
            narrow ? 24 : 32,
            p.ink,
            weight: FontWeight.w700,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Add your report and get your answer in seconds. Free, private, no account.',
          style: sans(15, p.muted, height: 1.55),
        ),
      ],
    );
    final button = WebButton(
      label: 'Add your report',
      icon: Icons.arrow_upward_rounded,
      onPressed: onTop,
    );
    return _Measure(
      bottom: narrow ? 48 : 80,
      child: Container(
        padding: EdgeInsets.all(narrow ? 24 : 40),
        decoration: BoxDecoration(
          color: p.raised,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.rule),
        ),
        child: narrow
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [text, const SizedBox(height: 22), button],
              )
            : Row(
                children: [
                  Expanded(child: text),
                  const SizedBox(width: 32),
                  button,
                ],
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

    final h1 = display(
      narrow ? 44 : 64,
      p.ink,
      weight: FontWeight.w700,
      height: 1.08,
      spacing: narrow ? -1.0 : -1.8,
    );
    final headline = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('FOR SVKM & MITHIBAI STUDENTS', style: caps(p.muted)),
        SizedBox(height: narrow ? 14 : 20),
        Text('Can I skip\ntomorrow?', style: h1),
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
          for (final (icon, k, v) in const [
            (
              Icons.fact_check_outlined,
              'READS',
              'Every lecture row, exactly as the portal records it.',
            ),
            (
              Icons.lock_outline_rounded,
              'KEEPS',
              'Everything in this browser. No account, no cloud.',
            ),
            (Icons.money_off_rounded, 'COSTS', 'Nothing.'),
          ]) ...[
            const Hairline(),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 11),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: p.sunken,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, size: 17, color: p.muted),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(k, style: caps(p.faint)),
                        const SizedBox(height: 2),
                        Text(v, style: sans(14, p.ink, height: 1.45)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          const Hairline(),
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

    final barHeight = narrow ? 56.0 : 68.0;
    final topPadding = barHeight + (narrow ? 20.0 : 36.0);

    if (wide) {
      return _Measure(
        top: topPadding,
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
      top: topPadding,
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
                  style: display(19, p.ink, weight: FontWeight.w600),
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

    final headline = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('OVERALL', style: caps(p.muted)),
        const SizedBox(height: 8),
        Text(
          '86.5%',
          style: display(
            narrow ? 52 : 68,
            p.ink,
            weight: FontWeight.w700,
            height: 1.05,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'You can miss 27 more lectures.',
          style: display(
            narrow ? 18 : 21,
            p.ink,
            weight: FontWeight.w500,
            height: 1.3,
          ),
        ),
        const SizedBox(height: 14),
        const WebTag(label: 'On track', tone: WebTone.good),
      ],
    );

    // The number of marks adapts to the width actually available, so rows
    // never overflow and nothing is cut off at any window size.
    final register = LayoutBuilder(
      builder: (context, box) {
        const nameMin = 110.0;
        const pctW = 48.0;
        const gap = 14.0;
        final marks = ((box.maxWidth - nameMin - pctW - gap) / 17)
            .floor()
            .clamp(0, 14);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text('SUBJECT', style: caps(p.faint))),
                if (marks > 0) ...[
                  Text(
                    marks >= 8 ? 'LAST $marks LECTURES' : 'LAST $marks',
                    style: caps(p.faint),
                  ),
                  const SizedBox(width: gap),
                ],
                SizedBox(
                  width: pctW,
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
                    if (marks > 0) const SizedBox(width: gap),
                    SizedBox(
                      width: pctW,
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
      },
    );

    return _Measure(
      bottom: webNarrow(context) ? 56 : 96,
      child: WebSection(
        title: 'What you\'ll see',
        note:
            'A sample with made-up numbers. Yours appear once you add a report.',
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
                          Text(
                            qa.$1,
                            style: display(
                              narrow ? 18 : 20,
                              p.ink,
                              weight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(qa.$2, style: sans(14.5, p.muted, height: 1.6)),
                        ],
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 4,
                            child: Text(
                              qa.$1,
                              style: display(
                                20,
                                p.ink,
                                weight: FontWeight.w600,
                              ),
                            ),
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
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: p.rule)),
      ),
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
              spacing: 12,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                WebButton.secondary(
                  label: 'Terms',
                  compact: true,
                  icon: Icons.description_outlined,
                  onPressed: () => context.go('/web/terms'),
                ),
                WebButton.secondary(
                  label: 'FAQ',
                  compact: true,
                  icon: Icons.help_outline_rounded,
                  onPressed: () => context.go('/web/faq'),
                ),
                WebButton.secondary(
                  label: 'Android app',
                  compact: true,
                  leading: const GooglePlayIcon(size: 15),
                  trailing: const Icon(Icons.arrow_outward_rounded, size: 14),
                  onPressed: () => openExternal(kPlayUrl),
                ),
                WebButton.secondary(
                  label: 'SAP portal',
                  compact: true,
                  leading: const SapPortalIcon(width: 22, height: 18),
                  trailing: const Icon(Icons.arrow_outward_rounded, size: 14),
                  onPressed: () => openExternal(kSapUrl),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
