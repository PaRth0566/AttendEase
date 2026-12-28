import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../theme/app_breakpoints.dart';
import 'web_account_navigation.dart';
import 'web_home_demo.dart';
import 'web_links.dart';
import 'web_platform.dart';
import 'web_share.dart';
import 'web_smooth_scroll.dart';
import 'web_ui.dart';
import 'web_upload_panel.dart';

class WebHomePage extends StatelessWidget {
  const WebHomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final gutter = AppBreakpoints.webGutter(context);
    return GlassBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBodyBehindAppBar: true,
        appBar: webKeyboardCrowdsHeader(context)
            ? null
            : PreferredSize(
                preferredSize: WebNavBar.sizeOf(context),
                child: WebNavBar(
                  child: Row(
                    children: [
                      const Expanded(child: WebWordmark()),
                      if (!AppBreakpoints.isWebMobile(context))
                        TextButton(
                          onPressed: () => context.go('/web/faq'),
                          child: Text(
                            'FAQ',
                            style: sans(14, p.ink, weight: FontWeight.w600),
                          ),
                        ),
                      const WebThemeToggle(),
                      const WebAccountButton(),
                    ],
                  ),
                ),
              ),
        body: LayoutBuilder(
          builder: (context, viewport) {
            final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
            final wide =
                (viewport.maxWidth - gutter * 2).clamp(0, 1120) >=
                820 * scale.clamp(1, 2);
            return WebSmoothScroll(
              builder: (context, controller) => CustomScrollView(
                controller: controller,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.only(
                      left: gutter,
                      right: gutter,
                      top: MediaQuery.paddingOf(context).top,
                    ),
                    sliver: SliverList(
                      delegate: SliverChildListDelegate(
                        [
                          _homeSection(
                            Padding(
                              padding: EdgeInsets.symmetric(
                                vertical: wide ? 52 : 26,
                              ),
                              // Keep the upload form mounted when the viewport changes.
                              child: Row(
                                children: [
                                  Expanded(child: _Intro(wide: wide)),
                                  if (wide) ...[
                                    const SizedBox(width: 56),
                                    const Expanded(child: WebSamplePlanner()),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          if (!wide)
                            _homeSection(
                              const Padding(
                                padding: EdgeInsets.only(top: 4, bottom: 26),
                                child: WebSamplePlanner(),
                              ),
                            ),
                          _homeSection(const WebHomeInsights()),
                          _homeSection(
                            const Padding(
                              padding: EdgeInsets.only(top: 36),
                              child: _Footer(),
                            ),
                          ),
                        ],
                        addAutomaticKeepAlives: false,
                        addRepaintBoundaries: false,
                        addSemanticIndexes: false,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

// Build sections as they approach the viewport and retain interactive state
// after they scroll away, including any in-progress upload.
Widget _homeSection(Widget child) => KeepAlive(
  keepAlive: true,
  child: RepaintBoundary(
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: SizedBox(width: double.infinity, child: child),
      ),
    ),
  ),
);

class _Intro extends StatelessWidget {
  const _Intro({required this.wide});
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            'Know which lectures you can miss',
            style: display(
              wide ? 48 : 36,
              p.ink,
              weight: FontWeight.w700,
              spacing: wide ? -1.7 : -1.0,
              height: 1.1,
            ),
          ),
        ),
        const SizedBox(height: 12),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Text(
            'Import your SVKM SAP attendance report. AttendEase works out how '
            'many lectures you can skip in each subject and what a day off '
            'will cost you.',
            style: sans(16, p.muted, height: 1.5),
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
        const SizedBox(height: 10),
        const WebWhatsAppShareButton(outlined: true),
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
      padding: EdgeInsets.only(
        bottom: 12 + MediaQuery.viewPaddingOf(context).bottom,
      ),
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
              link(
                'Delete Account & Data',
                () => openExternal(
                  Uri.base.resolve('/delete-account').toString(),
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
