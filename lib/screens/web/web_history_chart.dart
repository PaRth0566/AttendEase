import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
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
typedef HistorySelection = ({int? anchor, HistoryRange? range});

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
  final CustomPainter Function(DateTime? hover, HistorySelection selection)
  chart;
  final Positioned Function(DateTime day, VoidCallback dismiss) hoverTip;

  @override
  State<WebHistoryChart> createState() => _WebHistoryChartState();
}

class _WebHistoryChartState extends State<WebHistoryChart> {
  DateTime? _hover;
  DateTime? _rangeStart;
  DateTime? _rangeEnd;
  bool _draggingHistory = false;
  Timer? _dismissTimer;

  @override
  void dispose() {
    _dismissTimer?.cancel();
    super.dispose();
  }

  void _scheduleDismiss() {
    _dismissTimer?.cancel();
    _dismissTimer = Timer(const Duration(milliseconds: 2800), _clearHover);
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
    final best = _nearestDay(x, _historyDays.followedBy(widget.projectedDays));
    if (best != _hover) setState(() => _hover = best);
  }

  HistorySelection get _selection {
    final first = widget.history.indexWhere(
      (point) => point.day == _rangeStart,
    );
    final last = widget.history.indexWhere((point) => point.day == _rangeEnd);
    if (first >= 0 && last >= 0 && first != last) {
      return (
        anchor: null,
        range: (first: math.min(first, last), last: math.max(first, last)),
      );
    }
    return (anchor: first < 0 ? null : first, range: null);
  }

  void _clearRange() {
    if (_rangeStart == null && _rangeEnd == null) return;
    setState(() {
      _rangeStart = null;
      _rangeEnd = null;
    });
  }

  bool _touchesHistory(Offset position, double rightTolerance) {
    final g = widget.geometry;
    return widget.history.length > 1 &&
        position.dx >= g.x(widget.history.first.day) - 6 &&
        position.dx <= g.x(widget.history.last.day) + rightTolerance &&
        g.plot.inflate(6).contains(position);
  }

  void _tap(Offset position, {required bool narrow}) {
    if (!narrow) {
      if (_selection.range != null) {
        _clearRange();
      } else {
        _updateHover(position.dx);
        _scheduleDismiss();
      }
      return;
    }

    if (!widget.geometry.plot.inflate(6).contains(position)) {
      _clearRange();
      _clearHover();
      return;
    }
    if (!_touchesHistory(position, 4)) {
      _clearRange();
      _updateHover(position.dx);
      _scheduleDismiss();
      return;
    }

    _dismissTimer?.cancel();
    final day = _nearestDay(position.dx, _historyDays);
    setState(() {
      _hover = null;
      if (day == _rangeStart || day == _rangeEnd) {
        _rangeStart = null;
        _rangeEnd = null;
      } else if (_rangeEnd == null && _historyDays.contains(_rangeStart)) {
        _rangeEnd = day;
      } else {
        _rangeStart = day;
        _rangeEnd = null;
      }
    });
  }

  void _startDrag(Offset position) {
    _dismissTimer?.cancel();
    _draggingHistory = _touchesHistory(position, 2);
    if (!_draggingHistory) {
      _clearRange();
      _updateHover(position.dx);
      return;
    }
    final start = _nearestDay(position.dx, _historyDays);
    setState(() {
      _hover = null;
      _rangeStart = start;
      _rangeEnd = start;
    });
  }

  void _updateDrag(double x) {
    if (!_draggingHistory) {
      _updateHover(x);
      return;
    }
    final end = _nearestDay(x, _historyDays);
    if (end != _rangeEnd) setState(() => _rangeEnd = end);
  }

  void _endDrag() {
    if (!_draggingHistory) {
      _scheduleDismiss();
    } else if (_rangeStart == _rangeEnd) {
      _clearRange();
    }
    _draggingHistory = false;
  }

  @override
  Widget build(BuildContext context) {
    final narrow = webNarrow(context);
    final selection = _selection;
    final range = selection.range;
    final activeHover = _hover;
    final hover =
        activeHover != null &&
            range == null &&
            selection.anchor == null &&
            _historyDays.followedBy(widget.projectedDays).contains(activeHover)
        ? activeHover
        : null;
    final g = widget.geometry;
    Positioned? tip;
    if (range != null) {
      final first = widget.history[range.first];
      final last = widget.history[range.last];
      tip = Positioned.fill(
        child: CustomSingleChildLayout(
          delegate: _HistoryRangeTipLayout(
            plot: g.plot,
            first: g.point(first),
            last: g.point(last),
          ),
          child: IgnorePointer(
            ignoring: narrow,
            child: GestureDetector(
              onTap: _clearRange,
              child: _HistoryRangeTip(first: first, last: last),
            ),
          ),
        ),
      );
    } else if (hover != null) {
      tip = widget.hoverTip(hover, _clearHover);
    }
    return MouseRegion(
      onHover: narrow
          ? null
          : (event) {
              if (_draggingHistory || range != null) return;
              _dismissTimer?.cancel();
              _updateHover(event.localPosition.dx);
            },
      onExit: (_) => _clearHover(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onTapUp: (event) => _tap(event.localPosition, narrow: narrow),
        onHorizontalDragStart: (event) => _startDrag(event.localPosition),
        onHorizontalDragUpdate: (event) => _updateDrag(event.localPosition.dx),
        onHorizontalDragEnd: (_) => _endDrag(),
        onHorizontalDragCancel: _endDrag,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: CustomPaint(painter: widget.chart(hover, selection)),
            ),
            Positioned.fill(child: GlassTooltipLayer(tip: tip)),
          ],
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
    required this.history,
    required this.selection,
    required this.geometry,
    required this.palette,
  }) : interval = selection.range == null
           ? const []
           : history.sublist(selection.range!.first, selection.range!.last + 1);

  final List<ProjPoint> history;
  final HistorySelection selection;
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
    final anchor = selection.anchor;
    if (interval.isNotEmpty) {
      final color = _color;
      _dot(canvas, interval.first, color);
      _dot(canvas, interval.last, color);
    } else if (anchor != null) {
      final point = history[anchor];
      _guide(canvas, point, palette.accent);
      _dot(canvas, point, palette.accent);
    }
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
