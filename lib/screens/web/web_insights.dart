import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/web_report_store.dart';
import 'web_projection.dart';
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
DateTime? _lastMarked(WebReport r) {
  DateTime? last;
  for (final l in r.lectures) {
    final d = l.day;
    if (d != null && (last == null || d.isAfter(last))) last = d;
  }
  return last;
}

/// Cumulative percentage after each day that held counted lectures.
List<ProjPoint> _running(Iterable<WebLecture> lectures) {
  final byDay = <DateTime, List<WebLecture>>{};
  for (final l in lectures) {
    if ((l.status == 'P' || l.status == 'A') && l.day != null) {
      (byDay[l.day!] ??= []).add(l);
    }
  }
  final days = byDay.keys.toList()..sort();
  var a = 0, t = 0;
  return [
    for (final d in days)
      ProjPoint(d, () {
        for (final l in byDay[d]!) {
          t++;
          if (l.status == 'P') a++;
        }
        return percentOf(a, t);
      }()),
  ];
}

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
  final byWeekday = <int, (int, int)>{};
  for (final l in r.lectures) {
    if ((l.status != 'P' && l.status != 'A') || l.day == null) continue;
    final (a, t) = byWeekday[l.day!.weekday] ?? (0, 0);
    byWeekday[l.day!.weekday] = (a + (l.status == 'P' ? 1 : 0), t + 1);
  }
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
    (String, DateTime?, double)? best;
    for (final s in r.subjects) {
      final st = stats[s.id];
      if (st == null || st['total']! == 0) continue;
      final m = marginLectures(st['attended']!, st['total']!, s.requiredPercent);
      if (s.requiredPercent <= 0 || m == null || m < 1) continue;
      final mine = future.where((l) => l.subjectId == s.id).toList()
        ..sort((a, b) {
          final c = a.baseDate.compareTo(b.baseDate);
          return c != 0 ? c : a.minuteOfDay.compareTo(b.minuteOfDay);
        });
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
    final p = WebPalette.of(context);
    return LayoutBuilder(
      builder: (context, c) {
        final cols = c.maxWidth >= 860
            ? math.min(3, items.length)
            : (c.maxWidth >= 560 ? math.min(2, items.length) : 1);
        Widget card(Standout s) => Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
          decoration: BoxDecoration(
            color: p.raised,
            border: Border.all(color: p.rule),
            borderRadius: BorderRadius.circular(8),
          ),
          child: _Takeaway(tone: s.tone, phrase: s.phrase),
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
  final s = p.dark ? _rampDark : _rampLight;
  final x = v.clamp(0.0, 1.0) * (s.length - 1);
  final i = math.min(s.length - 2, x.floor());
  return Color.lerp(s[i], s[i + 1], x - i)!;
}

/// Every class day of term as one square, Mon–Sat rows, a column per week.
class WebTermHeatmap extends StatefulWidget {
  final WebReport report;
  final bool compact;
  const WebTermHeatmap({super.key, required this.report, this.compact = false});

  @override
  State<WebTermHeatmap> createState() => _WebTermHeatmapState();
}

class _WebTermHeatmapState extends State<WebTermHeatmap> {
  DateTime? _hover;
  DateTime? _selectedDay;
  final _dayDetailsKey = GlobalKey();
  Timer? _dismissTimer;

  @override
  void dispose() {
    _dismissTimer?.cancel();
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
      final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
      final visibleBottom =
          MediaQuery.sizeOf(details).height -
          MediaQuery.paddingOf(details).bottom;
      if (bottom > visibleBottom) {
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

  static const _gap = 3.0;
  static const _left = 32.0;
  static const _top = 18.0;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = webNarrow(context);
    final r = widget.report;
    final days = _daysOf(r);
    if (days.isEmpty) return const SizedBox.shrink();
    final first = (days.keys.toList()..sort()).first;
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
                      colors: p.dark ? _rampDark : _rampLight,
                    ),
                    border: Border.all(
                      color: p.dark
                          ? const Color(0xFF26384F)
                          : const Color(0xFFC2D6F0),
                      width: 1,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text('100% attended', style: sans(12.5, p.muted)),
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
            final cell = ((c.maxWidth - _left - (weeks - 1) * _gap) / weeks)
                .floorToDouble()
                .clamp(9.0, widget.compact ? 27.0 : 40.0);
            final width = _left + weeks * (cell + _gap) - _gap;
            final height = _top + 6 * (cell + _gap);
            final scrollable = narrow && width > c.maxWidth;
            DateTime? dayAt(Offset o) {
              final col = ((o.dx - _left) / (cell + _gap)).floor();
              final row = ((o.dy - _top) / (cell + _gap)).floor();
              if (col < 0 || col >= weeks || row < 0 || row > 5) return null;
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
            if (h != null) {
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
                final col =
                    DateTime.utc(h.year, h.month, h.day)
                        .difference(
                          DateTime.utc(start.year, start.month, start.day),
                        )
                        .inDays ~/
                    7;
                final anchor = Rect.fromLTWH(
                  _left + col * (cell + _gap),
                  _top + (h.weekday - 1) * (cell + _gap),
                  cell,
                  cell,
                );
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
              height: height,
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
                  onHorizontalDragUpdate: narrow
                      ? null
                      : (e) {
                          _cancelDismiss();
                          final d = dayAt(e.localPosition);
                          if (d != null && d != _hover)
                            setState(() => _hover = d);
                        },
                  onHorizontalDragEnd: narrow
                      ? null
                      : (_) => _scheduleDismiss(),
                  onHorizontalDragCancel: narrow ? null : _scheduleDismiss,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      CustomPaint(
                        key: const ValueKey('term-attendance-grid'),
                        size: Size(width, height),
                        painter: _HeatmapPainter(
                          start: start,
                          weeks: weeks,
                          cell: cell,
                          days: days,
                          upcoming: upcoming,
                          last: last,
                          end: end,
                          palette: p,
                          hover: h,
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
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(width: width, child: grid),
                  )
                else
                  grid,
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
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: 'Missed  ',
                    style: TextStyle(color: p.bad, fontWeight: FontWeight.w600),
                  ),
                  TextSpan(
                    text: missedCounts.entries
                        .map((entry) {
                          return entry.value == 1
                              ? entry.key
                              : '${entry.key} ×${entry.value}';
                        })
                        .join('  ·  '),
                  ),
                ],
              ),
              style: sans(12, p.ink, height: 1.45),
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

class _HeatmapPainter extends CustomPainter {
  final DateTime start;
  final int weeks;
  final double cell;
  final Map<DateTime, _Day> days;
  final Map<DateTime, bool> upcoming;
  final DateTime last;
  final DateTime end;
  final WebPalette palette;
  final DateTime? hover;

  _HeatmapPainter({
    required this.start,
    required this.weeks,
    required this.cell,
    required this.days,
    required this.upcoming,
    required this.last,
    required this.end,
    required this.palette,
    required this.hover,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const gap = _WebTermHeatmapState._gap;
    const left = _WebTermHeatmapState._left;
    const top = _WebTermHeatmapState._top;
    final p = palette;

    for (final (row, name) in const [(0, 'Mon'), (2, 'Wed'), (4, 'Fri')]) {
      final tp = _label(name, p.faint);
      tp.paint(
        canvas,
        Offset(0, top + row * (cell + gap) + (cell - tp.height) / 2),
      );
    }

    var lastMonth = -1;
    for (var col = 0; col < weeks; col++) {
      final monday = DateTime(start.year, start.month, start.day + col * 7);
      // Label a month over the first week that holds its 1st.
      final sunday = DateTime(monday.year, monday.month, monday.day + 6);
      final m = sunday.day <= 7 ? sunday.month : (col == 0 ? monday.month : -1);
      if (m != -1 && m != lastMonth) {
        _label(DateFormat('MMM').format(DateTime(2000, m)), p.faint)
            .paint(canvas, Offset(left + col * (cell + gap), 0));
        lastMonth = m;
      }
      for (var row = 0; row < 6; row++) {
        final day = DateTime(monday.year, monday.month, monday.day + row);
        if (day.isAfter(end)) continue;
        final rect = RRect.fromRectAndRadius(
          Rect.fromLTWH(
            left + col * (cell + gap),
            top + row * (cell + gap),
            cell,
            cell,
          ),
          const Radius.circular(3),
        );
        final d = days[day];
        if (d != null) {
          if (d.total > 0 && d.attended == 0) {
            final zeroFill =
                p.dark ? const Color(0xFF162232) : const Color(0xFFDCE8F8);
            final zeroBorder =
                p.dark ? const Color(0xFF26384F) : const Color(0xFFC2D6F0);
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
        if (day == last || day == hover) {
          canvas.drawRRect(
            rect.inflate(1.5),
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
      old.hover != hover ||
      old.cell != cell ||
      old.days != days ||
      old.palette.dark != palette.dark ||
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
    final p = WebPalette.of(context);
    final points = _running(
      report.lectures.where((l) => l.subjectId == subjectId),
    );
    final first = _running(report.lectures).firstOrNull?.day;
    final last = _lastMarked(report);
    if (points.length < 2 || first == null || last == null) {
      return Text(
        'The trend appears once this subject has lectures on two days.',
        style: sans(13, p.muted),
      );
    }
    return SizedBox(
      height: 104,
      child: _MiniTrend(
        name: report.subjectName(subjectId),
        points: points,
        target: target,
        from: first,
        to: last,
      ),
    );
  }
}

class _MiniTrend extends StatefulWidget {
  final String name;
  final List<ProjPoint> points;
  final double target;
  final DateTime from;
  final DateTime to;
  const _MiniTrend({
    required this.name,
    required this.points,
    required this.target,
    required this.from,
    required this.to,
  });

  @override
  State<_MiniTrend> createState() => _MiniTrendState();
}

class _MiniTrendState extends State<_MiniTrend> {
  int? _hover;
  Timer? _dismissTimer;

  @override
  void dispose() {
    _dismissTimer?.cancel();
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

  static const _l = 28.0, _r = 6.0, _t = 8.0, _b = 18.0;

  double _x(DateTime d, double w) {
    final span = widget.to.difference(widget.from).inMinutes;
    if (span <= 0) return _l;
    return _l + (w - _l - _r) * d.difference(widget.from).inMinutes / span;
  }

  void _update(Offset o, double w) {
    var best = 0;
    var bestD = double.infinity;
    for (var i = 0; i < widget.points.length; i++) {
      final dx = (_x(widget.points[i].day, w) - o.dx).abs();
      if (dx < bestD) {
        bestD = dx;
        best = i;
      }
    }
    if (best != _hover) setState(() => _hover = best);
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        final h = _hover;
        return MouseRegion(
          onHover: (e) {
            _cancelDismiss();
            _update(e.localPosition, w);
          },
          onExit: (_) => _clearHover(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (e) {
              final prev = _hover;
              _update(e.localPosition, w);
              if (_hover == prev) {
                _clearHover();
              } else {
                _scheduleDismiss();
              }
            },
            onPanDown: (e) {
              _cancelDismiss();
              _update(e.localPosition, w);
            },
            onPanUpdate: (e) {
              _cancelDismiss();
              _update(e.localPosition, w);
            },
            onPanEnd: (_) => _scheduleDismiss(),
            onPanCancel: () => _scheduleDismiss(),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _MiniPainter(
                      points: widget.points,
                      target: widget.target,
                      x: (d) => _x(d, w),
                      palette: p,
                      hover: h,
                      from: widget.from,
                      to: widget.to,
                    ),
                  ),
                ),
                Positioned.fill(
                  child: GlassTooltipLayer(
                    tip: h == null ? null : Positioned(
                      left: (_x(widget.points[h].day, w) + 10 + 190 <= w
                              ? _x(widget.points[h].day, w) + 10
                              : _x(widget.points[h].day, w) - 200)
                          .clamp(0.0, math.max(0.0, w - 190)),
                      top: -6,
                      child: _Tip(
                        title:
                            '${widget.name} · ${DateFormat('d MMM').format(widget.points[h].day)}',
                        rows: [
                          (
                            'Running',
                            '${widget.points[h].pct.toStringAsFixed(1)}%',
                          ),
                          ('Target', formatPercent(widget.target)),
                        ],
                        onDismiss: _clearHover,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _MiniPainter extends CustomPainter {
  final List<ProjPoint> points;
  final double target;
  final double Function(DateTime) x;
  final WebPalette palette;
  final int? hover;
  final DateTime from;
  final DateTime to;

  _MiniPainter({
    required this.points,
    required this.target,
    required this.x,
    required this.palette,
    required this.hover,
    required this.from,
    required this.to,
  });

  static const _lo = 40.0, _hi = 100.0;

  @override
  void paint(Canvas canvas, Size size) {
    final p = palette;
    const t = _MiniTrendState._t, b = _MiniTrendState._b;
    const l = _MiniTrendState._l, r = _MiniTrendState._r;
    final ih = size.height - t - b;
    double y(double v) => t + ih * (1 - (v.clamp(_lo, _hi) - _lo) / (_hi - _lo));

    final rule = Paint()
      ..color = p.rule
      ..strokeWidth = 1;
    for (final v in const [40.0, 70.0, 100.0]) {
      canvas.drawLine(Offset(l, y(v)), Offset(size.width - r, y(v)), rule);
      final tp = _label(v.toStringAsFixed(0), p.faint);
      tp.paint(canvas, Offset(l - 5 - tp.width, y(v) - tp.height / 2));
    }
    // Month starts.
    for (var m = DateTime(from.year, from.month + 1);
        !m.isAfter(to);
        m = DateTime(m.year, m.month + 1)) {
      final tp = _label(DateFormat('MMM').format(m), p.faint);
      tp.paint(canvas, Offset(x(m) - tp.width / 2, size.height - b + 5));
    }
    // Target: short dashes, as on the main chart.
    final ty = y(target);
    final dash = Paint()
      ..color = p.bad
      ..strokeWidth = 1;
    for (var dx = l; dx < size.width - r; dx += 7) {
      canvas.drawLine(
        Offset(dx, ty),
        Offset(math.min(dx + 3.5, size.width - r), ty),
        dash,
      );
    }

    final path = Path()..moveTo(x(points.first.day), y(points.first.pct));
    for (final pt in points.skip(1)) {
      path.lineTo(x(pt.day), y(pt.pct));
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = p.series1
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.75
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );

    void dot(ProjPoint pt) {
      final o = Offset(x(pt.day), y(pt.pct));
      canvas.drawCircle(o, 5.5, Paint()..color = p.paper);
      canvas.drawCircle(o, 3.5, Paint()..color = p.series1);
    }

    final h = hover;
    if (h != null) {
      canvas.drawLine(
        Offset(x(points[h].day), t),
        Offset(x(points[h].day), size.height - b),
        Paint()
          ..color = p.faint
          ..strokeWidth = 1,
      );
      dot(points[h]);
    } else {
      dot(points.last);
    }
  }

  @override
  bool shouldRepaint(_MiniPainter old) =>
      old.points != points ||
      old.hover != hover ||
      old.target != target ||
      old.palette.dark != palette.dark;
}
