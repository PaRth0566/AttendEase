import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../models/attendance_point.dart';

class AttendanceChartGeometry {
  final Rect plot;
  final DateTime start;
  final DateTime end;
  final double lo;
  final double hi;

  const AttendanceChartGeometry(
    this.plot,
    this.start,
    this.end,
    this.lo,
    this.hi,
  );

  double x(DateTime day) {
    final span = end.difference(start).inMinutes;
    if (span <= 0) return plot.left;
    return plot.left + plot.width * day.difference(start).inMinutes / span;
  }

  double y(double pct) => plot.top + plot.height * (1 - (pct - lo) / (hi - lo));

  Offset point(ProjPoint point) => Offset(x(point.day), y(point.pct));

  Path line(List<ProjPoint> points) {
    final first = point(points.first);
    final path = Path()..moveTo(first.dx, first.dy);
    for (final record in points.skip(1)) {
      final offset = point(record);
      path.lineTo(offset.dx, offset.dy);
    }
    return path;
  }
}

typedef HistoryRange = ({int first, int last});
typedef _HistoryDates = ({DateTime first, DateTime last});

/// Shared pointer handling and range readout for the overall and subject charts.
class AttendanceHistoryChart extends StatefulWidget {
  const AttendanceHistoryChart({
    super.key,
    required this.history,
    required this.geometry,
    required this.chart,
    required this.hoverTip,
    required this.rangeTip,
    this.hoverLayer,
    this.hoverWithMouse = true,
    this.dismissTouchOnRelease = false,
    this.projectedDays = const [],
  });

  final List<ProjPoint> history;
  final AttendanceChartGeometry geometry;
  final Iterable<DateTime> projectedDays;
  final CustomPainter Function(DateTime? hover, HistoryRange? range) chart;
  final Positioned Function(DateTime day, VoidCallback dismiss) hoverTip;

  /// Placed beside the two dates, unless it is [Positioned] and there is a
  /// [hoverLayer] to carry it.
  final Widget Function(ProjPoint first, ProjPoint last) rangeTip;

  /// Draws the tips. It is told where on the screen the fingers are, so that it
  /// can keep out from under them.
  final Widget Function(Positioned? tip, ValueListenable<List<Offset>> fingers)?
  hoverLayer;
  final bool hoverWithMouse;
  final bool dismissTouchOnRelease;

  @override
  State<AttendanceHistoryChart> createState() => _AttendanceHistoryChartState();
}

class _AttendanceHistoryChartState extends State<AttendanceHistoryChart> {
  final _touchPositions = <int, Offset>{};

  /// The same fingers, on the screen.
  final _fingers = <int, Offset>{};
  final _fingersOnScreen = ValueNotifier<List<Offset>>(const []);
  DateTime? _hover;
  _HistoryDates? _range;
  Offset? _dragOrigin;
  bool _dragInPlot = false;
  DateTime? _mouseRangeStart;
  bool _usedTwoFingers = false;
  Timer? _dismissTimer;

  @override
  void didUpdateWidget(AttendanceHistoryChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_touchPositions.length == 2) {
      _range = _readRange();
    } else if (_range != null && _rangeIndices == null) {
      _range = null;
    }
  }

  @override
  void dispose() {
    _dismissTimer?.cancel();
    _fingersOnScreen.dispose();
    super.dispose();
  }

  void _scheduleDismiss() {
    _dismissTimer?.cancel();
    if (_hover != null) {
      _dismissTimer = Timer(const Duration(milliseconds: 2800), _clearHover);
    }
  }

  void _clearHover() {
    _dismissTimer?.cancel();
    if (_hover != null) setState(() => _hover = null);
  }

  DateTime _nearestDay(double x, Iterable<DateTime> dates) {
    var best = dates.first;
    var bestDistance = double.infinity;
    for (final day in dates) {
      final distance = (widget.geometry.x(day) - x).abs();
      if (distance < bestDistance) {
        bestDistance = distance;
        best = day;
      }
    }
    return best;
  }

  Iterable<DateTime> get _historyDays =>
      widget.history.map((point) => point.day);

  void _updateHover(double x) {
    if (_range != null || _touchPositions.length >= 2) return;
    final best = _nearestDay(x, _historyDays.followedBy(widget.projectedDays));
    if (best != _hover) setState(() => _hover = best);
  }

  _HistoryDates? _readRange() {
    if (_touchPositions.length != 2 || widget.history.length < 2) return null;
    final first = _nearestDay(_touchPositions.values.first.dx, _historyDays);
    final last = _nearestDay(_touchPositions.values.last.dx, _historyDays);
    return _orderedRange(first, last);
  }

  _HistoryDates? _orderedRange(DateTime first, DateTime last) {
    if (first == last) return null;
    return first.isBefore(last)
        ? (first: first, last: last)
        : (first: last, last: first);
  }

  HistoryRange? get _rangeIndices {
    final range = _range;
    if (range == null) return null;
    final first = widget.history.indexWhere(
      (point) => point.day == range.first,
    );
    final last = widget.history.indexWhere((point) => point.day == range.last);
    return first >= 0 && last > first ? (first: first, last: last) : null;
  }

  void _trackFinger(PointerEvent event) {
    if (_touchPositions.containsKey(event.pointer)) {
      _fingers[event.pointer] = event.position;
    } else if (_fingers.remove(event.pointer) == null) {
      return;
    }
    _fingersOnScreen.value = List.unmodifiable(_fingers.values);
  }

  void _handleTouch(PointerEvent event) {
    if (event.kind != PointerDeviceKind.touch) return;
    _readTouch(event);
    _trackFinger(event);
  }

  void _readTouch(PointerEvent event) {
    switch (event) {
      case PointerDownEvent():
        if (_touchPositions.isEmpty) {
          _usedTwoFingers = false;
          if (_range != null) setState(() => _range = null);
        }
        if (!widget.geometry.plot.inflate(6).contains(event.localPosition)) {
          return;
        }
        _touchPositions[event.pointer] = event.localPosition;
      case PointerMoveEvent():
        if (!_touchPositions.containsKey(event.pointer)) return;
        _touchPositions[event.pointer] = event.localPosition;
      default:
        final removed = _touchPositions.remove(event.pointer);
        if (widget.dismissTouchOnRelease &&
            removed != null &&
            _touchPositions.isEmpty) {
          _clearHover();
          if (_range != null) setState(() => _range = null);
        }
        return;
    }

    if (_touchPositions.length != 2) return;
    _usedTwoFingers = true;
    _dismissTimer?.cancel();
    final range = _readRange();
    if (range == _range && _hover == null) return;
    setState(() {
      _range = range;
      _hover = null;
    });
  }

  void _tap(TapUpDetails event) {
    // Lifting either finger after a comparison should not open a date tooltip.
    if (event.kind == PointerDeviceKind.touch &&
        (_usedTwoFingers || widget.dismissTouchOnRelease)) {
      return;
    }
    if (event.kind == PointerDeviceKind.mouse && _range != null) {
      setState(() => _range = null);
    }
    if (!widget.geometry.plot.inflate(6).contains(event.localPosition)) {
      _clearHover();
      return;
    }
    _updateHover(event.localPosition.dx);
    _scheduleDismiss();
  }

  void _scrub(double x) {
    _dismissTimer?.cancel();
    _updateHover(x);
  }

  void _startDrag(DragStartDetails event) {
    final origin = _dragOrigin ?? event.localPosition;
    final geometry = widget.geometry;
    _dragInPlot = geometry.plot.inflate(6).contains(origin);
    if (!_dragInPlot) return;
    if (event.kind == PointerDeviceKind.mouse &&
        widget.history.length > 1 &&
        origin.dx >= geometry.x(widget.history.first.day) - 6 &&
        origin.dx <= geometry.x(widget.history.last.day) + 6) {
      _mouseRangeStart = _nearestDay(origin.dx, _historyDays);
    }
    _drag(event.localPosition.dx);
  }

  void _drag(double x) {
    if (!_dragInPlot || _usedTwoFingers && _touchPositions.isNotEmpty) return;
    final start = _mouseRangeStart;
    if (start == null) {
      _scrub(x);
      return;
    }
    _dismissTimer?.cancel();
    final range = _orderedRange(start, _nearestDay(x, _historyDays));
    if (range == _range && _hover == null) return;
    setState(() {
      _range = range;
      _hover = null;
    });
  }

  void _endDrag() {
    _dragInPlot = false;
    _mouseRangeStart = null;
    if (!widget.dismissTouchOnRelease || _touchPositions.isEmpty) {
      _scheduleDismiss();
    }
  }

  Widget _hoverOverlay(DateTime? hover, Positioned? rangeTip) {
    final tip =
        rangeTip ??
        (hover == null ? null : widget.hoverTip(hover, _clearHover));
    return widget.hoverLayer?.call(tip, _fingersOnScreen) ??
        Stack(clipBehavior: Clip.none, children: [?tip]);
  }

  @override
  Widget build(BuildContext context) {
    final range = _rangeIndices;
    final activeHover = _hover;
    final hover =
        activeHover != null &&
            _historyDays.followedBy(widget.projectedDays).contains(activeHover)
        ? activeHover
        : null;
    final g = widget.geometry;
    Positioned? rangeTip;
    Positioned? carriedRangeTip;
    if (range != null) {
      final first = widget.history[range.first];
      final last = widget.history[range.last];
      final tip = widget.rangeTip(first, last);
      if (tip is Positioned && widget.hoverLayer != null) {
        carriedRangeTip = tip;
      } else {
        rangeTip = Positioned.fill(
          child: IgnorePointer(
            child: CustomSingleChildLayout(
              delegate: _HistoryRangeTipLayout(
                plot: g.plot,
                first: g.point(first),
                last: g.point(last),
              ),
              child: tip,
            ),
          ),
        );
      }
    }
    return MouseRegion(
      onHover: widget.hoverWithMouse
          ? (event) => _scrub(event.localPosition.dx)
          : null,
      onExit: (_) => _clearHover(),
      child: RawGestureDetector(
        gestures: {
          if (widget.history.length > 1)
            _HistoryComparisonGesture:
                GestureRecognizerFactoryWithHandlers<_HistoryComparisonGesture>(
                  _HistoryComparisonGesture.new,
                  (gesture) => gesture.plot = g.plot.inflate(6),
                ),
        },
        child: Listener(
          onPointerDown: _handleTouch,
          onPointerMove: _handleTouch,
          onPointerUp: _handleTouch,
          onPointerCancel: _handleTouch,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: widget.dismissTouchOnRelease
                ? (event) {
                    if (event.kind == PointerDeviceKind.touch &&
                        _touchPositions.length == 1 &&
                        !_usedTwoFingers &&
                        g.plot.inflate(6).contains(event.localPosition)) {
                      _updateHover(event.localPosition.dx);
                    }
                  }
                : null,
            onTapUp: _tap,
            onHorizontalDragDown: (event) => _dragOrigin = event.localPosition,
            onHorizontalDragStart: _startDrag,
            onHorizontalDragUpdate: (event) => _drag(event.localPosition.dx),
            onHorizontalDragEnd: (_) => _endDrag(),
            onHorizontalDragCancel: _endDrag,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: CustomPaint(painter: widget.chart(hover, range)),
                ),
                if (rangeTip != null)
                  rangeTip
                else
                  Positioned.fill(child: _hoverOverlay(hover, carriedRangeTip)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A second finger on the plot reserves the gesture for date comparison.
/// Single-finger vertical swipes can still win the parent scroll's arena.
class _HistoryComparisonGesture extends OneSequenceGestureRecognizer {
  _HistoryComparisonGesture()
    : super(supportedDevices: {PointerDeviceKind.touch});

  late Rect plot;
  final _pointers = <int>{};

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      super.isPointerAllowed(event) && plot.contains(event.localPosition);

  @override
  void handleNonAllowedPointer(PointerDownEvent event) {}

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _pointers.add(event.pointer);
    if (_pointers.length >= 2) resolve(GestureDisposition.accepted);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is! PointerUpEvent && event is! PointerCancelEvent) return;
    _pointers.remove(event.pointer);
    resolvePointer(event.pointer, GestureDisposition.rejected);
    stopTrackingPointer(event.pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'attendance date comparison';
}

/// Paints the shape under the range behind the chart lines, then the guides,
/// highlighted line and dots on top.
class AttendanceRangeHighlight {
  AttendanceRangeHighlight({
    required List<ProjPoint> history,
    required HistoryRange? range,
    required this.geometry,
    required this.up,
    required this.down,
    required this.neutral,
    required this.markerSurface,
    this.fillUp,
    this.fillDown,
  }) : interval = range == null
           ? const []
           : history.sublist(range.first, range.last + 1);

  final AttendanceChartGeometry geometry;
  final Color up;
  final Color down;
  final Color neutral;
  final Color markerSurface;
  final Color? fillUp;
  final Color? fillDown;
  final List<ProjPoint> interval;

  Color _rangeColor(Color positive, Color negative) {
    final change = interval.last.pct - interval.first.pct;
    if (change.abs() < 1e-9) return neutral;
    return change > 0 ? positive : negative;
  }

  Color get _color => _rangeColor(up, down);

  void paintFill(Canvas canvas) {
    if (interval.isEmpty) return;
    final plot = geometry.plot;
    final left = geometry.x(interval.first.day);
    final right = geometry.x(interval.last.day);
    final color = _rangeColor(fillUp ?? up, fillDown ?? down);
    final top = interval.map((point) => geometry.y(point.pct)).reduce(math.min);
    canvas.drawPath(
      geometry.line(interval)
        ..lineTo(right, plot.bottom)
        ..lineTo(left, plot.bottom)
        ..close(),
      Paint()
        ..shader =
            LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                color.withValues(alpha: 0.32),
                color.withValues(alpha: 0.03),
              ],
            ).createShader(
              Rect.fromLTRB(
                left,
                math.min(plot.bottom - 1, top),
                right,
                plot.bottom,
              ),
            ),
    );
  }

  void paintStroke(Canvas canvas) {
    if (interval.isEmpty) return;
    final color = _color;
    _guide(canvas, interval.first, color);
    _guide(canvas, interval.last, color);
    canvas.drawPath(
      geometry.line(interval),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2.5,
    );
  }

  void paintMarkers(Canvas canvas) {
    if (interval.isEmpty) return;
    final color = _color;
    _dot(canvas, interval.first, color);
    _dot(canvas, interval.last, color);
  }

  void _guide(Canvas canvas, ProjPoint point, Color color) {
    final x = geometry.x(point.day);
    canvas.drawLine(
      Offset(x, geometry.plot.top),
      Offset(x, geometry.plot.bottom),
      Paint()..color = color.withValues(alpha: 0.33),
    );
  }

  void _dot(Canvas canvas, ProjPoint point, Color color) {
    final offset = geometry.point(point);
    canvas.drawCircle(offset, 6, Paint()..color = markerSurface);
    canvas.drawCircle(offset, 4, Paint()..color = color);
  }
}

class _HistoryRangeTipLayout extends SingleChildLayoutDelegate {
  const _HistoryRangeTipLayout({
    required this.plot,
    required this.first,
    required this.last,
  });

  final Rect plot;
  final Offset first;
  final Offset last;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: math.min(constraints.maxWidth, 176.0));

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const gap = 10.0;
    final maxX = math.max(0.0, size.width - childSize.width);
    final maxY = math.max(plot.top, plot.bottom - childSize.height);
    final center = ((first.dx + last.dx - childSize.width) / 2).clamp(
      0.0,
      maxX,
    );
    final after = last.dx + gap;
    final before = first.dx - gap - childSize.width;
    final xs = [
      if (after <= maxX) after,
      if (before >= 0) before,
      center,
      0.0,
      maxX,
    ];
    final ys = [
      plot.top,
      maxY,
      for (final point in [first, last]) ...[
        (point.dy - gap - childSize.height).clamp(plot.top, maxY),
        (point.dy + gap).clamp(plot.top, maxY),
      ],
    ];
    for (final x in xs) {
      for (final y in ys) {
        final rect = (Offset(x, y) & childSize).inflate(8);
        if (!rect.contains(first) && !rect.contains(last)) return Offset(x, y);
      }
    }
    return Offset(center, plot.top);
  }

  @override
  bool shouldRelayout(_HistoryRangeTipLayout oldDelegate) =>
      oldDelegate.plot != plot ||
      oldDelegate.first != first ||
      oldDelegate.last != last;
}
