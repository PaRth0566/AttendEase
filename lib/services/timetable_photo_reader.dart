import 'dart:math' as math;

import 'timetable_learner.dart' show clockLabel;

/// Puts a weekly timetable back together from the words read off a photo or a
/// PDF of it.
///
/// Colleges lay these out differently, so nothing here depends on one form:
/// the weekdays are found first, across the top or down the side; the times
/// give the other axis; and every word in between belongs to the cell it sits
/// in. Short names ("Major I", "Elective") are looked up in the table of
/// papers most timetables carry underneath.
///
/// Reading a photo is never certain, so the student confirms the result, and
/// it is checked against what SAP has recorded (`timetable_matcher.dart`).

/// One word and its box, in the image's pixels.
class OcrWord {
  const OcrWord(this.text, this.left, this.top, this.right, this.bottom);

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;

  double get x => (left + right) / 2;
  double get y => (top + bottom) / 2;
  double get height => bottom - top;
}

/// One lecture in an uploaded timetable. A two-hour practical is two of these,
/// as SAP records it.
class ReadLecture {
  const ReadLecture({
    required this.day,
    required this.minute,
    required this.code,
    required this.title,
    required this.practical,
    this.unsure = false,
  });

  final int day;
  final int minute;

  /// What the cell says: "Major I", or the subject's own name.
  final String code;

  /// The full name from the list of papers, or [code] when there is none.
  final String title;
  final bool practical;

  /// The cell contradicts the rest of the timetable, such as a teacher who
  /// takes a different paper: probably a misprint.
  final bool unsure;

  /// The name to show, and to recognise the same lecture by on other days.
  String get label => practical && !_practicalWord.hasMatch(title)
      ? '$title (Practical)'
      : title;

  @override
  String toString() =>
      '$day ${clockLabel(minute)} $code${practical ? ' (P)' : ''} = $title'
      '${unsure ? ' ?' : ''}';
}

class ReadTimetable {
  const ReadTimetable({required this.days, required this.since});

  /// Every weekday the timetable has a column for → its lectures in order.
  final Map<int, List<ReadLecture>> days;

  /// The day before it takes effect (`yyyy-MM-dd`), or empty when it doesn't
  /// say. Lectures up to then were taught to an earlier plan.
  final String since;

  int get lectureCount => days.values.fold(0, (n, day) => n + day.length);
}

final _practicalWord = RegExp(
  r'\b(?:practicals?|prac|lab|laboratory)\b',
  caseSensitive: false,
);
final _breakWord = RegExp(
  r'\b(?:break|recess|lunch|interval)\b',
  caseSensitive: false,
);

/// The timetable in [words], or null when they don't hold one.
ReadTimetable? readTimetable(List<OcrWord> words) {
  final kept = [
    for (final w in words)
      if (w.text.trim().isNotEmpty && w.height > 0) w,
  ];
  if (kept.length < 10) return null;
  // Android reads sideways text too, but the table around it is on its side:
  // the caller has to turn the photo first.
  final long = [
    for (final w in kept)
      if (w.text.length >= 4) w,
  ];
  final upright = long.where((w) => w.right - w.left > w.height).length;
  if (upright * 2 < long.length) return null;
  // Days across the top, else days down the side.
  for (final side in [false, true]) {
    final header = _findDays(kept, side: side);
    if (header == null) continue;
    final level = side ? kept : _levelled(kept, header.words);
    final days = side ? header : _findDays(level, side: side) ?? header;
    final read = _Grid(level, days, side).read();
    if (read != null && read.lectureCount >= 3) return read;
  }
  return null;
}

// ── Finding the weekdays ──────────────────────────────────────────────────

const _days = [
  'MONDAY',
  'TUESDAY',
  'WEDNESDAY',
  'THURSDAY',
  'FRIDAY',
  'SATURDAY',
  'SUNDAY', //
];
const _shortDays = {
  'MON': 1, 'TUE': 2, 'TUES': 2, 'WED': 3, 'THU': 4, 'THUR': 4, 'THURS': 4, //
  'FRI': 5, 'SAT': 6, 'SUN': 7,
};

typedef _Header = ({Map<int, double> centers, List<OcrWord> words});

/// The weekday [raw] names, allowing for a few misread letters.
int? _weekday(String raw) {
  final text = raw
      .toUpperCase()
      .replaceAll('0', 'O')
      .replaceAll(RegExp(r'[1|!]'), 'I')
      .replaceAll('5', 'S')
      .replaceAll(RegExp('[^A-Z]'), '');
  if (_shortDays[text] case final day?) return day;
  if (text.length < 5 || text.length > 11) return null;
  final far = [for (final d in _days) editDistance(text, d)];
  final best = far.reduce(math.min);
  if (best > (text.length > 7 ? 3 : 2)) return null;
  if (far.where((d) => d == best).length > 1) return null;
  return far.indexOf(best) + 1;
}

_Header? _findDays(List<OcrWord> words, {required bool side}) {
  double along(OcrWord w) => side ? w.y : w.x;
  double across(OcrWord w) => side ? w.x : w.y;
  final found = <(int, OcrWord)>[];
  for (final w in words) {
    if (_weekday(w.text) case final day?) {
      found.add((day, w));
      continue;
    }
    // A header split in two: "SATU RDAY".
    for (final next in words) {
      if (identical(next, w) || (next.y - w.y).abs() > w.height / 2) continue;
      final gap = next.left - w.right;
      if (gap < -w.height / 2 || gap > w.height) continue;
      if (_weekday(w.text + next.text) case final day?) {
        found.add((
          day,
          OcrWord(w.text + next.text, w.left, w.top, next.right, next.bottom),
        ));
      }
    }
  }
  // The line that holds the most weekdays, in order.
  _Header? best;
  for (final (_, seed) in found) {
    final reach = side
        ? math.max(seed.right - seed.left, seed.height * 3)
        : seed.height * 2.5;
    final line = [
      for (final f in found)
        if ((across(f.$2) - across(seed)).abs() <= reach) f,
    ]..sort((a, b) => along(a.$2).compareTo(along(b.$2)));
    final centers = <int, double>{};
    final used = <OcrWord>[];
    var last = 0;
    for (final (day, w) in line) {
      if (day <= last) continue;
      centers[day] = along(w);
      used.add(w);
      last = day;
    }
    if (centers.length >= 3 && centers.length > (best?.centers.length ?? 0)) {
      best = (centers: centers, words: used);
    }
  }
  if (best == null) return null;
  // A weekday that couldn't be read sits where the even spacing says.
  final known = best.centers.entries.toList();
  final centers = {...best.centers};
  for (var i = 1; i < known.length; i++) {
    final (a, b) = (known[i - 1], known[i]);
    for (var day = a.key + 1; day < b.key; day++) {
      centers[day] =
          a.value + (b.value - a.value) * (day - a.key) / (b.key - a.key);
    }
  }
  return (
    centers: {
      for (final day in centers.keys.toList()..sort()) day: centers[day]!,
    },
    words: best.words,
  );
}

/// Straightens a photo taken at a slight angle, so rows run level.
List<OcrWord> _levelled(List<OcrWord> words, List<OcrWord> header) {
  final mx = header.fold(0.0, (s, w) => s + w.x) / header.length;
  final my = header.fold(0.0, (s, w) => s + w.y) / header.length;
  var sxy = 0.0, sxx = 0.0;
  for (final w in header) {
    sxy += (w.x - mx) * (w.y - my);
    sxx += (w.x - mx) * (w.x - mx);
  }
  final slope = sxx == 0 ? 0.0 : sxy / sxx;
  if (slope.abs() < 0.004) return words;
  return [
    for (final w in words)
      () {
        final dy = -slope * (w.x - mx);
        final dx = slope * (w.y - my);
        return OcrWord(
          w.text,
          w.left + dx,
          w.top + dy,
          w.right + dx,
          w.bottom + dy, //
        );
      }(),
  ];
}

// ── Reading the times ─────────────────────────────────────────────────────

/// A clock time in the image. [half] is `A`, `P` or null.
typedef _Mark = ({int minute, OcrWord word});

final _time = RegExp(
  r'(?<!\d)(\d{1,2})\s?(?:[.:,;]\s?(\d{2})|-(00|15|20|30|45|50))(?!\d)'
  r'|(?<!\d)(\d{3,4})(?!\d)',
);

/// What stands between a start and an end time.
final _between = RegExp(r'^\W*(?:to|[-–—])\W*$', caseSensitive: false);
final _betweenInWord = RegExp(
  r'(?<=\d)\s?(?:[-–—]|to)\s?(?=\d)',
  caseSensitive: false,
);

final _halfDay = RegExp(r'^[^A-Za-z]*([AaPp])\s?[.,]?\s?(?:[Mm]|rm|nm)');

/// Every time in [words], with morning or afternoon worked out from the
/// "a.m." beside it or else from when colleges are open.
List<_Mark> _marks(List<OcrWord> words) {
  final marks = <_Mark>[];
  for (final w in words) {
    for (final m in _time.allMatches(w.text)) {
      final digits = m.group(4);
      final hour = int.parse(
        digits?.substring(0, digits.length - 2) ?? m.group(1)!,
      );
      final minute = int.parse(
        digits?.substring(digits.length - 2) ?? m.group(2) ?? m.group(3)!,
      );
      if (hour < 1 || hour > 20 || minute > 59) continue;
      final share = (w.right - w.left) / w.text.length;
      final box = OcrWord(
        m.group(0)!,
        w.left + m.start * share,
        w.top,
        w.left + m.end * share,
        w.bottom, //
      );
      var half = _halfDay.firstMatch(w.text.substring(m.end))?.group(1);
      if (half == null && m.end >= w.text.trimRight().length) {
        final next = [
          for (final n in words)
            if (n.left >= w.right - w.height / 2 &&
                n.left - w.right < w.height * 1.5 &&
                (n.y - w.y).abs() < w.height * 0.6)
              n,
        ]..sort((a, b) => a.left.compareTo(b.left));
        // "a.m." may itself come through as "a" and "m".
        half = next.isEmpty
            ? null
            : _halfDay
                  .firstMatch(next.take(2).map((n) => n.text).join())
                  ?.group(1);
      }
      final afternoon = hour > 12
          ? false
          : hour == 12
          ? half?.toUpperCase() != 'A'
          : hour < 7
          ? half?.toUpperCase() != 'A'
          : half?.toUpperCase() == 'P' && hour < 10;
      marks.add((
        minute: (hour % 12 + (afternoon || hour > 12 ? 12 : 0)) * 60 + minute,
        word: box,
      ));
    }
  }
  return marks;
}

// ── The table itself ──────────────────────────────────────────────────────

typedef _Row = ({int start, int end, double from, double to});

class _Grid {
  _Grid(this.words, this.header, this.side)
    : lineHeight = _median([for (final w in words) w.height]);

  final List<OcrWord> words;
  final _Header header;

  /// Weekdays run down the side and times across the top.
  final bool side;
  final double lineHeight;

  double _along(OcrWord w) => side ? w.y : w.x;
  double _across(OcrWord w) => side ? w.x : w.y;

  late final Map<int, (double, double)> _columns = _columnBounds();

  Map<int, (double, double)> _columnBounds() {
    final days = header.centers.keys.toList();
    final at = header.centers.values.toList();
    final width = (at.last - at.first) / (at.length - 1);
    return {
      for (final (i, day) in days.indexed)
        day: (
          i == 0 ? at[i] - width / 2 : (at[i - 1] + at[i]) / 2,
          i == days.length - 1 ? at[i] + width / 2 : (at[i] + at[i + 1]) / 2,
        ),
    };
  }

  ReadTimetable? read() {
    final rows = _rows();
    if (rows.isEmpty) return null;
    final papers = _papers(rows.last.to);
    final usual = _usualLength(rows);

    final days = <int, List<ReadLecture>>{};
    for (final MapEntry(key: day, value: (from, to)) in _columns.entries) {
      final lectures = days[day] = [];
      for (final row in rows) {
        final cell = [
          for (final w in words)
            if (_along(w) >= from &&
                _along(w) < to &&
                _across(w) >= row.from &&
                _across(w) < row.to)
              w,
        ];
        final read = _cell(cell, papers);
        if (read == null) continue;
        final start = read.start ?? row.start;
        final length = (read.end ?? row.end) - start;
        final hours = math.max(1, (length / usual).round());
        for (var i = 0; i < hours; i++) {
          lectures.add(
            ReadLecture(
              day: day,
              minute: start + (length * i / hours).round(),
              code: read.code,
              title: papers.titles[read.code.toLowerCase()] ?? read.code,
              practical: read.practical,
              unsure: read.unsure,
            ),
          );
        }
      }
    }
    return ReadTimetable(days: days, since: _since());
  }

  /// The periods, from the times before the first weekday.
  List<_Row> _rows() {
    final edge = _columns.values.first.$1;
    final headerAt =
        header.words.fold(0.0, (s, w) => s + _across(w)) / header.words.length;
    final zone = [
      for (final w in words)
        if (_along(w) < edge &&
            // Not a time in the heading above the table.
            (side
                ? _along(w) > edge - lineHeight * 8
                : _across(w) > headerAt + lineHeight * 0.4))
          w,
    ];
    final found = _ranges(zone);
    if (found.isEmpty) return const [];
    final usual = _mostCommon([
      for (final f in found)
        if (f.start != null && f.end != null) f.end! - f.start!,
      if (!found.any((f) => f.start != null && f.end != null))
        for (var i = 1; i < found.length; i++)
          if (found[i].start != null && found[i - 1].start != null)
            found[i].start! - found[i - 1].start!,
    ]);

    // Fill in what couldn't be read from the period itself or its neighbours.
    final rows = <_Row>[];
    for (final (i, f) in found.indexed) {
      final next = i + 1 < found.length ? found[i + 1].start : null;
      final start =
          f.start ??
          (f.end != null
              ? f.end! - usual
              : rows.isEmpty
              ? null
              : rows.last.end);
      if (start == null) continue;
      final end =
          f.end ??
          (next != null && next > start && next - start <= usual * 2
              ? next
              : start + usual);
      rows.add((start: start, end: end, from: f.from, to: f.to));
    }
    if (rows.isEmpty) return const [];
    return [
      for (final (i, r) in rows.indexed)
        (
          start: r.start,
          end: r.end,
          from: i == 0
              ? (side
                    ? r.from - lineHeight * 3
                    : math.max(
                        r.from - lineHeight * 1.5,
                        headerAt + lineHeight * 0.6,
                      ))
              : (rows[i - 1].to + r.from) / 2,
          to: i == rows.length - 1
              ? r.to + lineHeight * (side ? 3 : 1.4)
              : (r.to + rows[i + 1].from) / 2,
        ),
    ];
  }

  /// Each period's times and where it stands, either time null when it
  /// couldn't be read.
  ///
  /// The "to" or dash between two times is what ties them together. Their
  /// order can't be relied on: a college may well print 10:20–11:20 and then
  /// 11:00–1:00 for a class that keeps other hours.
  List<({int? start, int? end, double from, double to})> _ranges(
    List<OcrWord> zone,
  ) {
    final items = <({int? minute, OcrWord word})>[
      for (final m in _marks(zone)) (minute: m.minute, word: m.word),
      for (final w in zone)
        if (_between.hasMatch(w.text))
          (minute: null, word: w)
        else
          for (final m in _betweenInWord.allMatches(w.text))
            // Not the dash of a misread "8-00".
            if (!_time
                .allMatches(w.text)
                .any((t) => t.start < m.start && t.end > m.end))
              () {
                final share = (w.right - w.left) / w.text.length;
                return (
                  minute: null,
                  word: OcrWord(
                    m.group(0)!,
                    w.left + m.start * share,
                    w.top, //
                    w.left + m.end * share,
                    w.bottom,
                  ),
                );
              }(),
    ];
    if (items.isEmpty) return const [];
    // Reading order within the strip of times: cell by cell, then line by line.
    items.sort((a, b) {
      final apart = side
          ? _cellGap(a.word, b.word, items)
          : a.word.y - b.word.y;
      if (apart.abs() > (side ? 0 : lineHeight * 0.6)) {
        return apart.sign.toInt();
      }
      return side
          ? a.word.y.compareTo(b.word.y)
          : a.word.left.compareTo(b.word.left);
    });

    final out = <({int? start, int? end, double from, double to})>[];
    double at(OcrWord w) => _across(w);
    final links = items.where((i) => i.minute == null).length;
    final times = items.length - links;
    if (links >= 2 && links * 4 >= times) {
      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        final after = i + 1 < items.length ? items[i + 1] : null;
        if (item.minute == null) {
          // The start before it was unreadable.
          final end = after?.minute;
          out.add((
            start: null, end: end, //
            from: at(item.word) - (side ? 0 : lineHeight * 1.4),
            to: end == null
                ? at(item.word) + (side ? 0 : lineHeight * 1.4)
                : at(after!.word),
          ));
          if (end != null) i++;
        } else if (after != null && after.minute == null) {
          final last = i + 2 < items.length ? items[i + 2] : null;
          // The time right after the "to", unless it opens the next period: it
          // has a "to" of its own, or stands too far down to belong here.
          final opensNext =
              last?.minute != null &&
              ((i + 3 < items.length &&
                      items[i + 3].minute == null &&
                      last!.minute! - item.minute! < 25) ||
                  (!side &&
                      at(last!.word) - at(after.word) > lineHeight * 1.8));
          final end = opensNext ? null : last?.minute;
          out.add((
            start: item.minute, end: end, //
            from: at(item.word),
            to: end == null ? at(after.word) : at(last!.word),
          ));
          i += end == null ? 1 : 2;
        } else if (after != null &&
            _isPeriod(item.minute!, after.minute!) &&
            (side || at(after.word) - at(item.word) < lineHeight * 3.2) &&
            !(i + 2 < items.length && items[i + 2].minute == null)) {
          // Only the "to" between them is missing.
          out.add((
            start: item.minute, end: after.minute, //
            from: at(item.word), to: at(after.word),
          ));
          i++;
        } else if (out.isEmpty || out.last.end != null) {
          // Its "to" and other time are missing.
          out.add((
            start: item.minute, end: null, //
            from: at(item.word), to: at(item.word),
          ));
        }
      }
    } else if ([
          for (var i = 1; i < items.length; i++)
            if (items[i].minute == items[i - 1].minute) i,
        ].length >
        1) {
      // Start and end without anything between them.
      for (var i = 0; i + 1 < items.length; i += 2) {
        out.add((
          start: items[i].minute, end: items[i + 1].minute, //
          from: at(items[i].word), to: at(items[i + 1].word),
        ));
      }
    } else {
      for (final i in items) {
        if (i.minute == null) continue;
        out.add((start: i.minute, end: null, from: at(i.word), to: at(i.word)));
      }
    }
    return [
      for (final r in out)
        // Times that can't be a period were misread; keep the likelier half.
        if (r.start != null &&
            r.end != null &&
            (r.end! - r.start! < 20 || r.end! - r.start! > 300))
          (start: r.start, end: null, from: r.from, to: r.to)
        else
          r,
    ];
  }

  static bool _isPeriod(int start, int end) =>
      end - start >= 25 && end - start <= 190;

  /// With times across the top, "7.00", "to" and "8.00" may be stacked in one
  /// heading or run along it: 0 when [a] and [b] are stacked.
  double _cellGap(
    OcrWord a,
    OcrWord b,
    List<({int? minute, OcrWord word})> items,
  ) {
    final overlap = math.min(a.right, b.right) - math.max(a.left, b.left);
    return overlap > 0 && (a.y - b.y).abs() > lineHeight * 0.6 ? 0 : a.x - b.x;
  }

  /// One lecture's length: the most common period, and the shorter of two
  /// equally common ones.
  static int _usualLength(List<_Row> rows) =>
      _mostCommon([for (final r in rows) r.end - r.start]).clamp(25, 90);

  // ── Cells ───────────────────────────────────────────────────────────────

  static final _bracket = RegExp(
    r'[(\[{]\s*([^()\[\]{}]{1,12}?)\s*[)\]}]?(?=[\s(\[{]|$)',
  );

  ({String code, bool practical, bool unsure, int? start, int? end})? _cell(
    List<OcrWord> cell,
    _Papers papers,
  ) {
    if (cell.isEmpty) return null;
    // A cell can carry its own time, for a class that keeps other hours.
    final own = _marks(cell);
    final ownTime = own.length >= 2 && own[1].minute > own[0].minute;
    var text = _lines(
      cell,
    ).map((l) => l.map((w) => w.text).join(' ')).join(' ');
    if (own.isNotEmpty) {
      text = text
          .replaceAll(_time, ' ')
          .replaceAll(
            RegExp(
              r'^\s*(?:to|[-–—])\s+|\s(?:to|[-–—])(?=\s)',
              caseSensitive: false,
            ),
            ' ',
          )
          .replaceAll(RegExp(r'\b[ap]\.?\s?m\b\.?', caseSensitive: false), ' ')
          .replaceAll(
            RegExp(r'(?<=^|\s)(?!11\b)\d{2}(?=\s|$)'),
            ' ',
          ); // half a time, but 11 is a misread II
    }
    if (_breakWord.hasMatch(text)) return null;

    // "(AJ" cut off by the next cell's "Major" reads as "(AMajor".
    text = text.replaceAllMapped(
      RegExp(r'\(([A-Z]{0,3})(?=[A-Z][a-z]{2})'),
      (m) => m[1]!.isEmpty ? ' ' : '(${m[1]}) ',
    );
    var practical = false;
    final teachers = <String>{};
    final name = text.replaceAllMapped(_bracket, (m) {
      final inside = m.group(1)!.replaceAll(RegExp(r'[\s.]'), '').toUpperCase();
      if (const {
        'P',
        'PR',
        'PRA',
        'PRAC',
        'PRACTICAL',
        'LAB',
      }.contains(inside)) {
        practical = true;
      } else if (!const {'T', 'TH', 'THEORY', 'L', 'I', '1'}.contains(inside)) {
        teachers.add(inside.replaceAll('0', 'O'));
      }
      return ' ';
    });
    final code = papers.nearest(
      // What is left of a bracket whose opening was misread: "JOM)".
      paperCode(name.replaceAll(RegExp(r'(?<=^|\s)\S{0,4}\)'), ' ')),
    );
    if (RegExp('[A-Za-z]').allMatches(code).length < 2) return null;
    if (_practicalWord.hasMatch(code)) practical = true;

    final listed = papers.teachers[code.toLowerCase()] ?? const <String>{};
    final elsewhere = {
      for (final e in papers.teachers.entries)
        if (e.key != code.toLowerCase()) ...e.value,
    };
    return (
      code: code,
      practical: practical,
      unsure:
          listed.isNotEmpty &&
          teachers.isNotEmpty &&
          teachers.every(elsewhere.contains) &&
          !teachers.any(listed.contains),
      start: ownTime ? own[0].minute : null,
      end: ownTime ? own[1].minute : null,
    );
  }

  // ── The list of papers underneath ───────────────────────────────────────

  /// Looks up the codes used in the cells ("Major I") in a table below the
  /// timetable that gives their full names and teachers.
  _Papers _papers(double gridEnd) {
    final below = side
        ? words.where((w) => w.y > _columns.values.last.$2).toList()
        : words.where((w) => w.y > gridEnd).toList();
    if (below.length < 4) return const _Papers({}, {});
    // The codes are whatever stands at the left edge of that table.
    final lines = _lines(below);
    final heading = lines.indexWhere(
      (l) => l.any(
        (w) => RegExp(
          r'^(?:title|teacher|paper|subject|course|faculty|code)s?$',
          caseSensitive: false,
        ).hasMatch(w.text),
      ),
    );
    final body = heading < 0 ? lines : lines.sublist(heading + 1);
    if (body.length < 2) return const _Papers({}, {});
    final columns = _columnsOf([for (final l in body) ...l]);
    if (columns.length < 2) return const _Papers({}, {});

    List<OcrWord> inColumn(int c) => [
      for (final l in body)
        for (final w in l)
          if (w.x >= columns[c].$1 && w.x <= columns[c].$2) w,
    ];
    // Skip a serial number column.
    var first = 0;
    while (first < columns.length - 2 &&
        !inColumn(first).any((w) => RegExp('[A-Za-z]{2}').hasMatch(w.text))) {
      first++;
    }
    final codes = _numbered([
      for (final l in _lines(inColumn(first)))
        if (_listedCode(l.map((w) => w.text).join(' ')) case final code
            when code.length > 1)
          (
            code: code.toLowerCase(),
            y: l.map((w) => w.y).reduce((a, b) => a + b) / l.length,
          ),
    ]);
    if (codes.length < 2) return const _Papers({}, {});
    final titles = inColumn(first + 1);
    if (titles.isEmpty) return const _Papers({}, {});

    // A name on two lines may hang above its code, below it, or both.
    final half = lineHeight * 0.6;
    final above = titles.any((w) => w.y < codes.first.y - half);
    final under = titles.any((w) => w.y > codes.last.y + half);
    final cuts = [
      for (var i = 1; i < codes.length; i++)
        above && !under
            ? codes[i - 1].y + half
            : under && !above
            ? codes[i].y - half
            : (codes[i - 1].y + codes[i].y) / 2,
    ];
    int rowOf(OcrWord w) => cuts.where((c) => w.y > c).length;

    final titleOf = <String, String>{};
    final teachersOf = <String, Set<String>>{};
    for (final (i, code) in codes.indexed) {
      final title = _lines([
        for (final w in titles)
          if (rowOf(w) == i) w,
      ]).map((l) => l.map((w) => w.text).join(' ')).join(' ').trim();
      if (RegExp('[A-Za-z]').allMatches(title).length < 2) continue;
      titleOf[code.code] = title;
    }
    for (var c = first + 2; c < columns.length; c++) {
      final byRow = <int, List<OcrWord>>{};
      for (final w in inColumn(c)) {
        (byRow[rowOf(w)] ??= []).add(w);
      }
      for (final e in byRow.entries) {
        final text = _lines(
          e.value,
        ).map((l) => l.map((w) => w.text).join(' ')).join(' ');
        (teachersOf[codes[e.key].code] ??= {}).addAll([
          for (final m in RegExp(
            r'\(\s*([A-Za-z0]{2,4})\s*\)',
          ).allMatches(text))
            m[1]!.toUpperCase().replaceAll('0', 'O'),
          // The name says the same when its "(AJ)" is missing.
          for (final m in _fullName.allMatches(text)) m[1]! + m[2]!,
        ]);
      }
    }
    return _Papers(titleOf, teachersOf);
  }

  /// A code in the list, where a last "word" of nothing but strokes ("i!",
  /// "tll") can only be a Roman numeral.
  static String _listedCode(String raw) => paperCode(
    raw.replaceFirstMapped(
      RegExp(r'(?<=[A-Za-z]{3}\s)[tiIlL1|!]{1,3}\s*$'),
      (m) => 'I' * m[0]!.trim().length,
    ),
  );

  static final _fullName = RegExp(
    r'\b(?!Practical|Theory|Prof|Dr|Mrs?|Ms|Miss)([A-Z])[a-z]+\.? ([A-Z])[a-z]+',
  );

  /// Papers numbered I, II, III down the list, given the number their place
  /// says when it was lost or misread for one of them.
  static List<({String code, double y})> _numbered(
    List<({String code, double y})> codes,
  ) {
    const roman = ['i', 'ii', 'iii', 'iv', 'v', 'vi', 'vii', 'viii'];
    ({String stem, String number}) split(String code) {
      final words = code.split(' ');
      return words.length > 1 && roman.contains(words.last)
          ? (
              stem: words.sublist(0, words.length - 1).join(' '),
              number: words.last,
            )
          : (stem: code, number: '');
    }

    final byStem = <String, List<int>>{};
    for (final (i, c) in codes.indexed) {
      (byStem[split(c.code).stem] ??= []).add(i);
    }
    final out = [...codes];
    for (final MapEntry(key: stem, value: at) in byStem.entries) {
      // A list that starts at II has its I just above, misread ("Maioc").
      final before = at.first - 1;
      if (before < 0 || split(codes[at.first].code).number != 'ii') continue;
      final above = split(codes[before].code);
      if (above.number.isEmpty &&
          stem.length > 3 &&
          editDistance(above.stem.split(' ').first, stem) <= 2) {
        byStem[stem] = [before, ...at];
      }
    }
    for (final MapEntry(key: stem, value: at) in byStem.entries) {
      if (at.length < 2 || at.length > roman.length) continue;
      final inPlace = [
        for (final (n, i) in at.indexed)
          if (split(codes[i].code).number == roman[n]) i,
      ];
      if (inPlace.length * 2 < at.length) continue;
      for (final (n, i) in at.indexed) {
        out[i] = (code: '$stem ${roman[n]}', y: codes[i].y);
      }
    }
    return out;
  }

  /// The columns [words] fall into: stretches of the page's width with clear
  /// space on either side.
  List<(double, double)> _columnsOf(List<OcrWord> words) {
    final spans = [for (final w in words) (w.left, w.right)]
      ..sort((a, b) => a.$1.compareTo(b.$1));
    final columns = <(double, double)>[];
    for (final (left, right) in spans) {
      if (columns.isNotEmpty && left - columns.last.$2 < lineHeight * 0.7) {
        columns.last = (columns.last.$1, math.max(columns.last.$2, right));
      } else {
        columns.add((left, right));
      }
    }
    return columns;
  }

  List<List<OcrWord>> _lines(List<OcrWord> words) {
    final lines = <List<OcrWord>>[];
    for (final w in [...words]..sort((a, b) => a.y.compareTo(b.y))) {
      final line = lines.isEmpty ? null : lines.last;
      if (line != null &&
          (w.y - line.fold(0.0, (s, o) => s + o.y) / line.length).abs() <
              lineHeight * 0.6) {
        line.add(w);
      } else {
        lines.add([w]);
      }
    }
    for (final line in lines) {
      line.sort((a, b) => a.left.compareTo(b.left));
    }
    return lines;
  }

  /// "With effect from 23.11.2026" → the day before.
  String _since() {
    final text = _lines(words)
        .map((l) => l.map((w) => w.text).join(' '))
        .firstWhere(
          (l) => RegExp(
            r'\beffect|\bw\.?\s?e\.?\s?f\b',
            caseSensitive: false,
          ).hasMatch(l),
          orElse: () => '',
        );
    final m = RegExp(
      r'(\d{1,2})\s?[./\-]\s?(\d{1,2})\s?[./\-]?\s?(20\d{2})',
    ).firstMatch(text.replaceAll(' ', '')); // "23.1 1.2026"
    if (m == null) return '';
    final (day, month, year) = (
      int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!), //
    );
    final date = DateTime.utc(year, month, day);
    if (date.month != month || date.day != day) return '';
    return date
        .subtract(const Duration(days: 1))
        .toIso8601String()
        .substring(0, 10);
  }
}

class _Papers {
  const _Papers(this.titles, this.teachers);

  /// Code, in lower case → full name.
  final Map<String, String> titles;
  final Map<String, Set<String>> teachers;

  /// [code], or the listed one it is a misreading of ("Majot I").
  String nearest(String code) {
    final key = code.toLowerCase();
    if (titles.isEmpty || titles.containsKey(key)) return code;
    // "Majori": the same letters with the space lost.
    final packed = [
      for (final known in titles.keys)
        if (known.replaceAll(' ', '') == key.replaceAll(' ', '')) known,
    ];
    if (packed.length == 1) return _named(packed.single);
    // "Major I" and "Major II" are one letter apart and not the same.
    String number(String s) => _numeral.firstMatch(s)?.group(1) ?? '';
    final near = [
      for (final known in titles.keys)
        if (number(known) == number(key) &&
            known.length > 3 &&
            editDistance(known, key) <= known.length ~/ 4)
          known,
    ];
    return near.length == 1 ? _named(near.single) : code;
  }

  static String _named(String key) => key
      .split(' ')
      .map(
        (w) => _numeral.hasMatch(' $w')
            ? w.toUpperCase()
            : '${w[0].toUpperCase()}${w.substring(1)}',
      )
      .join(' ');

  static final _numeral = RegExp(r'\s([ivx]+|\d+)$', caseSensitive: false);
}

/// Tidies a paper's short name so the same one always reads the same:
/// `Major lll`, `Major ill` and `MAJOR 111` are all `Major III`.
String paperCode(String raw) {
  final words = raw
      .replaceAll(RegExp(r'[^A-Za-z0-9&+#.|\-/ ]'), ' ')
      // The table's own lines, read as part of a word.
      .replaceAll(RegExp(r'\|(?=[A-Za-z]{2})|(?<=[A-Za-z]{2})\|'), ' ')
      // "Major1" and "MajorII", with the space lost.
      .replaceAllMapped(
        RegExp(r'\b([A-Za-z]{3,}[a-z])([1|]+|I{1,3}|IV|V)(?=\s|$)'),
        (m) => '${m[1]} ${m[2]}',
      )
      .split(_gaps)
      .where((w) => RegExp('[A-Za-z0-9&|]').hasMatch(w));
  return [
    for (final (i, w) in words.indexed)
      () {
        final bare = w.replaceAll(RegExp(r'^[.\-/]+|[.\-/]+$'), '');
        // Every way a reader sees the strokes of a Roman numeral.
        return i > 0 && _strokes.hasMatch(bare)
            ? bare.replaceAll(RegExp('[il1|]'), 'I').toUpperCase()
            : bare;
      }(),
  ].join(' ').trim();
}

final _gaps = RegExp(r'\s+');
final _strokes = RegExp(r'^(?=.)[Iil1|]{0,3}[Vv]?[Iil1|]{0,3}$');

double _median(List<double> values) {
  final sorted = [...values]..sort();
  return sorted.isEmpty ? 0 : sorted[sorted.length ~/ 2];
}

int _mostCommon(List<int> values) {
  final counts = <int, int>{};
  for (final v in values) {
    if (v > 0) counts[v] = (counts[v] ?? 0) + 1;
  }
  if (counts.isEmpty) return 60;
  return counts.entries
      .reduce(
        (a, b) =>
            b.value > a.value || (b.value == a.value && b.key < a.key) ? b : a,
      )
      .key;
}

/// How many letters have to change to turn [a] into [b].
int editDistance(String a, String b) {
  var row = List.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final next = [i, ...List.filled(b.length, 0)];
    for (var j = 1; j <= b.length; j++) {
      next[j] = math.min(
        math.min(next[j - 1], row[j]) + 1,
        row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
      );
    }
    row = next;
  }
  return row.last;
}
