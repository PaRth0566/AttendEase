import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../models/attendance_point.dart';
import '../../widgets/attendance_history_chart.dart';
import 'web_ui.dart';

export '../../models/attendance_point.dart';
export '../../widgets/attendance_history_chart.dart'
    show AttendanceChartGeometry, HistoryRange;

class WebHistoryChart extends StatelessWidget {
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
  Widget build(BuildContext context) => AttendanceHistoryChart(
    history: history,
    geometry: geometry,
    chart: chart,
    hoverTip: hoverTip,
    projectedDays: projectedDays,
    hoverWithMouse: !webNarrow(context),
    dismissTouchOnRelease: true,
    hoverLayer: (tip, _) =>
        tip == null ? const SizedBox.shrink() : GlassTooltipLayer(tip: tip),
    rangeTip: (first, last) => _HistoryRangeTip(first: first, last: last),
  );
}

class HistoryRangeHighlight extends AttendanceRangeHighlight {
  HistoryRangeHighlight({
    required super.history,
    required super.range,
    required super.geometry,
    required WebPalette palette,
  }) : super(
         up: palette.good,
         down: palette.bad,
         neutral: palette.muted,
         markerSurface: palette.raised,
       );
}

Color _rangeColor(WebPalette p, double change) {
  if (change.abs() < 1e-9) return p.muted;
  return change > 0 ? p.good : p.bad;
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
