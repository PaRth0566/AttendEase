import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../services/web_report_store.dart';
import '../../theme/app_breakpoints.dart';
import '../profile/faq_data.dart';
import 'web_ui.dart';

/// Questions / FAQ page for AttendEase Web. Shows the same questions the mobile
/// app does (shared [faqSections]) as a collapsible accordion.
class WebFaqPage extends StatefulWidget {
  const WebFaqPage({super.key});

  @override
  State<WebFaqPage> createState() => _WebFaqPageState();
}

class _WebFaqPageState extends State<WebFaqPage> {
  final Set<String> _open = <String>{};
  final Set<String> _collapsedMatches = <String>{};
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Sections whose items match the query (question and answer are both
  /// searched); the whole list when the query is empty.
  List<FaqSection> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return faqSections;
    final out = <FaqSection>[];
    for (final s in faqSections) {
      final items = [
        for (final i in s.items)
          if (i.matches(q)) i,
      ];
      if (items.isNotEmpty) out.add(FaqSection(s.title, items));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = AppBreakpoints.isWebMobile(context);
    return Scaffold(
      backgroundColor: p.paper,
      extendBodyBehindAppBar: true,
      appBar: PreferredSize(
        preferredSize: Size.fromHeight(narrow ? 57 : 69),
        child: const _FaqTopBar(),
      ),
      // SelectionArea so answers can be selected/copied; the items' own tap
      // handlers still toggle expand/collapse.
      body: SelectionArea(child: _body(context, p, narrow)),
    );
  }

  Widget _body(BuildContext context, WebPalette p, bool narrow) {
    final hasReport = WebReportStore.instance.hasReport;
    final sections = _filtered;
    final searching = _query.trim().isNotEmpty;
    return SingleChildScrollView(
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
              WebButton.secondary(
                label: hasReport ? 'Back to Dashboard' : 'Back to Home',
                compact: true,
                icon: Icons.arrow_back_rounded,
                onPressed: () =>
                    context.go(hasReport ? '/web/dashboard' : '/web/home'),
              ),
              SizedBox(height: narrow ? 24 : 32),
              Text(
                'Questions / FAQ',
                style: display(
                  narrow ? 32 : 44,
                  p.ink,
                  weight: FontWeight.w700,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Everything about safety, your data, and how AttendEase works.',
                style: sans(13.5, p.muted, height: 1.5),
              ),
              SizedBox(height: narrow ? 28 : 40),
              const Hairline(strong: true),
              SizedBox(height: narrow ? 20 : 24),
              _searchField(p),
              if (sections.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 48),
                  child: Center(
                    child: Text(
                      'No results for “$_query”',
                      textAlign: TextAlign.center,
                      style: sans(14, p.muted, height: 1.5),
                    ),
                  ),
                )
              else
                for (final section in sections) ...[
                  SizedBox(height: narrow ? 20 : 28),
                  Text(
                    section.title,
                    style: display(
                      narrow ? 19 : 22,
                      p.ink,
                      weight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 14),
                  for (final item in section.items)
                    _WebFaqItem(
                      item: item,
                      open: searching
                          ? !_collapsedMatches.contains(item.question)
                          : _open.contains(item.question),
                      onTap: () => setState(() {
                        final toggled = searching ? _collapsedMatches : _open;
                        if (!toggled.add(item.question)) toggled.remove(item.question);
                      }),
                    ),
                ],
              SizedBox(height: narrow ? 24 : 36),
              const Hairline(),
              SizedBox(height: narrow ? 24 : 32),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                children: [
                  WebButton(
                    label: hasReport ? 'Return to Dashboard' : 'Go to Home',
                    icon: Icons.check_circle_outline_rounded,
                    onPressed: () =>
                        context.go(hasReport ? '/web/dashboard' : '/web/home'),
                  ),
                  WebButton.secondary(
                    label: 'Terms & Conditions',
                    icon: Icons.description_outlined,
                    onPressed: () => context.go('/web/terms'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _searchField(WebPalette p) {
    return TextField(
      controller: _searchController,
      onChanged: (v) => setState(() {
        _query = v;
        _collapsedMatches.clear();
      }),
      style: sans(14, p.ink),
      cursorColor: p.ink,
      decoration: InputDecoration(
        isDense: true,
        hintText: 'Search questions…',
        hintStyle: sans(14, p.faint),
        prefixIcon: Icon(Icons.search_rounded, size: 20, color: p.muted),
        suffixIcon: _query.isEmpty
            ? null
            : AppTooltipIconButton(
                icon: Icon(Icons.close_rounded, size: 18, color: p.muted),
                glass: true,
                tooltip: 'Clear',
                onPressed: () {
                  _searchController.clear();
                  setState(() => _query = '');
                },
              ),
        filled: true,
        fillColor: p.sunken,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.rule),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.rule),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.ruleStrong),
        ),
      ),
    );
  }
}

class _WebFaqItem extends StatelessWidget {
  const _WebFaqItem({
    required this.item,
    required this.open,
    required this.onTap,
  });
  final FaqItem item;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: p.sunken,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: p.rule),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              expanded: open,
              child: InkWell(
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          item.question,
                          style: sans(15, p.ink, weight: FontWeight.w600, height: 1.4),
                        ),
                      ),
                      const SizedBox(width: 12),
                      AnimatedRotation(
                        turns: open ? 0.5 : 0,
                        duration: const Duration(milliseconds: 160),
                        child: Icon(Icons.expand_more_rounded, size: 20, color: p.muted),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (open)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                child: Text(item.answer, style: sans(13.5, p.muted, height: 1.6)),
              ),
          ],
        ),
      ),
    );
  }
}

class _FaqTopBar extends StatelessWidget {
  const _FaqTopBar();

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
