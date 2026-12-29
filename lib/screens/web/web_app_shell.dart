import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';

import '../../services/web_report_store.dart';
import '../../theme/app_breakpoints.dart';
import 'android_app_prompt.dart';
import 'web_account_navigation.dart';
import 'web_glass.dart';
import 'web_late_theme.dart';
import 'web_page_column.dart';
import 'web_rendering.dart';
import 'web_smooth_scroll.dart';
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) maybePromptAndroidApp(context);
    });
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
          appBar: webKeyboardCrowdsHeader(context)
              ? null
              : PreferredSize(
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
        appBar: webKeyboardCrowdsHeader(context)
            ? null
            : PreferredSize(
                preferredSize: WebNavBar.sizeOf(context),
                child: ValueListenableBuilder(
                  valueListenable: _barVisible,
                  child: _PhoneTopBar(onBrandTap: () => _go(0)),
                  builder: (context, visible, child) => ExcludeFocus(
                    excluding: !visible,
                    child: ExcludeSemantics(
                      excluding: !visible,
                      child: AnimatedSlide(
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

/// Which tabs may build their page. A page costs a good part of a second on a
/// slow phone the first time, and it used to be paid at the moment of the tap.
class _TabGate extends InheritedWidget {
  const _TabGate({required this.open, required super.child});

  final Set<int> open;

  @override
  bool updateShouldNotify(_TabGate old) => old.open.length != open.length;
}

/// The page of tab [index], held back until the tab is opened or its turn to be
/// made ready comes up.
class WebTab extends StatelessWidget {
  const WebTab({super.key, required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final gate = context.dependOnInheritedWidgetOfExactType<_TabGate>();
    return gate == null || gate.open.contains(index)
        ? child
        : const SizedBox.expand();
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

  /// Make the other tabs ready while the visitor reads the first one.
  @visibleForTesting
  static bool warmUp = kIsWeb;

  @override
  State<WebSwipeTabs> createState() => _WebSwipeTabsState();
}

class _WebSwipeTabsState extends State<WebSwipeTabs>
    with TickerProviderStateMixin {
  late final _offset = AnimationController.unbounded(vsync: this);
  late final _enter = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 300),
  );
  late final _enterEase = CurvedAnimation(
    parent: _enter,
    curve: Curves.easeOutCubic,
  );
  double _enterFrom = 0;
  Set<int> _openedTabs = {};
  Timer? _warming;

  /// A tab being drawn once, too faint to see, so the graphics card has its
  /// letters and shapes ready before anyone opens it.
  int? _drawing;
  bool _settling = false, _swiped = false;

  int get _index => widget.navigationShell.currentIndex;
  int get _direction =>
      Directionality.of(context) == TextDirection.ltr ? 1 : -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (WebRendering.lightweightOf(context) || !WebSwipeTabs.warmUp) {
      _warming?.cancel();
      _warming = null;
      _drawing = null;
    } else {
      _warming ??= Timer(const Duration(milliseconds: 1400), _warm);
    }
  }

  /// One page at a time, and never while something is moving.
  void _warm() {
    if (!mounted) return;
    if (SchedulerBinding.instance.transientCallbackCount > 0) {
      _warming = Timer(const Duration(milliseconds: 350), _warm);
      return;
    }
    for (var i = 0; i < widget.children.length; i++) {
      if (_openedTabs.contains(i)) continue;
      setState(() => _openedTabs = {..._openedTabs, i});
      _warming = Timer(const Duration(milliseconds: 250), () => _draw(i));
      return;
    }
  }

  void _draw(int tab) {
    if (!mounted) return;
    if (SchedulerBinding.instance.transientCallbackCount > 0) {
      _warming = Timer(const Duration(milliseconds: 350), () => _draw(tab));
      return;
    }
    if (tab != _index) {
      setState(() => _drawing = tab);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _drawing = null);
      });
    }
    _warming = Timer(const Duration(milliseconds: 500), _warm);
  }

  @override
  void didUpdateWidget(WebSwipeTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    final from = oldWidget.navigationShell.currentIndex;
    if (from == _index) return;
    _offset.value = 0;
    // A swipe has already carried the page here.
    if (_swiped ||
        WebRendering.lightweightOf(context) ||
        WebRendering.duration(context, _enter.duration!) == Duration.zero) {
      _enter.value = 1;
    } else {
      _enterFrom = _index > from ? 26 : -26;
      _enter.forward(from: 0);
    }
    _swiped = false;
  }

  @override
  void dispose() {
    _warming?.cancel();
    _enterEase.dispose();
    _enter.dispose();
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
        _swiped = showPreview;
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
    if (!_openedTabs.contains(_index)) _openedTabs = {..._openedTabs, _index};
    return _TabGate(
      open: _openedTabs,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final pages = AnimatedBuilder(
            animation: Listenable.merge([_offset, _enterEase]),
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
                            index != _index &&
                            index != _drawing &&
                            (!preview || index != adjacent),
                        child: TickerMode(
                          enabled: index == _index,
                          child: ExcludeFocus(
                            excluding: index != _index,
                            child: IgnorePointer(
                              ignoring: index != _index || _offset.value != 0,
                              child: ExcludeSemantics(
                                excluding: index != _index,
                                child: Opacity(
                                  opacity: index == _drawing ? 0.004 : 1,
                                  child: Transform.translate(
                                    offset: Offset(
                                      preview
                                          ? (index - _index + offset) *
                                                width *
                                                direction
                                          : index == _index
                                          ? _enterFrom *
                                                (1 - _enterEase.value) *
                                                direction
                                          : 0,
                                      0,
                                    ),
                                    child: RepaintBoundary(
                                      child: WebSwipeTabs.warmUp
                                          ? WebLateTheme(
                                              active:
                                                  index == _index ||
                                                  (preview &&
                                                      index == adjacent),
                                              child: page,
                                            )
                                          : page,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    // The new page fades in from under a veil of the same paper.
                    // Fading the page itself would redraw it into a second,
                    // full-screen picture on every frame.
                    if (_enterEase.value < 1)
                      IgnorePointer(
                        child: CustomPaint(
                          painter: GlassPaper(
                            WebPalette.of(context),
                            opacity: 1 - _enterEase.value,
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
      ),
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
    final available =
        (MediaQuery.sizeOf(context).width -
                MediaQuery.paddingOf(context).horizontal -
                2 * _gutter(context))
            .clamp(0.0, 1120.0);
    final useFullActions =
        desktop && scaler.scale(14) <= 16 && available >= 960;
    final widths = <double>[];
    for (final dest in _dests) {
      final painter = TextPainter(
        text: TextSpan(text: dest.label, style: _label(p.ink)),
        textDirection: Directionality.of(context),
        textScaler: scaler,
      )..layout();
      widths.add(painter.width.ceilToDouble() + (desktop ? 34 : 24));
      painter.dispose();
    }
    // Leave equal room on either side so the tab strip stays centred.
    final icons =
        scaler.scale(14) > 22 ||
        widths.reduce((a, b) => a + b) + (useFullActions ? 600 : 360) >
            available;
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
            height: 48,
            widths: icons ? List.filled(_dests.length, 52.0) : widths,
            semanticLabels: [for (final dest in _dests) dest.label],
            itemBuilder: (context, i, {required lit}) => Center(
              child: icons
                  ? Tooltip(
                      message: _dests[i].label,
                      excludeFromSemantics: true,
                      child: Icon(
                        lit ? _dests[i].activeIcon : _dests[i].icon,
                        size: 21,
                        color: lit ? p.accent : p.muted,
                      ),
                    )
                  : GlassLabel(
                      _dests[i].label,
                      lit: lit,
                      style: _label(lit ? p.accent : p.muted),
                    ),
            ),
          ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (useFullActions) ...[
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
              width: (availableWidth - 24).clamp(0.0, 420.0),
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
    return WebSmoothScroll(
      builder: (context, controller) => SingleChildScrollView(
        // Phones keep the page's own controller, which pull to refresh uses.
        controller: narrow ? null : controller,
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
            child: WebPageBody(children: children),
          ),
        ),
      ),
    );
  }
}
