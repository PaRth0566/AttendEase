import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat, NumberFormat;

import '../models/attendance_point.dart';
import '../theme/app_colors.dart';
import '../theme/app_motion.dart';
import '../theme/attendance_chart_palette.dart';
import '../utils/attendance_projection.dart';
import 'attendance_history_chart.dart';
import 'glass_tip.dart';

const attendanceChartGestureHint =
    'Drag to inspect a date. Hold two fingers to compare dates.';

/// The app's attendance chart, themed by Material and used by the dashboard
/// and subject details.
class AttendanceLineChart extends StatefulWidget {
  const AttendanceLineChart({
    super.key,
    required this.history,
    this.from,
    this.to,
    this.target,
    this.targetLabel = 'Target',
    this.projected = const [],
    this.projectedNames = const [],
    this.scenarioReveal,
    this.animateHistory = false,
  });

  final List<ProjPoint> history;
  final Animation<double>? scenarioReveal;
  final DateTime? from;
  final DateTime? to;
  final double? target;
  final String targetLabel;
  final List<ProjLine> projected;

  /// What the legend beside the graph calls each of [projected], so that the
  /// tooltip says the same. A line's own short name where there is none.
  final List<String> projectedNames;
  final bool animateHistory;

  @override
  State<AttendanceLineChart> createState() => _AttendanceLineChartState();
}

class _AttendanceLineChartState extends State<AttendanceLineChart>
    with SingleTickerProviderStateMixin {
  AnimationController? _historyReveal;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateHistoryReveal();
  }

  @override
  void didUpdateWidget(AttendanceLineChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animateHistory != widget.animateHistory) {
      _updateHistoryReveal();
    }
  }

  void _updateHistoryReveal() {
    if (!widget.animateHistory) return;
    final reveal = _historyReveal ??= AnimationController(
      vsync: this,
      duration: AppMotion.slow,
    );
    if (MediaQuery.disableAnimationsOf(context)) {
      reveal.value = 1;
    } else if (reveal.isDismissed && !reveal.isAnimating) {
      reveal.forward();
    }
  }

  @override
  void dispose() {
    _historyReveal?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AttendanceLineChart(
      :history,
      :from,
      :to,
      :target,
      :targetLabel,
      :projected,
      :scenarioReveal,
      :animateHistory,
    ) = widget;
    final theme = Theme.of(context);
    final colors = context.appColors;
    final scheme = theme.colorScheme;
    final axis = theme.textTheme.labelSmall!.copyWith(
      fontSize: 11,
      color: scheme.onSurfaceVariant,
    );
    final seriesColors = attendanceSeriesColors(theme.brightness);
    final isForecast = projected.isNotEmpty;
    final dark = theme.brightness == Brightness.dark;
    final actualColor = isForecast
        ? attendanceHistoryColor(theme.brightness)
        : seriesColors.first;
    final surface = theme.cardTheme.color ?? scheme.surface;
    final end = to ?? history.last.day;
    final future = projected.firstOrNull?.points;
    final forecastStart = future != null && future.length > 1
        ? future.first.day
        : null;
    final dayFormat = DateFormat('d MMM');
    final percent = NumberFormat('0.#');
    final values = [
      ...history.map((point) => point.pct),
      for (final line in projected) ...line.points.map((point) => point.pct),
      ?target,
    ];
    final minimum = values.reduce(math.min);
    final low = isForecast
        ? (((minimum - 2) / 5).floor() * 5.0).clamp(0.0, 95.0)
        : (minimum < 40 ? 0.0 : 40.0);

    return LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.maxWidth < 80 || bounds.maxHeight < 55) {
          return const SizedBox.shrink();
        }
        final geometry = AttendanceChartGeometry(
          Rect.fromLTRB(
            42,
            isForecast ? 24 : 10,
            bounds.maxWidth - 8,
            bounds.maxHeight - 26,
          ),
          from ?? history.first.day,
          end,
          low,
          100,
        );
        return AttendanceHistoryChart(
          history: history,
          geometry: geometry,
          dismissTouchOnRelease: true,
          projectedDays: future?.skip(1).map((point) => point.day) ?? const [],
          chart: (hover, range) => _AttendanceLinePainter(
            geometry: geometry,
            history: history,
            projected: projected,
            scenarioReveal: scenarioReveal,
            historyReveal: animateHistory ? _historyReveal : null,
            forecastStart: forecastStart,
            target: target,
            hover: hover,
            axis: axis,
            grid: scheme.onSurface.withValues(alpha: dark ? .20 : .14),
            targetColor: colors.onDangerContainer,
            surface: surface,
            shading: Color.alphaBlend(
              scheme.onSurface.withValues(alpha: dark ? .055 : .045),
              surface,
            ),
            actualColor: actualColor,
            seriesColors: seriesColors,
            highlight: AttendanceRangeHighlight(
              history: history,
              range: range,
              geometry: geometry,
              up: colors.onSuccessContainer,
              down: colors.onDangerContainer,
              fillUp: const Color(0xFF9AE6B4),
              fillDown: const Color(0xFFFCA5A5),
              neutral: scheme.onSurfaceVariant,
              markerSurface: surface,
            ),
          ),
          hoverLayer: (tip) => LiquidTipLayer(tip: tip),
          hoverTip: (day, _) {
            final projectedDay =
                forecastStart != null && day.isAfter(forecastStart);
            ProjPoint? on(List<ProjPoint> points) =>
                points.where((point) => point.day == day).firstOrNull;
            String value(double pct) => '${pct.toStringAsFixed(1)}%';
            // The lines crossing this day, and the graph's own colours for them.
            final entries = <GlassTipEntry>[];
            final heights = <double>[];
            if (projectedDay) {
              for (final (index, line) in projected.indexed) {
                if (on(line.points) case final point?) {
                  heights.add(geometry.y(point.pct));
                  entries.add((
                    label:
                        widget.projectedNames.elementAtOrNull(index) ??
                        line.short,
                    value: value(point.pct),
                    color: seriesColors[index],
                    dashed: true,
                  ));
                }
              }
            } else if (on(history) case final point?) {
              heights.add(geometry.y(point.pct));
              entries.add((
                label: 'So far',
                value: value(point.pct),
                color: actualColor,
                dashed: false,
              ));
              if (isForecast) {
                if (target case final target?) {
                  entries.add((
                    label: targetLabel,
                    value: '${percent.format(target)}%',
                    color: colors.onDangerContainer,
                    dashed: true,
                  ));
                }
              }
            }

            final wanted = GlassTip.sizeFor(context, entries.length);
            final width = math.min(wanted.width, bounds.maxWidth);
            const gap = 16.0;
            // Above the lines, clear of the finger. Under them when they run
            // too near the top for that.
            final above = heights.reduce(math.min) - gap - wanted.height;
            final below = heights.reduce(math.max) + gap;
            final top = above >= -12
                ? above
                : below + wanted.height <= bounds.maxHeight
                ? below
                : -12.0;
            return Positioned(
              left: (geometry.x(day) - width / 2).clamp(
                0.0,
                bounds.maxWidth - width,
              ),
              top: top,
              width: width,
              height: wanted.height,
              child: GlassTip(
                title: [
                  (isForecast ? DateFormat('EEE d MMM') : dayFormat).format(
                    day,
                  ),
                  if (projectedDay) 'Projected',
                ].join(' · '),
                entries: entries,
              ),
            );
          },
          rangeTip: (first, last) {
            final change = last.pct - first.pct;
            final delta = NumberFormat('0.##').format(change.abs());
            final magnitude = change.abs() < .01 ? '<0.01' : delta;
            final title = change.abs() < 1e-9
                ? 'No change'
                : '${change > 0 ? '+' : '−'}$magnitude%';
            final format = first.day.year == last.day.year
                ? dayFormat
                : DateFormat('d MMM yyyy');
            final scale = GlassTip.scaleOf(context);
            final text = GlassTip.textStyle(context);
            return SizedBox(
              width: 168 * scale,
              height: 72 * scale,
              child: LiquidPane(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            title,
                            style: text.copyWith(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: change.abs() < 1e-9
                                  ? scheme.onSurfaceVariant
                                  : change > 0
                                  ? colors.onSuccessContainer
                                  : colors.onDangerContainer,
                            ),
                          ),
                          Text(
                            '${format.format(first.day)} – '
                            '${format.format(last.day)}',
                            style: text,
                          ),
                          Text(
                            '${percent.format(first.pct)}% → '
                            '${percent.format(last.pct)}%',
                            style: text,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _AttendanceLinePainter extends CustomPainter {
  _AttendanceLinePainter({
    required this.geometry,
    required this.scenarioReveal,
    required this.historyReveal,
    required this.history,
    required this.projected,
    required this.forecastStart,
    required this.target,
    required this.hover,
    required this.axis,
    required this.grid,
    required this.targetColor,
    required this.surface,
    required this.shading,
    required this.actualColor,
    required this.seriesColors,
    required this.highlight,
  }) : super(repaint: Listenable.merge([scenarioReveal, historyReveal]));

  final Animation<double>? scenarioReveal;
  final Animation<double>? historyReveal;

  final AttendanceChartGeometry geometry;
  final List<ProjPoint> history;
  final List<ProjLine> projected;
  final DateTime? forecastStart;
  final double? target;
  final DateTime? hover;
  final TextStyle axis;
  final Color grid;
  final Color targetColor;
  final Color surface;
  final Color shading;
  final Color actualColor;
  final List<Color> seriesColors;
  final AttendanceRangeHighlight highlight;

  TextPainter _label(String text, {Color? color}) => TextPainter(
    text: TextSpan(
      text: text,
      style: axis.copyWith(color: color),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  void _line(
    Canvas canvas,
    Path path,
    Color color, {
    bool dashed = false,
    double progress = 1,
  }) {
    if (progress <= 0) return;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    if (!dashed && progress == 1) {
      canvas.drawPath(path, paint);
      return;
    }
    for (final metric in path.computeMetrics()) {
      final visibleLength = progress * metric.length;
      if (!dashed) {
        canvas.drawPath(metric.extractPath(0, visibleLength), paint);
        continue;
      }
      for (var distance = 0.0; distance < visibleLength; distance += 9) {
        canvas.drawPath(
          metric.extractPath(distance, math.min(distance + 5, visibleLength)),
          paint,
        );
      }
    }
  }

  void _dot(Canvas canvas, ProjPoint point, Color color) {
    final offset = geometry.point(point);
    canvas.drawCircle(offset, 5, Paint()..color = surface);
    canvas.drawCircle(offset, 3, Paint()..color = color);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final g = geometry;
    final plot = g.plot;
    final start = forecastStart;
    final dividerX = start == null ? null : g.x(start);
    if (dividerX != null) {
      canvas.drawRect(
        Rect.fromLTRB(dividerX, plot.top, plot.right, plot.bottom),
        Paint()..color = shading,
      );
    }
    final rule = Paint()..color = grid;
    final step = projected.isEmpty
        ? (g.lo == 0 ? 25.0 : 30.0)
        : (g.hi - g.lo > 30 ? 10.0 : 5.0);
    final firstTick = projected.isEmpty ? g.lo : (g.lo / step).ceil() * step;
    for (var tick = firstTick; tick <= g.hi; tick += step) {
      final y = g.y(tick);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), rule);
      final label = _label('${tick.round()}%');
      label.paint(
        canvas,
        Offset(plot.left - 5 - label.width, y - label.height / 2),
      );
    }
    final date = DateFormat('d MMM');
    final startLabel = _label(date.format(g.start));
    startLabel.paint(canvas, Offset(plot.left, plot.bottom + 7));
    if (g.end != g.start) {
      final endLabel = _label(date.format(g.end));
      if (plot.width > startLabel.width + endLabel.width + 8) {
        final right = plot.right - endLabel.width;
        var previous = plot.left + startLabel.width;
        final monthFormat = DateFormat('MMM');
        for (
          var month = DateTime(g.start.year, g.start.month + 1);
          month.isBefore(g.end);
          month = DateTime(month.year, month.month + 1)
        ) {
          final label = _label(monthFormat.format(month));
          final left = g.x(month) - label.width / 2;
          if (left < previous + 8 || left + label.width + 8 > right) continue;
          label.paint(canvas, Offset(left, plot.bottom + 7));
          previous = left + label.width;
        }
        endLabel.paint(canvas, Offset(right, plot.bottom + 7));
      }
    }
    highlight.paintFill(canvas);
    if (target case final value? when value >= g.lo && value <= g.hi) {
      final y = g.y(value);
      final dash = Paint()..color = targetColor;
      for (var x = plot.left; x < plot.right; x += 7) {
        canvas.drawLine(
          Offset(x, y),
          Offset(math.min(x + 3, plot.right), y),
          dash,
        );
      }
      if (projected.isNotEmpty && plot.width > 108) {
        final label = _label(
          'Target ${NumberFormat('0.#').format(value)}%',
          color: targetColor,
        );
        final top = math.min(y + 4, plot.bottom - label.height - 2);
        final rect = Rect.fromLTWH(
          plot.left + 5,
          top,
          label.width + 8,
          label.height + 2,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(4)),
          Paint()..color = surface,
        );
        label.paint(canvas, Offset(rect.left + 4, rect.top + 1));
      }
    }
    if (dividerX != null) {
      canvas.drawLine(
        Offset(dividerX, plot.top - 4),
        Offset(dividerX, plot.bottom),
        Paint()..color = axis.color!.withValues(alpha: .55),
      );
      final label = _label('Last record');
      final x = math.min(dividerX + 6, plot.right - label.width);
      label.paint(canvas, Offset(x, plot.top - label.height - 2));
    }
    final historyProgress = historyReveal?.value ?? 1;
    _line(canvas, g.line(history), actualColor, progress: historyProgress);
    if (forecastStart != null) {
      final scenarioProgress = scenarioReveal?.value ?? 1;
      for (final (index, line) in projected.indexed) {
        _line(
          canvas,
          g.line(line.points),
          seriesColors[index],
          dashed: true,
          progress: scenarioProgress,
        );
      }
    }
    highlight.paintStroke(canvas);
    if (historyProgress == 1) {
      _dot(
        canvas,
        ProjPoint(start ?? history.last.day, history.last.pct),
        actualColor,
      );
    }
    if (hover case final day?) {
      final x = g.x(day);
      canvas.drawLine(
        Offset(x, plot.top),
        Offset(x, plot.bottom),
        Paint()..color = axis.color!,
      );
      for (final point in history.where((point) => point.day == day)) {
        _dot(canvas, point, actualColor);
      }
      for (final (index, line) in projected.indexed) {
        for (final point
            in line.points.skip(1).where((point) => point.day == day)) {
          _dot(canvas, point, seriesColors[index]);
        }
      }
    }
    highlight.paintMarkers(canvas);
  }

  @override
  bool shouldRepaint(_AttendanceLinePainter old) =>
      old.geometry.plot != geometry.plot ||
      old.geometry.start != geometry.start ||
      old.geometry.end != geometry.end ||
      old.history != history ||
      old.historyReveal != historyReveal ||
      old.scenarioReveal != scenarioReveal ||
      old.projected != projected ||
      old.target != target ||
      old.forecastStart != forecastStart ||
      old.hover != hover ||
      old.axis != axis ||
      old.surface != surface ||
      old.seriesColors != seriesColors ||
      old.highlight.interval != highlight.interval;
}
