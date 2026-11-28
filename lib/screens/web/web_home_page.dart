import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../theme/app_breakpoints.dart';
import 'web_home_demo.dart';
import 'web_platform.dart';
import 'web_ui.dart';
import 'web_upload_panel.dart';

const kPlayUrl =
    'https://play.google.com/store/apps/details?id=com.parthm.attendease';
const kSapUrl = 'https://sdc-sppap1.svkm.ac.in:50001/irj/portal';

Future<void> openExternal(String url) =>
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

class WebHomePage extends StatelessWidget {
  const WebHomePage({super.key});

  static bool _signedIn() {
    try {
      return FirebaseAuth.instance.currentUser != null;
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final gutter = AppBreakpoints.webGutter(context);
    return Scaffold(
      backgroundColor: p.paper,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(64),
        child: WebBlurBar(
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: SizedBox(
                    height: 63,
                    child: Row(
                      children: [
                        const Expanded(child: WebWordmark()),
                        if (!AppBreakpoints.isWebMobile(context))
                          TextButton(
                            onPressed: () => context.go('/web/faq'),
                            child: Text('FAQ', style: sans(14, p.muted)),
                          ),
                        const WebThemeToggle(),
                        TextButton(
                          onPressed: () => context.go(
                            _signedIn() ? '/app/dashboard' : '/login',
                          ),
                          child: Text(
                            _signedIn() ? 'My account' : 'Log in',
                            style: sans(14, p.ink, weight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      body: LayoutBuilder(
        builder: (context, viewport) {
          return SingleChildScrollView(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 1120,
                  minHeight: viewport.maxHeight,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LayoutBuilder(
                      builder: (context, bounds) {
                        final wide = bounds.maxWidth >= 820;
                        final intro = _Intro(wide: wide);
                        return Padding(
                          padding: EdgeInsets.symmetric(
                            vertical: wide ? 58 : 28,
                          ),
                          child: wide
                              ? Row(
                                  children: [
                                    Expanded(flex: 10, child: intro),
                                    const SizedBox(width: 48),
                                    const Expanded(
                                      flex: 10,
                                      child: WebSamplePlanner(),
                                    ),
                                  ],
                                )
                              : Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    intro,
                                    const SizedBox(height: 30),
                                    const WebSamplePlanner(),
                                  ],
                                ),
                        );
                      },
                    ),
                    const WebHomeInsights(),
                    const SizedBox(height: 36),
                    const _Footer(),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro({required this.wide});
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Attendance planner for SVKM',
          style: sans(13, p.muted, weight: FontWeight.w600),
        ),
        const SizedBox(height: 14),
        Semantics(
          header: true,
          child: Text.rich(
            TextSpan(
              text: 'Can I miss\n',
              children: [
                TextSpan(
                  text: 'this lecture?',
                  style: TextStyle(color: p.accent),
                ),
              ],
            ),
            style: display(
              wide ? 66 : 44,
              p.ink,
              weight: FontWeight.w700,
              spacing: wide ? -3.1 : -1.9,
              height: 1.05,
            ),
          ),
        ),
        const SizedBox(height: 18),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 408),
          child: Text(
            'Use your SAP report to see which classes you can skip and which ones you need to attend to stay on target.',
            style: sans(wide ? 17 : 15, p.muted, height: 1.5),
          ),
        ),
        const SizedBox(height: 24),
        WebUploadPanel(
          onImported: ({required reopen}) {
            if (reopen) {
              reopenWebPage('/web/dashboard');
            } else {
              context.go('/web/dashboard');
            }
          },
        ),
      ],
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer();
  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    Widget link(String label, VoidCallback action) => TextButton(
      onPressed: action,
      child: Text(label, style: sans(13, p.muted, weight: FontWeight.w500)),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Hairline(),
          const SizedBox(height: 6),
          Wrap(
            spacing: 5,
            runSpacing: 2,
            children: [
              link('FAQ', () => context.go('/web/faq')),
              link('Terms', () => context.go('/web/terms')),
              link(
                'Privacy',
                () => openExternal(
                  Uri.base.resolve('/privacy-policy').toString(),
                ),
              ),
              link('Android app ↗', () => openExternal(kPlayUrl)),
            ],
          ),
        ],
      ),
    );
  }
}
