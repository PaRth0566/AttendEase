import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../services/web_report_store.dart';
import '../../theme/app_breakpoints.dart';
import 'android_app_prompt.dart';
import 'web_account_navigation.dart';
import 'web_glass.dart';
import 'web_rendering.dart';
import 'web_ui.dart';
import 'web_upload_panel.dart';

class _Dest {
  final String label;
  final IconData icon;
  final IconData activeIcon;
  const _Dest(this.label, this.icon, this.activeIcon);
}

const _dests = [
  _Dest('Dashboard', Icons.space_dashboard_outlined, Icons.space_dashboard),
  _Dest('Calendar', Icons.calendar_today_outlined, Icons.calendar_today),
  _Dest('Timetable', Icons.view_week_outlined, Icons.view_week),
  _Dest('Profile', Icons.person_outline, Icons.person),
];

/// Frame around the post-upload screens.
///
/// Every bar is a pane of glass floating over the page. Wide windows get one
/// with the tabs in it. Phones get a sliding top bar and a bottom dock.
class WebAppShell extends StatefulWidget {
  final StatefulNavigationShell navigationShell;

  const WebAppShell({super.key, required this.navigationShell});

  @override
  State<WebAppShell> createState() => _WebAppShellState();
}

class _WebAppShellState extends State<WebAppShell> {
  final _barVisible = ValueNotifier(true);

  @override
  void initState() {
    super.initState();
    WebReportStore.instance.addListener(_onStoreChanged);
    // A returning visitor lands here, not on the home page.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => maybePromptAndroidApp(context),
    );
  }

  @override
  void didUpdateWidget(WebAppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.navigationShell.currentIndex !=
        widget.navigationShell.currentIndex) {
      _barVisible.value = true;
    }
  }

  @override
  void dispose() {
    WebReportStore.instance.removeListener(_onStoreChanged);
    _barVisible.dispose();
    super.dispose();
  }

  /// Deleting the report from Profile leaves nothing to show here.
  void _onStoreChanged() {
    if (!WebReportStore.instance.hasReport && mounted) {
      context.go('/web/home');
    }
  }

  void _go(int i) {
    _barVisible.value = true;
    widget.navigationShell.goBranch(
      i,
      initialLocation: i == widget.navigationShell.currentIndex,
    );
  }

  /// Phone only: hide the top bar while scrolling down, show it on the way
  /// back up and whenever the page is at its top. Horizontal scrollers (the
  /// calendar register) are ignored.
  ///
  /// Driven by the actual movement (scroll updates), not by direction-change
  /// notices: those fire before the page moves, while it still reads as "at
  /// the top", and mouse-wheel scrolling never sends them at all.
  bool _onScroll(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical || n is! ScrollUpdateNotification) {
      return false;
    }
    final delta = n.scrollDelta ?? 0;
    var visible = _barVisible.value;
    if (n.metrics.pixels <= 8) {
      visible = true;
    } else if (delta > 2) {
      visible = false;
    } else if (delta < -2) {
      visible = true;
    }
    _barVisible.value = visible;
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final index = widget.navigationShell.currentIndex;

    if (!AppBreakpoints.isWebMobile(context)) {
      return GlassBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          extendBodyBehindAppBar: true,
          appBar: PreferredSize(
            preferredSize: WebNavBar.sizeOf(context),
            child: _WideHeader(index: index, onSelect: _go),
          ),
          // Every page's text is selectable and copyable, as on the home page.
          body: SelectionArea(child: widget.navigationShell),
        ),
      );
    }

    return GlassBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBody: true,
        extendBodyBehindAppBar: true,
        appBar: PreferredSize(
          preferredSize: WebNavBar.sizeOf(context),
          child: ValueListenableBuilder(
            valueListenable: _barVisible,
            child: _PhoneTopBar(onBrandTap: () => _go(0)),
            builder: (context, visible, child) => AnimatedSlide(
              offset: visible ? Offset.zero : const Offset(0, -1.4),
              duration: WebRendering.duration(
                context,
                const Duration(milliseconds: 220),
              ),
              curve: Curves.easeOutCubic,
              child: child,
            ),
          ),
        ),
        body: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: widget.navigationShell,
        ),
        bottomNavigationBar: MediaQuery.viewInsetsOf(context).bottom > 0
            ? null
            : _PhoneTabBar(index: index, onSelect: _go),
      ),
    );
  }
}

/// Keeps each branch mounted and moves adjacent pages along with the drag.
class WebSwipeTabs extends StatefulWidget {
  const WebSwipeTabs({
    super.key,
    required this.navigationShell,
    required this.children,
  });

  final StatefulNavigationShell navigationShell;
  final List<Widget> children;

  @override
  State<WebSwipeTabs> createState() => _WebSwipeTabsState();
}

class _WebSwipeTabsState extends State<WebSwipeTabs>
    with SingleTickerProviderStateMixin {
  late final _offset = AnimationController.unbounded(vsync: this);
  final _openedTabs = <int>{};
  bool _settling = false;

  int get _index => widget.navigationShell.currentIndex;
  int get _direction =>
      Directionality.of(context) == TextDirection.ltr ? 1 : -1;

  @override
  void didUpdateWidget(WebSwipeTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.navigationShell.currentIndex != _index) {
      _offset.value = 0;
    }
  }

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  void _drag(double delta, double width) {
    if (_settling || width <= 0) return;
    final next = (_offset.value + delta / width * _direction).clamp(-1.0, 1.0);
    _offset.value =
        (_index == 0 && next > 0 ||
            _index == widget.children.length - 1 && next < 0)
        ? 0
        : next;
  }

  Future<void> _finish({double velocity = 0, bool cancelled = false}) async {
    if (_settling || _offset.value == 0) return;
    final index = _index;
    final offset = _offset.value;
    final commit =
        !cancelled &&
        (offset.abs() >= 0.22 ||
            (offset.abs() >= 0.06 &&
                velocity.abs() >= 420 &&
                velocity.sign == offset.sign * _direction));
    _settling = true;
    try {
      final adjacent = index - offset.sign.toInt();
      final showPreview =
          _openedTabs.contains(adjacent) &&
          !WebRendering.lightweightOf(context);
      await _offset
          .animateTo(
            commit && showPreview ? offset.sign : 0,
            duration: showPreview
                ? WebRendering.duration(
                    context,
                    const Duration(milliseconds: 210),
                  )
                : Duration.zero,
            curve: Curves.easeOutCubic,
          )
          .orCancel;
      if (mounted && commit && _index == index) {
        widget.navigationShell.goBranch(adjacent);
      }
    } on TickerCanceled {
      // A tab click or route change superseded the gesture.
    } finally {
      _settling = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final narrow = AppBreakpoints.isWebMobile(context);
    final direction = _direction;
    final lightweight = WebRendering.lightweightOf(context);
    _openedTabs.add(_index);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final pages = AnimatedBuilder(
          animation: _offset,
          builder: (context, _) {
            final offset = _offset.value;
            final adjacent = _index - offset.sign.toInt();
            // An unopened tab has no page to paint during the swipe.
            final preview =
                narrow &&
                !lightweight &&
                offset != 0 &&
                _openedTabs.contains(adjacent);
            return ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  for (final (index, page) in widget.children.indexed)
                    Offstage(
                      offstage:
                          index != _index && (!preview || index != adjacent),
                      child: TickerMode(
                        enabled: index == _index,
                        child: IgnorePointer(
                          ignoring: index != _index || _offset.value != 0,
                          child: ExcludeSemantics(
                            excluding: index != _index,
                            child: Transform.translate(
                              offset: Offset(
                                preview
                                    ? (index - _index + offset) *
                                          width *
                                          direction
                                    : 0,
                                0,
                              ),
                              child: RepaintBoundary(child: page),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        );
        if (!narrow) return pages;
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          excludeFromSemantics: true,
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragUpdate: (details) => _drag(details.delta.dx, width),
          onHorizontalDragEnd: (details) =>
              _finish(velocity: details.primaryVelocity ?? 0),
          onHorizontalDragCancel: () => _finish(cancelled: true),
          child: pages,
        );
      },
    );
  }
}

Future<void> _uploadNew(BuildContext context) async {
  final ok = await showWebUploadDialog(context);
  if (ok && context.mounted) showWebToast(context, 'Report replaced.');
}

double _gutter(BuildContext context) => AppBreakpoints.webGutter(context);

// ── Wide ────────────────────────────────────────────────────────────────────

class _WideHeader extends StatelessWidget {
  final int index;
  final ValueChanged<int> onSelect;
  const _WideHeader({required this.index, required this.onSelect});

  static TextStyle _label(Color color) =>
      sans(14, color, weight: FontWeight.w600);

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final desktop = AppBreakpoints.isWebDesktop(context);
    final scaler = MediaQuery.textScalerOf(context);
    final widths = [
      for (final dest in _dests)
        (TextPainter(
              text: TextSpan(text: dest.label, style: _label(p.ink)),
              textDirection: TextDirection.ltr,
              textScaler: scaler,
            )..layout()).width.ceilToDouble() +
            (desktop ? 34 : 24),
    ];
    final name = ListenableBuilder(
      listenable: WebReportStore.instance,
      builder: (context, _) {
        final r = WebReportStore.instance.report;
        if (r == null || r.studentName.isEmpty) return const SizedBox.shrink();
        return Text(
          titleCase(r.studentName),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.end,
          style: sans(13, p.muted),
        );
      },
    );

    return WebNavBar(
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: WebWordmark(onTap: () => onSelect(0)),
            ),
          ),
          GlassTabs(
            count: _dests.length,
            selectedIndex: index,
            onSelect: onSelect,
            height: 42,
            widths: widths,
            semanticLabels: [for (final dest in _dests) dest.label],
            itemBuilder: (context, i, emphasis) => Center(
              child: Text(
                _dests[i].label,
                maxLines: 1,
                softWrap: false,
                style: _label(Color.lerp(p.muted, p.accent, emphasis)!),
              ),
            ),
          ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (desktop) ...[
                  const SizedBox(width: 12),
                  Flexible(child: name),
                  const SizedBox(width: 12),
                  WebButton.secondary(
                    label: 'New report',
                    compact: true,
                    onPressed: () => _uploadNew(context),
                  ),
                  const SizedBox(width: 2),
                ] else
                  const _NewReportIcon(),
                const WebThemeToggle(),
                const WebAccountButton(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NewReportIcon extends StatelessWidget {
  const _NewReportIcon();

  @override
  Widget build(BuildContext context) => GlassPress(
    swell: 0.14,
    child: AppTooltipIconButton(
      glass: true,
      tooltip: 'New report',
      onPressed: () => _uploadNew(context),
      style: IconButton.styleFrom(foregroundColor: WebPalette.of(context).ink),
      icon: const Icon(Icons.upload_file_outlined, size: 21),
    ),
  );
}

// ── Phone ───────────────────────────────────────────────────────────────────

class _PhoneTopBar extends StatelessWidget {
  const _PhoneTopBar({required this.onBrandTap});

  final VoidCallback onBrandTap;

  @override
  Widget build(BuildContext context) => WebNavBar(
    child: Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: WebWordmark(onTap: onBrandTap),
          ),
        ),
        const _NewReportIcon(),
        const WebThemeToggle(),
        const WebAccountButton(),
      ],
    ),
  );
}

class _PhoneTabBar extends StatelessWidget {
  final int index;
  final ValueChanged<int> onSelect;
  const _PhoneTabBar({required this.index, required this.onSelect});

  /// Air under the dock, so its edge and shadow show all the way round.
  static const double _gap = 10;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final availableWidth = media.size.width - media.padding.horizontal;

    return GlassScrollEdge(
      top: false,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.only(bottom: _gap),
          child: Align(
            heightFactor: 1,
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: (availableWidth * 0.82).clamp(0.0, 420.0),
              child: GlassDock(
                dockKey: const ValueKey('web-phone-nav-dock'),
                labels: [for (final dest in _dests) dest.label],
                selectedIndex: index,
                onSelect: onSelect,
                iconBuilder: (i, {required filled}) =>
                    Icon(filled ? _dests[i].activeIcon : _dests[i].icon),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Scrollable, width-capped page body shared by the three screens.
///
/// The bars sit over the page. The scroll padding lets the last item clear the
/// dock, and editors can request extra padding for pinned actions.
class WebPageScaffold extends StatelessWidget {
  final List<Widget> children;
  final double maxWidth;

  /// Room left under the last child, for something pinned over the page.
  final double bottomExtra;

  const WebPageScaffold({
    super.key,
    required this.children,
    this.maxWidth = 1120,
    this.bottomExtra = 0,
  });

  @override
  Widget build(BuildContext context) {
    final narrow = AppBreakpoints.isWebMobile(context);
    final g = _gutter(context);
    final inset = MediaQuery.paddingOf(context);
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.fromLTRB(
        g,
        inset.top + (narrow ? 18 : 35),
        g,
        inset.bottom + (narrow ? 24 : 42) + bottomExtra,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final child in children) RepaintBoundary(child: child),
            ],
          ),
        ),
      ),
    );
  }
}
