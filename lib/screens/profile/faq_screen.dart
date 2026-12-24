import 'package:flutter/material.dart';

import '../../theme/app_dimens.dart';
import '../../widgets/glass_app_bar.dart';
import 'faq_data.dart';
import '../../widgets/app_tooltip.dart';

class FaqScreen extends StatefulWidget {
  const FaqScreen({super.key});

  @override
  State<FaqScreen> createState() => _FaqScreenState();
}

class _FaqScreenState extends State<FaqScreen> {
  final _searchController = TextEditingController();
  String _query = '';
  final Set<String> _expanded = <String>{};

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Sections whose items match the query (both question and answer are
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
    final theme = Theme.of(context);
    final sections = _filtered;
    // While searching, every shown item is expanded so answers are visible.
    final searching = _query.trim().isNotEmpty;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: GlassAppBar(title: const Text('Questions / FAQ')),
      body: Column(
        children: [
          _searchField(theme),
          Expanded(
            child: sections.isEmpty
                ? _EmptyResults(query: _query)
                : ListView(
                    padding: EdgeInsets.fromLTRB(
                      AppDimens.space16,
                      0,
                      AppDimens.space16,
                      AppDimens.space16 + MediaQuery.paddingOf(context).bottom,
                    ),
                    children: [
                      for (final section in sections) ...[
                        _SectionHeader(title: section.title),
                        for (final item in section.items)
                          _FaqCard(
                            item: item,
                            open:
                                searching || _expanded.contains(item.question),
                            onTap: searching
                                ? null
                                : () => _toggle(item.question),
                          ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _searchField(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.space16,
        AppDimens.space8,
        AppDimens.space16,
        AppDimens.space8,
      ),
      child: TextField(
        controller: _searchController,
        onChanged: (v) => setState(() => _query = v),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          fillColor: theme.cardColor,
          hintText: 'Search questions…',
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: _query.isEmpty
              ? null
              : AppTooltipIconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Clear',
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _query = '');
                  },
                ),
        ),
      ),
    );
  }

  void _toggle(String key) => setState(() {
    if (!_expanded.remove(key)) _expanded.add(key);
  });
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.space4,
        AppDimens.space16,
        AppDimens.space4,
        AppDimens.space8,
      ),
      child: Text(
        title.toUpperCase(),
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}

class _FaqCard extends StatelessWidget {
  const _FaqCard({required this.item, required this.open, this.onTap});
  final FaqItem item;
  final bool open;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppDimens.space12),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppDimens.space16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        item.question,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppDimens.space8),
                    AnimatedRotation(
                      turns: open ? 0.5 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: Icon(
                        Icons.expand_more_rounded,
                        color: theme.textTheme.bodySmall?.color,
                      ),
                    ),
                  ],
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeInOut,
                  alignment: Alignment.topCenter,
                  child: open
                      ? Padding(
                          padding: const EdgeInsets.only(top: AppDimens.space8),
                          child: Text(
                            item.answer,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              height: 1.5,
                              color: theme.textTheme.bodyMedium?.color
                                  ?.withValues(alpha: 0.85),
                            ),
                          ),
                        )
                      : const SizedBox(width: double.infinity),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyResults extends StatelessWidget {
  const _EmptyResults({required this.query});
  final String query;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppDimens.space24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off_rounded,
              size: 40,
              color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.5),
            ),
            const SizedBox(height: AppDimens.space12),
            Text(
              'No results for “$query”',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }
}
