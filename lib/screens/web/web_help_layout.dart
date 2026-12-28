import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../services/web_report_store.dart';
import 'web_links.dart';
import 'web_smooth_scroll.dart';
import 'web_ui.dart';

class WebHelpLayout extends StatelessWidget {
  const WebHelpLayout({
    super.key,
    required this.title,
    required this.description,
    required this.currentPath,
    required this.children,
  });

  final String title;
  final String description;
  final String currentPath;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final narrow = webNarrow(context);
    final hasReport = WebReportStore.instance.hasReport;
    final horizontalInset = narrow ? 20.0 : 40.0;
    final home = hasReport ? '/web/dashboard' : '/web/home';

    return GlassBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBodyBehindAppBar: true,
        appBar: webKeyboardCrowdsHeader(context) ? null : PreferredSize(
          preferredSize: WebNavBar.sizeOf(context),
          child: WebNavBar(
            contentWidth: 780,
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: WebWordmark(onTap: () => context.go(home)),
                  ),
                ),
                const WebThemeToggle(),
              ],
            ),
          ),
        ),
        body: WebSmoothScroll(
          builder: (context, controller) => SingleChildScrollView(
            controller: controller,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              horizontalInset,
              (webKeyboardCrowdsHeader(context) ? 0 : WebNavBar.sizeOf(context).height) +
                  MediaQuery.viewPaddingOf(context).top +
                  (narrow ? 24 : 40),
              horizontalInset,
              (narrow ? 28 : 52) + MediaQuery.viewPaddingOf(context).bottom,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 780),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: WebButton.secondary(
                        label: hasReport ? 'Back to Dashboard' : 'Back to Home',
                        compact: true,
                        icon: Icons.arrow_back_rounded,
                        onPressed: () => context.go(home),
                      ),
                    ),
                    SizedBox(height: narrow ? 22 : 30),
                    WebScreenHeading(title: title, description: description),
                    SizedBox(height: narrow ? 24 : 32),
                    ...children,
                    SizedBox(height: narrow ? 24 : 32),
                    const Hairline(),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final (path, label) in const [
                          ('/web/faq', 'FAQ'),
                          ('/web/terms', 'Terms & Conditions'),
                          ('/privacy-policy', 'Privacy Policy'),
                          ('/delete-account', 'Delete Account & Data'),
                        ])
                          if (path != currentPath)
                            TextButton(
                              onPressed: () => path.startsWith('/web/')
                                  ? context.go(path)
                                  : openExternal(
                                      Uri.base.resolve(path).toString(),
                                    ),
                              child: Text(label),
                            ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
