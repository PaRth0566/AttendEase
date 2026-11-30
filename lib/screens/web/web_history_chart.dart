import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'web_ui.dart';

class ProjPoint {
  final DateTime day;
  final double pct;
  const ProjPoint(this.day, this.pct);
}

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
class WebHistoryChart extends StatefulWidget {
  const WebHistoryChart({
    super.key,
    required this.history,
    required this.geometry,
    required this.chart,
    required this.hoverTip,
    this.projectedDays = const [],
  });

  final List<ProjPoint> history;
  final AttendanceChartGeometry geometry;
  final Iterable<DateTime> projectedDays;
  final CustomPainter Function(DateTime? hover, HistoryRange? range) chart;
  final Positioned Function(DateTime day, VoidCallback dismiss) hoverTip;

  @override
  State<WebHistoryChart> createState() => _WebHistoryChartState();
}

class _WebHistoryChartState extends State<WebHistoryChart> {
  final _touchPositions = <int, Offset>{};
  DateTime? _hover;
  _HistoryDates? _range;
  Offset? _dragOrigin;
  DateTime? _mouseRangeStart;
  bool _usedTwoFingers = false;
  Timer? _dismissTimer;

  @override
  void didUpdateWidget(WebHistoryChart oldWidget) {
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

  void _handleTouch(PointerEvent event) {
    if (event.kind != PointerDeviceKind.touch) return;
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
        _touchPositions.remove(event.pointer);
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
    if (event.kind == PointerDeviceKind.touch && _usedTwoFingers) return;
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
    if (event.kind == PointerDeviceKind.mouse &&
        widget.history.length > 1 &&
        geometry.plot.inflate(6).contains(origin) &&
        origin.dx >= geometry.x(widget.history.first.day) - 6 &&
        origin.dx <= geometry.x(widget.history.last.day) + 6) {
      _mouseRangeStart = _nearestDay(origin.dx, _historyDays);
    }
    _drag(event.localPosition.dx);
  }

  void _drag(double x) {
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
    _mouseRangeStart = null;
    _scheduleDismiss();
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
    if (range != null) {
      final first = widget.history[range.first];
      final last = widget.history[range.last];
      rangeTip = Positioned.fill(
        child: IgnorePointer(
          child: CustomSingleChildLayout(
            delegate: _HistoryRangeTipLayout(
              plot: g.plot,
              first: g.point(first),
              last: g.point(last),
            ),
            child: _HistoryRangeTip(first: first, last: last),
          ),
        ),
      );
    }
    return MouseRegion(
      onHover: webNarrow(context)
          ? null
          : (event) => _scrub(event.localPosition.dx),
      onExit: (_) => _clearHover(),
      child: Listener(
        onPointerDown: _handleTouch,
        onPointerMove: _handleTouch,
        onPointerUp: _handleTouch,
        onPointerCancel: _handleTouch,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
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
                Positioned.fill(
                  child: GlassTooltipLayer(
                    tip: hover == null
                        ? null
                        : widget.hoverTip(hover, _clearHover),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

Color _rangeColor(WebPalette p, double change) {
  if (change.abs() < 1e-9) return p.muted;
  return change > 0 ? p.good : p.bad;
}

/// Paints the shape under the range behind the chart lines, then the guides,
/// highlighted line and dots on top.
class HistoryRangeHighlight {
  HistoryRangeHighlight({
    required List<ProjPoint> history,
    required HistoryRange? range,
    required this.geometry,
    required this.palette,
  }) : interval = range == null
           ? const []
           : history.sublist(range.first, range.last + 1);

  final AttendanceChartGeometry geometry;
  final WebPalette palette;
  final List<ProjPoint> interval;

  Color get _color =>
      _rangeColor(palette, interval.last.pct - interval.first.pct);

  void paintFill(Canvas canvas) {
    if (interval.isEmpty) return;
    final plot = geometry.plot;
    final left = geometry.x(interval.first.day);
    final right = geometry.x(interval.last.day);
    final color = _color;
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
    canvas.drawCircle(offset, 6, Paint()..color = palette.raised);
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

class _HistoryRangeTip extends StatelessWidget {
  const _HistoryRangeTip({required this.first, required this.last});

  final ProjPoint first;
  final ProjPoint last;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final change = last.pct - first.pct;
    final magnitude = change.abs();
    final amount = magnitude < 1e-9
        ? 'No change'
        : '${change > 0 ? '+' : '−'}${magnitude < .01 ? '<0.01' : NumberFormat('0.##').format(magnitude)}%';
    final date = DateFormat(
      first.day.year == last.day.year ? 'd MMM' : 'd MMM yyyy',
    );
    return GlassTooltipSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            amount,
            style: sans(15, _rangeColor(p, change), weight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            '${date.format(first.day)} – ${date.format(last.day)}',
            style: sans(11.5, p.muted),
          ),
          Text(
            '${formatPercent(first.pct)} → ${formatPercent(last.pct)}',
            style: sans(12, p.ink, tabular: true),
          ),
        ],
      ),
    );
  }
}
