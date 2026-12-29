import 'dart:async';

import 'package:flutter/material.dart';

/// Hands [child] a new theme at once if anyone can see it, and in its own turn
/// if not.
///
/// A theme switch used to redraw every tab and the whole length of every page
/// before it could show anything, most of it out of sight.
class WebLateTheme extends StatefulWidget {
  const WebLateTheme({super.key, required this.child, this.active});

  final Widget child;

  /// Overrides [TickerMode] for a tab sliding in as a preview while its
  /// tickers remain paused.
  final bool? active;

  /// Long enough for the new theme to have opened.
  static const _pause = Duration(milliseconds: 520);

  static final _behind = <_WebLateThemeState>{};
  static Timer? _turn;

  static void _drop(_WebLateThemeState state) {
    _behind.remove(state);
    if (_behind.isEmpty) {
      _turn?.cancel();
      _turn = null;
    }
  }

  /// One part in each frame, so none of them is felt.
  static void _catchUp() {
    _turn = null;
    if (_behind.isEmpty) return;
    final next = _behind.first;
    _behind.remove(next);
    if (next.mounted) next._take();
    if (_behind.isNotEmpty) {
      _turn = Timer(const Duration(milliseconds: 24), _catchUp);
    }
  }

  @override
  State<WebLateTheme> createState() => _WebLateThemeState();
}

class _WebLateThemeVisibility extends InheritedWidget {
  const _WebLateThemeVisibility({required this.visible, required super.child});

  final bool visible;

  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_WebLateThemeVisibility>()
          ?.visible ??
      TickerMode.valuesOf(context).enabled;

  @override
  bool updateShouldNotify(_WebLateThemeVisibility old) =>
      old.visible != visible;
}

class _WebLateThemeState extends State<WebLateTheme> {
  late ThemeData _theme;
  ThemeData? _pending;
  bool _started = false;
  bool _visible = true;
  ScrollPosition? _scroll;

  bool get _active => widget.active ?? _visible;

  /// Within a window's height of being seen, in case the page is scrolled
  /// before its turn comes.
  bool _isNear(double window) {
    // The page of a tab that is not open (and not being previewed).
    if (!_active) return false;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || window <= 0) {
      return true;
    }
    final top = box.localToGlobal(Offset.zero).dy;
    return top < window * 2 && top + box.size.height > -window;
  }

  double get _windowHeight =>
      context.getInheritedWidgetOfExactType<MediaQuery>()?.data.size.height ??
      0;

  void _attachScroll() {
    final next = Scrollable.maybeOf(context)?.position;
    if (_scroll == next) return;
    _scroll?.removeListener(_onScroll);
    _scroll = next;
    _scroll?.addListener(_onScroll);
  }

  void _detachScroll() {
    _scroll?.removeListener(_onScroll);
    _scroll = null;
  }

  void _onScroll() {
    if (!mounted || _pending == null) return;
    final window = _scroll?.hasViewportDimension == true
        ? _scroll!.viewportDimension
        : _windowHeight;
    if (_isNear(window)) _take();
  }

  void _sync(ThemeData next) {
    if (!_started || next.brightness == _theme.brightness || _isNear(_windowHeight)) {
      _started = true;
      _theme = next;
      _pending = null;
      _detachScroll();
      WebLateTheme._drop(this);
    } else {
      _pending = next;
      WebLateTheme._behind.add(this);
      if (_active) {
        _attachScroll();
      } else {
        _detachScroll();
      }
      WebLateTheme._turn ??= Timer(WebLateTheme._pause, WebLateTheme._catchUp);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.active == null) _visible = _WebLateThemeVisibility.of(context);
    _sync(Theme.of(context));
  }

  @override
  void didUpdateWidget(WebLateTheme oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active == widget.active) return;
    if (widget.active == null) _visible = _WebLateThemeVisibility.of(context);
    final pending = _pending;
    if (pending != null) _sync(pending);
  }

  void _take() {
    final next = _pending;
    _pending = null;
    _detachScroll();
    WebLateTheme._drop(this);
    if (next != null) setState(() => _theme = next);
  }

  @override
  void dispose() {
    _pending = null;
    _detachScroll();
    WebLateTheme._drop(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themed = Theme(data: _theme, child: widget.child);
    final active = widget.active;
    return active == null
        ? themed
        : _WebLateThemeVisibility(visible: active, child: themed);
  }
}
