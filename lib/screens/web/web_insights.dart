import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:intl/intl.dart';

import '../../services/web_report_store.dart';
import 'web_history_chart.dart';
import 'web_projection.dart' show WebToneIcon, termEndFor;
import 'web_ui.dart';

// ── Shared ──────────────────────────────────────────────────────────────────

/// One day's counted lectures.
class _Day {
  final DateTime day;
  int attended = 0;
  int total = 0;
  final List<String> missed = [];
  _Day(this.day);

  double get rate => total == 0 ? 0 : attended / total;
}

Map<DateTime, _Day> _daysOf(WebReport r) {
  final out = <DateTime, _Day>{};
  for (final l in r.lectures) {
    final d = l.day;
    if (d == null) continue;
    final day = out[d] ??= _Day(d);
    if (l.status == 'P') {
      day.attended++;
      day.total++;
    } else if (l.status == 'A') {
      day.total++;
      day.missed.add(r.subjectName(l.subjectId));
    }
  }
  return out;
}

/// The last day anything is marked, simulated days included — where "so far"
/// ends, matching the projection.
DateTime? _lastMarked(WebReport r) => r.lastMarkedDay;

const _weekdayLong = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// A sentence made of plain and bold runs.
typedef Phrase = List<(String, bool)>;

Widget _phraseText(Phrase phrase, TextStyle style) => Text.rich(
  TextSpan(
    children: [
      for (final (t, bold) in phrase)
        TextSpan(
          text: t,
          style: bold ? const TextStyle(fontWeight: FontWeight.w600) : null,
        ),
    ],
  ),
  style: style,
);

/// Icon + sentence, the takeaway line each chart opens with.
class _Takeaway extends StatelessWidget {
  final WebTone tone;
  final Phrase phrase;
  const _Takeaway({required this.tone, required this.phrase});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WebToneIcon(tone: tone),
        const SizedBox(width: 10),
        Expanded(child: _phraseText(phrase, sans(14, p.ink, height: 1.5))),
      ],
    );
  }
}

/// The hover card shared by the attendance grid and subject trends.
class _Tip extends StatelessWidget {
  final String title;
  final List<(String, String)> rows;
  final List<String>? missed;
  final VoidCallback? onDismiss;
  const _Tip({
    required this.title,
    required this.rows,
    this.missed,
    this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final hasMissed = missed != null && missed!.isNotEmpty;
    final card = Container(
      constraints: BoxConstraints(
        minWidth: 190,
        maxWidth: hasMissed ? 380 : 190,
      ),
      child: GlassTooltipSurface(
        child: IntrinsicWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: sans(11.5, p.muted)),
              for (final (k, v) in rows)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          k,
                          style: sans(12, p.muted),
                        ),
                      ),
                      if (v.isNotEmpty) ...[
                        const SizedBox(width: 16),
                        Text(
                          v,
                          textAlign: TextAlign.right,
                          style: sans(
                            12.5,
                            p.ink,
                            weight: FontWeight.w600,
                            tabular: true,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              if (hasMissed) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Missed',
                    style: sans(12, p.muted),
                  ),
                ),
                const SizedBox(height: 3),
                for (int i = 0; i < missed!.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(top: 1.5),
                    child: Text(
                      i < missed!.length - 1 ? '${missed![i]},' : missed![i],
                      style: sans(12.5, p.ink, weight: FontWeight.w600),
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
    if (onDismiss != null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onDismiss,
        child: card,
      );
    }
    return card;
  }
}

TextPainter _label(String s, Color c) => TextPainter(
  text: TextSpan(
    text: s,
    style: TextStyle(
      fontSize: 11,
      color: c,
      fontFamily: kSans,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
  ),
  textDirection: ui.TextDirection.ltr,
)..layout();

// ── What stands out ─────────────────────────────────────────────────────────

class Standout {
  final WebTone tone;
  final Phrase phrase;
  const Standout(this.tone, this.phrase);

  String get text => phrase.map((e) => e.$1).join();
}

/// Up to three plain-language findings: the subject most in trouble, the
/// weakest weekday, and the subject with the most room to coast.
List<Standout> standoutsFor(WebReport r, double overallTarget) {
  final out = <Standout>[];
  final stats = r.stats;

  // 1. Furthest below target.
  if (r.isJunior) {
    var a = 0, t = 0;
    for (final s in stats.values) {
      a += s['attended'] ?? 0;
      t += s['total'] ?? 0;
    }
    final m = marginLectures(a, t, overallTarget);
    if (t > 0 && m != null && m < 0) {
      out.add(
        Standout(WebTone.bad, [
          ('You are at ${formatPercent(percentOf(a, t))}. Attend the next ', false),
          ('${-m}', true),
          (' lectures to get back to ${formatPercent(overallTarget)}.', false),
        ]),
      );
    }
  } else {
    (String, double, int, double)? worst;
    for (final s in r.subjects) {
      final st = stats[s.id];
      if (st == null || st['total']! == 0) continue;
      final m = marginLectures(st['attended']!, st['total']!, s.requiredPercent);
      if (m == null || m >= 0) continue;
      if (worst == null || -m > worst.$3) {
        worst = (
          s.name,
          percentOf(st['attended']!, st['total']!),
          -m,
          s.requiredPercent,
        );
      }
    }
    if (worst != null) {
      out.add(
        Standout(WebTone.bad, [
          (worst.$1, true),
          (' is at ${formatPercent(worst.$2)}. Attend the next ', false),
          ('${worst.$3}', true),
          (' lectures to get back to ${formatPercent(worst.$4)}.', false),
        ]),
      );
    }
  }

  // 2. Weakest weekday, once a few weekdays have enough lectures to compare.
  final byWeekday = r.weekdayCounts;
  final rated = [
    for (final e in byWeekday.entries)
      if (e.value.$2 >= 3) (e.key, e.value.$1 / e.value.$2),
  ];
  if (rated.length >= 2) {
    // Ties go to the earlier weekday, so the sentence never flickers.
    rated.sort((x, y) => x.$1.compareTo(y.$1));
    var low = rated.first, high = rated.first;
    for (final e in rated) {
      if (e.$2 < low.$2) low = e;
      if (e.$2 > high.$2) high = e;
    }
    if (high.$2 - low.$2 >= 0.02) {
      out.add(
        Standout(WebTone.warn, [
          ('${_weekdayLong[low.$1 - 1]}s', true),
          (' are your weakest day at ${(low.$2 * 100).round()}%. Your best is '
              '${_weekdayLong[high.$1 - 1]}.', false),
        ]),
      );
    }
  }

  // 3. Most room to coast: skip every lecture of one subject from now on —
  // which lasts longest before it drops below target?
  final from = _lastMarked(r);
  if (!r.isJunior && from != null) {
    final (end, _) = termEndFor(r);
    final future = end.isAfter(from)
        ? r.expectedBetween(from, end)
        : const <WebLecture>[];
    // expectedBetween already emits dates in chronological order.
    final bySubject = <int, List<WebLecture>>{};
    for (final slot in future) {
      (bySubject[slot.subjectId] ??= []).add(slot);
    }
    (String, DateTime?, double)? best;
    for (final s in r.subjects) {
      final st = stats[s.id];
      if (st == null || st['total']! == 0) continue;
      final m = marginLectures(st['attended']!, st['total']!, s.requiredPercent);
      if (s.requiredPercent <= 0 || m == null || m < 1) continue;
      final mine = bySubject[s.id] ?? const <WebLecture>[];
      // The first lecture whose miss would drop it below target; null means
      // it can coast to the end of term.
      final until = m >= mine.length ? null : mine[m].day;
      final beats = best == null ||
          (best.$2 != null && (until == null || until.isAfter(best.$2!)));
      if (beats) best = (s.name, until, s.requiredPercent);
    }
    if (best != null) {
      out.add(
        Standout(WebTone.good, [
          ('You could skip ', false),
          (best.$1, true),
          (' entirely until '
              '${best.$2 == null ? 'the end of term' : DateFormat('d MMM').format(best.$2!)}'
              ' and stay on ${formatPercent(best.$3)}.', false),
        ]),
      );
    }
  }
  return out;
}

class WebStandouts extends StatelessWidget {
  final List<Standout> items;
  const WebStandouts({super.key, required this.items});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final cols = c.maxWidth >= 860
            ? math.min(3, items.length)
            : (c.maxWidth >= 560 ? math.min(2, items.length) : 1);
        Widget card(Standout s) => GlassSurface(
          radius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 18, 14),
            child: _Takeaway(tone: s.tone, phrase: s.phrase),
          ),
        );
        final rows = <List<Standout>>[
          for (var i = 0; i < items.length; i += cols)
            items.sublist(i, math.min(i + cols, items.length)),
        ];
        return Column(
          children: [
            for (final (ri, row) in rows.indexed) ...[
              if (ri > 0) const SizedBox(height: 12),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < cols; i++) ...[
                      if (i > 0) const SizedBox(width: 12),
                      Expanded(
                        child: i < row.length
                            ? card(row[i])
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

// ── Term at a glance ────────────────────────────────────────────────────────

const _rampLight = [
  Color(0xFFDCE8F8),
  Color(0xFFB7D3F6),
  Color(0xFF6DA7EC),
  Color(0xFF2A78D6),
  Color(0xFF1C5CAB),
  Color(0xFF0D366B),
];
const _rampDark = [
  Color(0xFF162232),
  Color(0xFF183B63),
  Color(0xFF1B5596),
  Color(0xFF226FC8),
  Color(0xFF2E80E5),
  Color(0xFF3B8EF5),
];

/// One-hue sequential ramp: 0 is "attended nothing", 1 is "attended all".
Color _ramp(WebPalette p, double v) {
  final x = v.clamp(0.0, 1.0) * (_rampLight.length - 1);
  final i = math.min(_rampLight.length - 2, x.floor());
  return Color.lerp(
    p.blend(_rampLight[i], _rampDark[i]),
    p.blend(_rampLight[i + 1], _rampDark[i + 1]),
    x - i,
  )!;
}

/// Every class day of term as one square, Mon–Sat rows, a column per week.
class WebTermHeatmap extends StatefulWidget {
  final WebReport report;
  final bool compact;
  const WebTermHeatmap({super.key, required this.report, this.compact = false});

  @override
  State<WebTermHeatmap> createState() => _WebTermHeatmapState();
}

typedef _HeatmapData = ({
  Map<DateTime, _Day> days,
  Map<DateTime, bool> upcoming,
  DateTime start,
  DateTime last,
  DateTime end,
  int weeks,
  int rows,
  List<(String, bool)> phrase,
});

class _WebTermHeatmapState extends State<WebTermHeatmap> {
  final _gridScrollController = ScrollController();
  DateTime? _hover;
  DateTime? _selectedDay;
  final _dayDetailsKey = GlobalKey();
  Timer? _dismissTimer;
  late _HeatmapData? _data = _prepareData(widget.report);

  @override
  void didUpdateWidget(WebTermHeatmap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.report != widget.report) {
      _data = _prepareData(widget.report);
    }
  }

  @override
  void dispose() {
    _dismissTimer?.cancel();
    _gridScrollController.dispose();
    super.dispose();
  }

  void _scheduleDismiss() {
    _dismissTimer?.cancel();
    _dismissTimer = Timer(const Duration(milliseconds: 2800), () {
      if (mounted && _hover != null) {
        setState(() => _hover = null);
      }
    });
  }

  void _cancelDismiss() {
    _dismissTimer?.cancel();
  }

  void _clearHover() {
    _dismissTimer?.cancel();
    if (_hover != null) setState(() => _hover = null);
  }

  void _selectDay(DateTime? day) {
    final next = day == _selectedDay ? null : day;
    if (next == _selectedDay) return;
    setState(() => _selectedDay = next);
    if (next == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _selectedDay != next) return;
      final details = _dayDetailsKey.currentContext;
      final box = details?.findRenderObject();
      if (details == null || box is! RenderBox || !box.hasSize) return;
      final RenderObject? viewport = RenderAbstractViewport.maybeOf(box);
      if (viewport is! RenderBox) return;
      final bottom = box.localToGlobal(
        Offset(0, box.size.height),
        ancestor: viewport,
      ).dy;
      if (bottom > viewport.size.height) {
        Scrollable.ensureVisible(
          details,
          alignment: 0.8,
          duration: MediaQuery.disableAnimationsOf(details)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    });
  }

  static _HeatmapData? _prepareData(WebReport r) {
    final days = _daysOf(r);
    if (days.isEmpty) return null;
    final first = days.keys.reduce((a, b) => a.isBefore(b) ? a : b);
    final start = first.subtract(Duration(days: first.weekday - 1));
    final last = _lastMarked(r)!;
    final (end, _) = termEndFor(r);
    final upcoming = {
      for (final l
          in end.isAfter(last)
              ? r.expectedBetween(last, end)
              : const <WebLecture>[])
        l.day!: true,
    };
    final weeks = end.difference(start).inDays ~/ 7 + 1;
    final hasSaturday = days.keys.followedBy(upcoming.keys).any(
      (day) => day.weekday == DateTime.saturday,
    );
    final rows = hasSaturday ? 6 : 5;

    // Takeaway.
    final counted = days.values.where((d) => d.total > 0).toList()
      ..sort((a, b) => a.day.compareTo(b.day));
    final full = counted.where((d) => d.attended == d.total).length;
    final zero = counted.where((d) => d.attended == 0).length;
    var run = 0, bestRun = 0;
    DateTime? bestEnd;
    for (final d in counted) {
      run = d.attended == 0 ? run + 1 : 0;
      if (run > bestRun) {
        bestRun = run;
        bestEnd = d.day;
      }
    }
    final phrase = <(String, bool)>[
      ('You attended every lecture on ', false),
      ('$full of ${counted.length}', true),
      (' class days.', false),
      if (zero > 0) ...[
        (' You missed whole days ', false),
        ('$zero time${zero == 1 ? '' : 's'}', true),
        (
          bestRun > 1
              ? ', at most $bestRun in a row (ending '
                    '${DateFormat('d MMM').format(bestEnd!)}).'
              : '.',
          false,
        ),
      ],
    ];
    return (days: days, upcoming: upcoming, start: start, last: last,
        end: end, weeks: weeks, rows: rows, phrase: phrase);
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (data == null) return const SizedBox.shrink();
    final (:days, :upcoming, :start, :last, :end, :weeks, :rows, :phrase) = data;
    final p = WebPalette.of(context);
    final narrow = webNarrow(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!widget.compact) ...[
          _Takeaway(tone: WebTone.neutral, phrase: phrase),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 18,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('0%', style: sans(12.5, p.muted)),
                const SizedBox(width: 6),
                Container(
                  width: 72,
                  height: 10,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(3),
                    gradient: LinearGradient(
                      colors: [
                        for (var i = 0; i < _rampLight.length; i++)
                          p.blend(_rampLight[i], _rampDark[i]),
                      ],
                    ),
                    border: Border.all(
                      color: p.blend(const Color(0xFFC2D6F0), const Color(0xFF26384F)),
                      width: 1,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(child: Text('100% attended', style: sans(12.5, p.muted))),
              ],
            ),
            _Swatch(
              fill: p.rule,
              outline: p.ruleStrong.withValues(alpha: 0.6),
              label: 'Nothing counted',
            ),
            _Swatch(outline: p.ruleStrong, label: 'Upcoming'),
          ],
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, c) {
            final geometry = _HeatmapGeometry.fit(
              width: c.maxWidth,
              weeks: weeks,
              rows: rows,
            );
            final size = geometry.size;
            final scrollable = size.width - c.maxWidth > 0.5;
            DateTime? dayAt(Offset o) {
              final slot = geometry.slotAt(o);
              if (slot == null) return null;
              final (col, row) = slot;
              final day = DateTime(
                start.year,
                start.month,
                start.day + col * 7 + row,
              );
              return day.isAfter(end) ? null : day;
            }

            final h = narrow ? _selectedDay : _hover;
            Positioned? tip;
            Widget? details;
            Rect? anchor;
            if (h != null) {
              final col =
                  DateTime.utc(h.year, h.month, h.day)
                      .difference(
                        DateTime.utc(start.year, start.month, start.day),
                      )
                      .inDays ~/
                  7;
              anchor = geometry.rectFor(col, h.weekday - 1);

              final d = days[h];
              final title = DateFormat('EEEE d MMM').format(h);
              final status = switch (d) {
                _Day(:final attended, :final total) when total > 0 => (
                  'Attended',
                  '$attended of $total',
                ),
                _Day() => ('Nothing counted (cancelled or not updated)', ''),
                null when upcoming[h] == true => ('Upcoming', ''),
                _ => ('No lectures', ''),
              };
              if (narrow) {
                details = _HeatmapDayDetails(
                  key: _dayDetailsKey,
                  title: title,
                  status: status,
                  missed: d?.missed ?? const [],
                  onDismiss: () => _selectDay(null),
                );
              } else {
                tip = Positioned.fill(
                  child: CustomSingleChildLayout(
                    delegate: _HeatmapTipLayout(anchor),
                    child: _Tip(
                      title: title,
                      rows: [status],
                      missed: d?.missed,
                      onDismiss: _clearHover,
                    ),
                  ),
                );
              }
            }

            final grid = SizedBox(
              height: size.height,
              child: MouseRegion(
                onHover: narrow
                    ? null
                    : (e) {
                        _cancelDismiss();
                        final d = dayAt(e.localPosition);
                        if (d != _hover) setState(() => _hover = d);
                      },
                onExit: narrow ? null : (_) => _clearHover(),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (e) {
                    final d = dayAt(e.localPosition);
                    if (narrow) {
                      _selectDay(d);
                    } else if (d == null) {
                      _clearHover();
                    } else {
                      _cancelDismiss();
                      setState(() => _hover = d);
                      _scheduleDismiss();
                    }
                  },
                  onHorizontalDragUpdate: narrow || scrollable
                      ? null
                      : (e) {
                          _cancelDismiss();
                          final d = dayAt(e.localPosition);
                          if (d != null && d != _hover) {
                            setState(() => _hover = d);
                          }
                        },
                  onHorizontalDragEnd: narrow || scrollable
                      ? null
                      : (_) => _scheduleDismiss(),
                  onHorizontalDragCancel: narrow || scrollable
                      ? null
                      : _scheduleDismiss,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // Pointer movement changes only the outline and tooltip.
                      RepaintBoundary(
                        child: CustomPaint(
                          key: const ValueKey('term-attendance-grid'),
                          size: size,
                          painter: _HeatmapPainter(
                            start: start,
                            geometry: geometry,
                            days: days,
                            upcoming: upcoming,
                            last: last,
                            end: end,
                            palette: p,
                          ),
                        ),
                      ),
                      if (anchor != null && h != last)
                        Positioned.fromRect(
                          rect: anchor,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                border: Border.all(color: p.ink, width: 1.5),
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ),
                        ),
                      if (!narrow)
                        Positioned.fill(child: GlassTooltipLayer(tip: tip)),
                    ],
                  ),
                ),
              ),
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (scrollable)
                  RawScrollbar(
                    controller: _gridScrollController,
                    thumbVisibility: true,
                    scrollbarOrientation: ScrollbarOrientation.bottom,
                    // The shell's padding accounts for its floating bars.
                    // This scrollbar is positioned inside its own grid.
                    padding: EdgeInsets.zero,
                    thumbColor: p.faint,
                    thickness: 6,
                    radius: const Radius.circular(3),
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(
                        context,
                      ).copyWith(scrollbars: false),
                      child: SingleChildScrollView(
                        controller: _gridScrollController,
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.only(bottom: 14),
                        child: SizedBox(width: size.width, child: grid),
                      ),
                    ),
                  )
                else
                  Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(width: size.width, child: grid),
                  ),
                if (details != null) ...[const SizedBox(height: 10), details],
              ],
            );
          },
        ),
      ],
    );
  }
}

class _HeatmapDayDetails extends StatelessWidget {
  const _HeatmapDayDetails({
    super.key,
    required this.title,
    required this.status,
    required this.missed,
    required this.onDismiss,
  });

  final String title;
  final (String, String) status;
  final List<String> missed;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final (label, count) = status;
    final missedCounts = <String, int>{};
    for (final subject in missed) {
      missedCounts.update(subject, (count) => count + 1, ifAbsent: () => 1);
    }
    return GlassTooltipSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: sans(13, p.ink, weight: FontWeight.w600),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        count.isEmpty ? label : '$label $count lectures',
                        style: sans(12, p.muted, height: 1.4),
                      ),
                    ],
                  ),
                ),
              ),
              AppTooltipIconButton(
                tooltip: 'Close day details',
                glass: true,
                onPressed: onDismiss,
                icon: Icon(Icons.close_rounded, size: 18, color: p.muted),
              ),
            ],
          ),
          if (missedCounts.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Missed lectures',
              style: sans(12, p.bad, weight: FontWeight.w600),
            ),
            for (final entry in missedCounts.entries)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        entry.key,
                        style: sans(12, p.ink, height: 1.45),
                      ),
                    ),
                    if (entry.value > 1) ...[
                      const SizedBox(width: 10),
                      Text(
                        '×${entry.value}',
                        semanticsLabel: '${entry.value} lectures',
                        style: sans(
                          12,
                          p.muted,
                          height: 1.45,
                          tabular: true,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _HeatmapTipLayout extends SingleChildLayoutDelegate {
  const _HeatmapTipLayout(this.anchor);

  final Rect anchor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: math.min(constraints.maxWidth, 250.0));

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const gap = 8.0;
    final right = anchor.right + gap;
    final left = anchor.left - gap - childSize.width;
    final maxX = math.max(0.0, size.width - childSize.width);
    final maxY = math.max(0.0, size.height - childSize.height);
    final centeredY = anchor.center.dy - childSize.height / 2;
    if (right <= maxX || left >= 0) {
      return Offset(
        right <= maxX ? right : left,
        maxY == 0 ? centeredY : centeredY.clamp(0.0, maxY),
      );
    }
    final below = anchor.bottom + gap;
    final above = anchor.top - gap - childSize.height;
    final top = below <= maxY ||
            (above < 0 && size.height - anchor.bottom > anchor.top)
        ? below
        : above;
    return Offset(
      (anchor.center.dx - childSize.width / 2).clamp(0.0, maxX),
      maxY == 0 ? top : top.clamp(0.0, maxY),
    );
  }

  @override
  bool shouldRelayout(_HeatmapTipLayout oldDelegate) =>
      oldDelegate.anchor != anchor;
}

class _Swatch extends StatelessWidget {
  final Color? fill;
  final Color? outline;
  final String label;
  const _Swatch({this.fill, this.outline, required this.label});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: fill,
            border: outline == null ? null : Border.all(color: outline!),
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 6),
        Text(label, style: sans(12.5, p.muted)),
      ],
    );
  }
}

class _HeatmapGeometry {
  const _HeatmapGeometry(this.weeks, this.rows, this.side);

  factory _HeatmapGeometry.fit({
    required double width,
    required int weeks,
    required int rows,
  }) {
    final fittedSide = (width - left - (weeks - 1) * gap) / weeks;
    final side = fittedSide.clamp(22.0, 60.0).floorToDouble();
    return _HeatmapGeometry(weeks, rows, side);
  }

  static const gap = 3.0;
  static const left = 32.0;
  static const top = 18.0;

  final int weeks;
  final int rows;
  final double side;

  double get _pitch => side + gap;

  Size get size => Size(
    left + weeks * _pitch - gap,
    top + rows * _pitch - gap,
  );

  Rect rectFor(int column, int row) => Rect.fromLTWH(
    left + column * _pitch,
    top + row * _pitch,
    side,
    side,
  );

  (int, int)? slotAt(Offset position) {
    final column = ((position.dx - left) / _pitch).floor();
    final row = ((position.dy - top) / _pitch).floor();
    if (column < 0 || column >= weeks || row < 0 || row >= rows) return null;
    return rectFor(column, row).contains(position) ? (column, row) : null;
  }
}

class _HeatmapPainter extends CustomPainter {
  final DateTime start;
  final _HeatmapGeometry geometry;
  final Map<DateTime, _Day> days;
  final Map<DateTime, bool> upcoming;
  final DateTime last;
  final DateTime end;
  final WebPalette palette;

  _HeatmapPainter({
    required this.start,
    required this.geometry,
    required this.days,
    required this.upcoming,
    required this.last,
    required this.end,
    required this.palette,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final p = palette;

    for (final (row, name) in [
      (0, 'Mon'),
      (2, 'Wed'),
      (4, 'Fri'),
      if (geometry.rows == 6) (5, 'Sat'),
    ]) {
      final tp = _label(name, p.faint);
      tp.paint(canvas, Offset(0, geometry.rectFor(0, row).center.dy - tp.height / 2));
      tp.dispose();
    }

    var lastMonth = -1;
    for (var col = 0; col < geometry.weeks; col++) {
      final monday = DateTime(start.year, start.month, start.day + col * 7);
      // Label a month over the first week that holds its 1st.
      final sunday = DateTime(monday.year, monday.month, monday.day + 6);
      final m = sunday.day <= 7 ? sunday.month : (col == 0 ? monday.month : -1);
      if (m != -1 && m != lastMonth) {
        final tp = _label(DateFormat('MMM').format(DateTime(2000, m)), p.faint);
        tp.paint(canvas, Offset(geometry.rectFor(col, 0).left, 0));
        tp.dispose();
        lastMonth = m;
      }
      for (var row = 0; row < geometry.rows; row++) {
        final day = DateTime(monday.year, monday.month, monday.day + row);
        if (day.isAfter(end)) continue;
        final rect = RRect.fromRectAndRadius(
          geometry.rectFor(col, row),
          const Radius.circular(3),
        );
        final d = days[day];
        if (d != null) {
          if (d.total > 0 && d.attended == 0) {
            final zeroFill = p.blend(_rampLight.first, _rampDark.first);
            final zeroBorder = p.blend(const Color(0xFFC2D6F0), const Color(0xFF26384F));
            canvas.drawRRect(
              rect,
              Paint()..color = zeroFill,
            );
            canvas.drawRRect(
              rect.deflate(0.5),
              Paint()
                ..color = zeroBorder
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1,
            );
          } else if (d.total == 0) {
            canvas.drawRRect(
              rect,
              Paint()..color = p.rule,
            );
            canvas.drawRRect(
              rect.deflate(0.5),
              Paint()
                ..color = p.ruleStrong.withValues(alpha: 0.6)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1,
            );
          } else {
            canvas.drawRRect(
              rect,
              Paint()..color = _ramp(p, d.rate),
            );
          }
        } else if (upcoming[day] == true) {
          canvas.drawRRect(
            rect.deflate(0.5),
            Paint()
              ..color = p.ruleStrong
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1,
          );
        }
        if (day == last) {
          canvas.drawRRect(
            rect.deflate(0.75),
            Paint()
              ..color = p.ink
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_HeatmapPainter old) =>
      old.start != start ||
      old.last != last ||
      old.upcoming != upcoming ||
      old.geometry.side != geometry.side ||
      old.geometry.weeks != geometry.weeks ||
      old.geometry.rows != geometry.rows ||
      old.days != days ||
      old.palette != palette ||
      old.end != end;
}

// ── Each subject over time ──────────────────────────────────────────────────

/// One subject's running percentage across the term, with its target — shown
/// inside the subject's row in the ledger.
class WebSubjectTrend extends StatelessWidget {
  final WebReport report;
  final int subjectId;
  final double target;
  const WebSubjectTrend({
    super.key,
    required this.report,
    required this.subjectId,
    required this.target,
  });

  @override
  Widget build(BuildContext context) {
    final mine = report.sortedLecturesBySubject[subjectId] ?? const [];
    return SubjectTimelineChart(
      name: report.subjectName(subjectId),
      points: runningAttendance(mine.map((l) => (l.day, l.status))),
      from: report.firstCountedDay,
      to: report.lastMarkedDay,
      target: target,
    );
  }
}

class SubjectTimelineChart extends StatelessWidget {
  const SubjectTimelineChart({
    super.key,
    required this.name,
    required this.points,
    required this.target,
    this.from,
    this.to,
    this.targetLabel = 'Target',
  });

  final String name;
  final List<ProjPoint> points;
  final double target;
  final DateTime? from;
  final DateTime? to;
  final String targetLabel;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    if (points.length < 2) {
      return Text(
        'The trend appears once this subject has lectures on two days.',
        style: sans(13, p.muted),
      );
    }
    final narrow = webNarrow(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          narrow
              ? 'Hold two fingers to compare dates. Lift to dismiss.'
              : 'Drag across the chart to compare dates. Click to clear.',
          style: sans(12, p.muted, height: 1.4),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: narrow ? 136 : 126,
          child: _MiniTrend(
            name: name,
            points: points,
            target: target,
            from: from ?? points.first.day,
            to: to ?? points.last.day,
            targetLabel: targetLabel,
          ),
        ),
      ],
    );
  }
}

class _MiniTrend extends StatelessWidget {
  final String name;
  final List<ProjPoint> points;
  final double target;
  final String targetLabel;
  final DateTime from;
  final DateTime to;

  const _MiniTrend({
    required this.name,
    required this.points,
    required this.target,
    required this.targetLabel,
    required this.from,
    required this.to,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final low = target < 40 || points.any((point) => point.pct < 40)
        ? 0.0
        : 40.0;
    return LayoutBuilder(
      builder: (context, bounds) {
        final w = bounds.maxWidth;
        final g = AttendanceChartGeometry(
          Rect.fromLTRB(28, 8, w - 6, bounds.maxHeight - 18),
          from,
          to,
          low,
          100,
        );
        return WebHistoryChart(
          history: points,
          geometry: g,
          chart: (hover, range) => _MiniPainter(
            points: points,
            target: target,
            geometry: g,
            palette: p,
            hover: hover,
            range: range,
          ),
          hoverTip: (day, dismiss) {
            final point = points.firstWhere((point) => point.day == day);
            final x = g.x(day);
            const tipWidth = 190.0;
            return Positioned(
              left: (x + 10 + tipWidth <= w ? x + 10 : x - 10 - tipWidth).clamp(
                0.0,
                math.max(0.0, w - tipWidth),
              ),
              top: g.plot.top,
              child: _Tip(
                title: '$name · ${DateFormat('d MMM').format(day)}',
                rows: [
                  ('Running', '${point.pct.toStringAsFixed(1)}%'),
                  (targetLabel, formatPercent(target)),
                ],
                onDismiss: dismiss,
              ),
            );
          },
        );
      },
    );
  }
}

class _MiniPainter extends CustomPainter {
  final List<ProjPoint> points;
  final double target;
  final AttendanceChartGeometry geometry;
  final WebPalette palette;
  final DateTime? hover;
  final HistoryRange? range;

  _MiniPainter({
    required this.points,
    required this.target,
    required this.geometry,
    required this.palette,
    required this.hover,
    required this.range,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final p = palette;
    final g = geometry;
    final plot = g.plot;
    final rule = Paint()
      ..color = p.rule
      ..strokeWidth = 1;
    final ticks = g.lo == 0
        ? const [0.0, 25.0, 50.0, 75.0, 100.0]
        : const [40.0, 70.0, 100.0];
    for (final value in ticks) {
      final y = g.y(value);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), rule);
      final label = _label(value.toStringAsFixed(0), p.faint);
      label.paint(
        canvas,
        Offset(plot.left - 5 - label.width, y - label.height / 2),
      );
      label.dispose();
    }

    // Month starts share the term's time axis across subjects.
    var lastRight = -double.infinity;
    for (
      var month = DateTime(g.start.year, g.start.month + 1);
      !month.isAfter(g.end);
      month = DateTime(month.year, month.month + 1)
    ) {
      final label = _label(DateFormat('MMM').format(month), p.faint);
      final left = math.min(
        g.x(month) - label.width / 2,
        size.width - label.width,
      );
      if (left <= lastRight + 8) {
        label.dispose();
        continue;
      }
      label.paint(canvas, Offset(left, plot.bottom + 5));
      lastRight = left + label.width;
      label.dispose();
    }

    final highlight = HistoryRangeHighlight(
      history: points,
      range: range,
      geometry: g,
      palette: p,
    );
    highlight.paintFill(canvas);

    // Target: short dashes, as on the main chart.
    final ty = g.y(target);
    final dash = Paint()
      ..color = p.bad
      ..strokeWidth = 1;
    for (var x = plot.left; x < plot.right; x += 7) {
      canvas.drawLine(
        Offset(x, ty),
        Offset(math.min(x + 3.5, plot.right), ty),
        dash,
      );
    }

    canvas.drawPath(
      g.line(points),
      Paint()
        ..color = p.series1
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.75
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    highlight.paintStroke(canvas);

    final hovered = hover;
    final point = hovered == null
        ? points.last
        : points.firstWhere((point) => point.day == hovered);
    final offset = g.point(point);
    if (hovered != null) {
      canvas.drawLine(
        Offset(offset.dx, plot.top),
        Offset(offset.dx, plot.bottom),
        Paint()
          ..color = p.faint
          ..strokeWidth = 1,
      );
    }
    canvas.drawCircle(offset, 5.5, Paint()..color = p.paper);
    canvas.drawCircle(offset, 3.5, Paint()..color = p.series1);
    highlight.paintMarkers(canvas);
  }

  @override
  bool shouldRepaint(_MiniPainter old) =>
      old.points != points ||
      old.hover != hover ||
      old.range != range ||
      old.target != target ||
      old.geometry.plot != geometry.plot ||
      old.geometry.start != geometry.start ||
      old.geometry.end != geometry.end ||
      old.palette != palette;
}
