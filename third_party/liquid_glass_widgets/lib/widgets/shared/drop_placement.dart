// AttendEase addition — see README.attendease.md ("liquidMotion").

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../utils/draggable_indicator_physics.dart';

/// Places a tab bar's pill by transform alone.
///
/// The child is laid out once, at the size of the fully lifted pill, and is
/// then slid, shrunk and stretched while painting. Moving it through layout, as
/// the plain indicator does, has the lens re-rasterise its shape every frame.
class DropPlacement extends SingleChildRenderObjectWidget {
  const DropPlacement({
    required this.alignmentX,
    required this.lift,
    required this.stretch,
    required this.itemCount,
    required this.padding,
    required this.expansion,
    required super.child,
    super.key,
  });

  /// Where the pill sits, from -1 at the first tab to 1 at the last.
  final double alignmentX;

  /// 0 at rest inside its tab, 1 lifted and grown by [expansion].
  final double lift;

  /// See [DraggableIndicatorPhysics.buildDropTransform].
  final double stretch;
  final int itemCount;
  final EdgeInsets padding;
  final EdgeInsets expansion;

  @override
  RenderDropPlacement createRenderObject(BuildContext context) =>
      RenderDropPlacement(
        alignmentX: alignmentX,
        lift: lift,
        stretch: stretch,
        itemCount: itemCount,
        padding: padding,
        expansion: expansion,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderDropPlacement renderObject,
  ) {
    renderObject
      ..place(alignmentX: alignmentX, lift: lift, stretch: stretch)
      ..resize(itemCount: itemCount, padding: padding, expansion: expansion);
  }
}

class RenderDropPlacement extends RenderBox
    with RenderObjectWithChildMixin<RenderBox> {
  RenderDropPlacement({
    required double alignmentX,
    required double lift,
    required double stretch,
    required int itemCount,
    required EdgeInsets padding,
    required EdgeInsets expansion,
  })  : _alignmentX = alignmentX,
        _lift = lift,
        _stretch = stretch,
        _itemCount = itemCount,
        _padding = padding,
        _expansion = expansion;

  double _alignmentX;
  double _lift;
  double _stretch;
  int _itemCount;
  EdgeInsets _padding;
  EdgeInsets _expansion;

  void place({
    required double alignmentX,
    required double lift,
    required double stretch,
  }) {
    if (alignmentX == _alignmentX && lift == _lift && stretch == _stretch) {
      return;
    }
    _alignmentX = alignmentX;
    _lift = lift;
    _stretch = stretch;
    markNeedsPaint();
  }

  void resize({
    required int itemCount,
    required EdgeInsets padding,
    required EdgeInsets expansion,
  }) {
    if (itemCount == _itemCount &&
        padding == _padding &&
        expansion == _expansion) {
      return;
    }
    _itemCount = itemCount;
    _padding = padding;
    _expansion = expansion;
    markNeedsLayout();
  }

  Rect get _track => _padding.deflateRect(Offset.zero & size);
  Size get _slot => Size(_track.width / _itemCount, _track.height);

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() =>
      child?.layout(BoxConstraints.tight(_expansion.inflateSize(_slot)));

  /// Read while the lens paints, before this object does, so it is always
  /// derived from the current values and never from the last paint.
  Matrix4 get _transform {
    final slot = _slot;
    final lifted = _expansion.inflateSize(slot);
    final slack = _track.width - slot.width;
    final center = Offset(
      _track.left +
          slack * (_alignmentX + 1) / 2 +
          slot.width / 2 +
          (_expansion.right - _expansion.left) / 2 * _lift,
      _track.center.dy + (_expansion.bottom - _expansion.top) / 2 * _lift,
    );
    double grown(double rest, double full) =>
        full == 0 ? 1 : (rest + (full - rest) * _lift) / full;
    return Matrix4.translationValues(center.dx, center.dy, 0)
      ..multiply(DraggableIndicatorPhysics.buildDropTransform(_stretch))
      ..multiply(
        Matrix4.diagonal3Values(
          grown(slot.width, lifted.width),
          grown(slot.height, lifted.height),
          1,
        ),
      )
      ..multiply(
        Matrix4.translationValues(-lifted.width / 2, -lifted.height / 2, 0),
      );
  }

  /// Keeps the transform out of the child's own canvas. The `standard` lens
  /// takes its origin from that canvas, and Impeller hands its shader
  /// coordinates from before the transform, so the two would disagree.
  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.multiply(_transform);

  @override
  bool hitTestSelf(Offset position) => false;

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) {
      layer = null;
      return;
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      _transform,
      (context, offset) => context.paintChild(child, offset),
      oldLayer: layer as TransformLayer?,
    );
  }
}

/// Tells a lens that something above it has moved.
///
/// A lens draws itself in screen coordinates, and finds out that it has moved
/// only once the frame is composited, which leaves it one frame behind the
/// pill. A new [token] has it repaint in the frame that moved it.
class LensMotion extends InheritedWidget {
  const LensMotion({required this.token, required super.child, super.key});

  final Object token;

  static Object? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LensMotion>()?.token;

  @override
  bool updateShouldNotify(LensMotion oldWidget) => token != oldWidget.token;
}
