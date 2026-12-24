import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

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
