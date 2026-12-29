import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'web_late_theme.dart';

/// A [WebPageColumn] that is up at once and fills in below the fold.
///
/// Building a whole page took most of the wait for it, and nearly all of that
/// was for parts out of sight. The top comes first, then one more part in each
/// frame, so a tap or a scroll is never kept waiting for more than one.
class WebPageBody extends StatefulWidget {
  const WebPageBody({super.key, required this.children});

  final List<Widget> children;

  /// Off in widget tests, which look for the whole page after one frame.
  @visibleForTesting
  static bool gradual = kIsWeb;

  @override
  State<WebPageBody> createState() => _WebPageBodyState();
}

class _WebPageBodyState extends State<WebPageBody> {
  /// Enough parts, not counting gaps, to fill a window.
  static const _first = 3;

  int _parts = _first;
  bool _whole = false;
  Timer? _turn;

  /// How many children hold the parts due so far.
  int _count() {
    var parts = 0;
    for (final (index, child) in widget.children.indexed) {
      if (child is! SizedBox && ++parts > _parts) return index;
    }
    return widget.children.length;
  }

  /// The browser draws a frame some time after it is built. Going straight on
  /// to the next part would hold back the picture of the first ones.
  void _next() {
    if (_turn?.isActive ?? false) return;
    _turn = Timer(
      Duration(milliseconds: _parts == _first ? 80 : 16),
      () => setState(() => _parts++),
    );
  }

  @override
  void dispose() {
    _turn?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!WebPageBody.gradual) return WebPageColumn(children: widget.children);
    final count = _whole ? widget.children.length : _count();
    if (count == widget.children.length) {
      _whole = true;
    } else {
      _next();
    }
    return WebPageColumn(
      children: [
        for (final child in widget.children.take(count))
          child is SizedBox ? child : WebLateTheme(child: child),
      ],
    );
  }
}

/// A column that paints only the children near the window.
///
/// The web engine redraws the whole scene on every frame, including whatever a
/// long page has scrolled out of sight. Each child gets its own layer, which is
/// kept while it is away, so coming back costs nothing either.
class WebPageColumn extends Column {
  WebPageColumn({super.key, required List<Widget> children})
    : super(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final child in children) RepaintBoundary(child: child)],
      );

  @override
  RenderFlex createRenderObject(BuildContext context) => _RenderPageColumn(
    direction: direction,
    mainAxisAlignment: mainAxisAlignment,
    mainAxisSize: mainAxisSize,
    crossAxisAlignment: crossAxisAlignment,
    textDirection: getEffectiveTextDirection(context),
    verticalDirection: verticalDirection,
  );
}

class _RenderPageColumn extends RenderFlex {
  _RenderPageColumn({
    super.direction,
    super.mainAxisAlignment,
    super.mainAxisSize,
    super.crossAxisAlignment,
    super.textDirection,
    super.verticalDirection,
  });

  /// Shadows and lifted glass reach a little past their own box.
  static const _reach = 90.0;

  @override
  void paint(PaintingContext context, Offset offset) {
    final window = context.estimatedBounds.inflate(_reach);
    var child = firstChild;
    while (child != null) {
      final data = child.parentData! as FlexParentData;
      final at = data.offset + offset;
      if (window.overlaps(at & child.size)) context.paintChild(child, at);
      child = data.nextSibling;
    }
  }
}
