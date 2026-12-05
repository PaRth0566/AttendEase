import 'package:flutter/material.dart';

import '../profile/faq_data.dart';
import 'web_help_layout.dart';
import 'web_rendering.dart';
import 'web_ui.dart';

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
    final sections = _filtered;
    final searching = _query.trim().isNotEmpty;
    return WebHelpLayout(
      title: 'Frequently asked questions',
      description:
          'Find help with SAP reports, attendance planning, and your account.',
      currentPath: '/web/faq',
      children: [
        _searchField(p),
        if (sections.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: Semantics(
              liveRegion: true,
              child: Text(
                'No results for “$_query”',
                textAlign: TextAlign.center,
                style: sans(14, p.muted, height: 1.5),
              ),
            ),
          )
        else
          SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final section in sections) ...[
                  const SizedBox(height: 24),
                  Semantics(
                    header: true,
                    child: Text(
                      section.title,
                      style: display(21, p.ink, weight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final item in section.items)
                    _WebFaqItem(
                      key: ValueKey(item.question),
                      item: item,
                      open: searching
                          ? !_collapsedMatches.contains(item.question)
                          : _open.contains(item.question),
                      onTap: () => setState(() {
                        final toggled = searching ? _collapsedMatches : _open;
                        if (!toggled.add(item.question)) {
                          toggled.remove(item.question);
                        }
                      }),
                    ),
                ],
              ],
            ),
          ),
      ],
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
        labelText: 'Search questions',
        labelStyle: sans(14, p.muted),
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
    super.key,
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
                          style: sans(
                            15,
                            p.ink,
                            weight: FontWeight.w600,
                            height: 1.4,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      AnimatedRotation(
                        turns: open ? 0.5 : 0,
                        duration: WebRendering.duration(
                          context,
                          const Duration(milliseconds: 160),
                        ),
                        child: Icon(
                          Icons.expand_more_rounded,
                          size: 20,
                          color: p.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (open)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                child: Text(
                  item.answer,
                  style: sans(13.5, p.muted, height: 1.6),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
