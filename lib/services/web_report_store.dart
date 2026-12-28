import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/attendance_schedule.dart';
import '../models/subject.dart';
import '../utils/attendance_absence.dart';
import 'local_pdf_parser.dart';

export '../models/attendance_schedule.dart' show TimetableSlot;

/// An uploaded lecture with its optional original status for undoing edits.
@immutable
class WebLecture extends ProjectionLecture {
  /// The status the original report carried before the first edit.
  final String? originalStatus;

  const WebLecture({
    required super.date,
    required super.subjectId,
    required super.time,
    required super.status,
    this.originalStatus,
    super.simulated,
  });

  bool get isEdited =>
      !simulated && originalStatus != null && originalStatus != status;

  WebLecture withStatus(String next) => WebLecture(
    date: date,
    subjectId: subjectId,
    time: time,
    status: next,
    simulated: simulated,
    // Keep the very first report value however many times it is edited, and
    // drop the marker again once the user lands back on it.
    originalStatus: (originalStatus ?? status) == next
        ? null
        : (originalStatus ?? status),
  );

  Map<String, dynamic> toJson() => {
    'd': date,
    's': subjectId,
    't': time,
    'st': status,
    if (originalStatus != null) 'o': originalStatus,
    if (simulated) 'sim': true,
  };

  factory WebLecture.fromJson(Map<String, dynamic> j) => WebLecture(
    date: j['d'] as String,
    subjectId: (j['s'] as num).toInt(),
    time: (j['t'] ?? '') as String,
    status: j['st'] as String,
    originalStatus: j['o'] as String?,
    simulated: j['sim'] == true,
  );
}

/// Everything the web dashboard, calendar and profile need, read from one PDF.
@immutable
class WebReport implements ProjectionSchedule {
  final String studentName;
  final String program;
  final String semester;
  final String academicYear;

  /// `junior` or `degree`; empty when the report did not say.
  final String collegeType;

  /// Report period as the source gave it — ISO `yyyy-MM-dd` from the local
  /// parser, free text from the AI fallback. Display through
  /// `formatReportDate` in `web_ui.dart`, which handles both.
  final String startDate;
  final String endDate;

  final String fileName;
  final DateTime uploadedAt;

  /// `local` (parsed in the browser) or `ai` (summarised by the backend).
  final String source;

  final double overallTarget;
  final List<Subject> subjects;

  /// Per-lecture rows. Empty for AI-summarised reports, which only carry
  /// totals — those live in [fixedStats] instead.
  @override
  final List<WebLecture> lectures;
  final Map<int, Map<String, int>> fixedStats;

  /// Last day of term as `yyyy-MM-dd`, set by the user for projections.
  /// Empty when unset: reports never carry it.
  final String termEnd;

  /// The user's own weekly timetable (weekday `DateTime.monday`… -> slots).
  final Map<int, List<TimetableSlot>> customTimetable;
  final bool hasCustomTimetable;

  /// Lecture rows the parser saw in the PDF but could not read. Non-zero
  /// means every count here is short of the portal's.
  final int skippedRows;

  WebReport({
    required this.studentName,
    required this.program,
    required this.semester,
    required this.academicYear,
    required this.collegeType,
    required this.startDate,
    required this.endDate,
    required this.fileName,
    required this.uploadedAt,
    required this.source,
    required this.overallTarget,
    required List<Subject> subjects,
    required List<WebLecture> lectures,
    required Map<int, Map<String, int>> fixedStats,
    this.termEnd = '',
    Map<int, List<TimetableSlot>> customTimetable = const {},
    bool? hasCustomTimetable,
    this.skippedRows = 0,
  }) : subjects = List.unmodifiable(subjects),
       lectures = List.unmodifiable(lectures),
       fixedStats = Map.unmodifiable({
         for (final entry in fixedStats.entries)
           entry.key: Map<String, int>.unmodifiable(entry.value),
       }),
       hasCustomTimetable = hasCustomTimetable ?? customTimetable.isNotEmpty,
       customTimetable = Map.unmodifiable({
         for (final entry in customTimetable.entries)
           entry.key: List<TimetableSlot>.unmodifiable(entry.value),
       });

  late final DateTime? termEndDay = DateTime.tryParse(termEnd);

  bool get isJunior => collegeType == 'junior';

  String get periodLabel {
    final value = semester.trim();
    if (isJunior) return value;
    final number = LocalPdfParser.semesterNumberFrom(value);
    return number == null ? value : 'Semester $number';
  }

  bool get hasDailyRecords => lectures.isNotEmpty;

  /// Junior college is held to a flat 75% overall, as on mobile.
  double get effectiveOverallTarget => isJunior ? 75.0 : overallTarget;

  late final int editedCount = lectures.where((l) => l.isEdited).length;

  late final int simulatedCount = lectures.where((l) => l.simulated).length;

  /// Weekday -> (present, held), including simulated marks.
  late final Map<int, (int, int)> weekdayCounts = _weekdayCounts();

  Map<int, (int, int)> _weekdayCounts() {
    final byWeekday = <int, (int, int)>{};
    for (final l in lectures) {
      if (l.status != 'P' && l.status != 'A') continue;
      final d = l.day;
      if (d == null) continue;
      final (a, t) = byWeekday[d.weekday] ?? (0, 0);
      byWeekday[d.weekday] = (a + (l.status == 'P' ? 1 : 0), t + 1);
    }
    return Map.unmodifiable(byWeekday);
  }

  /// The first day with a counted (`P` or `A`) lecture, matching
  /// `runningAttendance`.
  late final DateTime? firstCountedDay = _findFirstCountedDay();

  DateTime? _findFirstCountedDay() {
    DateTime? first;
    for (final l in lectures) {
      if (l.status != 'P' && l.status != 'A') continue;
      final d = l.day;
      if (d != null && (first == null || d.isBefore(first))) first = d;
    }
    return first;
  }

  /// The last day anything is marked in the report, simulated days included.
  late final DateTime? lastMarkedDay = _findLastMarkedDay();

  DateTime? _findLastMarkedDay() {
    DateTime? last;
    for (final l in lectures) {
      final d = l.day;
      if (d != null && (last == null || d.isAfter(last))) last = d;
    }
    return last;
  }

  /// The first day the report itself covers (excluding simulated rows).
  late final DateTime? firstRecordedDay = _findExtremeRecordedDay(latest: false);

  /// The last day the report itself covers. Days after it can be simulated.
  @override
  late final DateTime? lastRecordedDay = _findExtremeRecordedDay(latest: true);

  DateTime? _findExtremeRecordedDay({required bool latest}) {
    DateTime? extreme;
    for (final l in lectures) {
      if (l.simulated) continue;
      final d = l.day;
      if (d == null) continue;
      if (extreme == null || (latest ? d.isAfter(extreme) : d.isBefore(extreme))) {
        extreme = d;
      }
    }
    return extreme;
  }

  bool canSimulate(DateTime day) {
    final last = lastRecordedDay;
    return hasDailyRecords && last != null && day.isAfter(last);
  }

  /// The lectures this weekday normally holds, in order, as unmarked
  /// placeholders for [day]. Built from the timetable the parser reconstructs
  /// out of recent history, so slots that moved mid-semester are already
  /// dropped. A subject held twice that day gets a `_2` date suffix, the same
  /// scheme the parser uses for real rows.
  List<WebLecture> expectedOn(DateTime day) {
    final slots = _orderedWeek[day.weekday];
    if (slots == null || slots.isEmpty) return const [];
    final base = formatIsoDay(day);
    return [
      for (final (slot, occurrence) in slots)
        WebLecture(
          date: occurrence == 1 ? base : '${base}_$occurrence',
          subjectId: slot.subjectId,
          time: slot.time,
          status: 'NU',
          simulated: true,
        ),
    ];
  }

  /// The next [count] timetable slots after [from], up to the term end.
  List<WebLecture> nextScheduled(DateTime from, int count) {
    if (count <= 0) return const [];
    final weekly = weeklySlots;
    if (!weekly.entries.any((e) =>
        e.key >= DateTime.monday && e.key <= DateTime.sunday && e.value.isNotEmpty)) {
      return const [];
    }
    final end = termEndDay;
    final slots = <WebLecture>[];
    for (var d = DateTime(from.year, from.month, from.day + 1);
        slots.length < count && (end == null || !d.isAfter(end));
        d = DateTime(d.year, d.month, d.day + 1)) {
      slots.addAll(expectedOn(d).take(count - slots.length));
    }
    return slots;
  }

  /// [expectedOn] for every day in `(from, to]`, building the week once.
  @override
  List<WebLecture> expectedBetween(DateTime from, DateTime to) {
    final out = <WebLecture>[];
    for (var d = DateTime(from.year, from.month, from.day + 1);
        !d.isAfter(to);
        d = DateTime(d.year, d.month, d.day + 1)) {
      out.addAll(expectedOn(d));
    }
    return out;
  }

  /// The week every projection and simulation assumes: the user's own when
  /// they have edited it, otherwise the one inferred from recent history.
  Map<int, List<TimetableSlot>> get weeklySlots =>
      hasCustomTimetable ? customTimetable : inferredSlots;

  /// The timetable the parser reconstructs from the report's own lectures.
  late final Map<int, List<TimetableSlot>> inferredSlots = _inferSlots();

  Map<int, List<TimetableSlot>> _inferSlots() {
    final weekly = LocalPdfParser.inferWeeklySlots([
      for (final l in lectures)
        if (!l.simulated)
          {
            'date': l.date,
            'subject': subjectName(l.subjectId),
            'status': l.status,
            'time': l.time,
          },
    ]);
    final idByName = {for (final s in subjects) s.name: s.id!};
    return Map.unmodifiable({
      for (final e in weekly.entries)
        e.key: List<TimetableSlot>.unmodifiable([
          for (final s in e.value)
            if (idByName[s.subject] case final id?) TimetableSlot(id, s.time),
        ]),
    });
  }

  // Number repeated subjects in source order *before* sorting by time.
  // Existing simulation keys include this suffix, even for unsorted schedules.
  late final Map<int, List<(TimetableSlot, int)>> _orderedWeek = {
    for (final entry in weeklySlots.entries)
      entry.key: _orderSlots(entry.value),
  };

  static List<(TimetableSlot, int)> _orderSlots(List<TimetableSlot> slots) {
    final seen = <int, int>{};
    final sorted = <(TimetableSlot, int, int)>[];
    for (final slot in slots) {
      final n = seen[slot.subjectId] = (seen[slot.subjectId] ?? 0) + 1;
      sorted.add((slot, n, slot.minuteOfDay));
    }
    sorted.sort((a, b) => a.$3.compareTo(b.$3));
    return [for (final item in sorted) (item.$1, item.$2)];
  }

  String subjectName(int id) =>
      _subjectNames[id] ?? 'Unknown';

  late final Map<int, String> _subjectNames = {
    for (final s in subjects.reversed) ?s.id: s.name,
  };

  /// subjectId -> {attended, total}. Derived from [lectures] when present so a
  /// calendar edit flows straight into the dashboard; only `P` and `A` count,
  /// matching the mobile app.
  late final Map<int, Map<String, int>> stats = _calculateStats();

  Map<int, Map<String, int>> _calculateStats() {
    if (!hasDailyRecords) return fixedStats;
    final out = {
      for (final s in subjects) s.id!: {'attended': 0, 'total': 0},
    };
    for (final l in lectures) {
      if (l.status != 'P' && l.status != 'A') continue;
      final s = out.putIfAbsent(l.subjectId, () => {'attended': 0, 'total': 0});
      s['total'] = s['total']! + 1;
      if (l.status == 'P') s['attended'] = s['attended']! + 1;
    }
    return Map.unmodifiable({
      for (final entry in out.entries)
        entry.key: Map<String, int>.unmodifiable(entry.value),
    });
  }

  /// subjectId -> records in the `{date, status}` shape `calculation_utils`
  /// consumes.
  late final Map<int, List<Map<String, dynamic>>> history = _indexHistory();

  Map<int, List<Map<String, dynamic>>> _indexHistory() {
    final out = <int, List<Map<String, dynamic>>>{};
    for (final l in lectures) {
      (out[l.subjectId] ??= []).add(Map.unmodifiable({
        'date': l.date,
        'status': l.status,
      }));
    }
    return Map.unmodifiable({
      for (final entry in out.entries)
        entry.key: List<Map<String, dynamic>>.unmodifiable(entry.value),
    });
  }

  /// subjectId -> lectures sorted by date then time, built once per report so
  /// opening a subject row or chart does not scan and sort every lecture.
  late final Map<int, List<WebLecture>> sortedLecturesBySubject =
      _indexLecturesBySubject();

  Map<int, List<WebLecture>> _indexLecturesBySubject() {
    final out = <int, List<(WebLecture, String, int)>>{};
    for (final l in lectures) {
      (out[l.subjectId] ??= []).add((l, l.baseDate, l.minuteOfDay));
    }
    return Map.unmodifiable({
      for (final entry in out.entries)
        entry.key: List<WebLecture>.unmodifiable(
          (entry.value..sort((x, y) {
                final c = x.$2.compareTo(y.$2);
                return c != 0 ? c : x.$3.compareTo(y.$3);
              }))
              .map((item) => item.$1),
        ),
    });
  }

  WebReport copyWith({
    double? overallTarget,
    List<Subject>? subjects,
    List<WebLecture>? lectures,
    String? termEnd,
    Map<int, List<TimetableSlot>>? customTimetable,
    bool? hasCustomTimetable,
  }) => WebReport(
    studentName: studentName,
    program: program,
    semester: semester,
    academicYear: academicYear,
    collegeType: collegeType,
    startDate: startDate,
    endDate: endDate,
    fileName: fileName,
    uploadedAt: uploadedAt,
    source: source,
    overallTarget: overallTarget ?? this.overallTarget,
    subjects: subjects ?? this.subjects,
    lectures: lectures ?? this.lectures,
    fixedStats: fixedStats,
    termEnd: termEnd ?? this.termEnd,
    customTimetable: customTimetable ?? this.customTimetable,
    hasCustomTimetable:
        hasCustomTimetable ??
        (customTimetable != null || this.hasCustomTimetable),
    skippedRows: skippedRows,
  );

  Map<String, dynamic> toJson() => {
    'v': 1,
    'studentName': studentName,
    'program': program,
    'semester': semester,
    'academicYear': academicYear,
    'collegeType': collegeType,
    'startDate': startDate,
    'endDate': endDate,
    'fileName': fileName,
    'uploadedAt': uploadedAt.toIso8601String(),
    'source': source,
    'overallTarget': overallTarget,
    'subjects': subjects.map((s) => s.toMap()).toList(),
    'lectures': lectures.map((l) => l.toJson()).toList(),
    'fixedStats': {
      for (final e in fixedStats.entries) '${e.key}': e.value,
    },
    if (termEnd.isNotEmpty) 'termEnd': termEnd,
    if (skippedRows > 0) 'skipped': skippedRows,
    if (hasCustomTimetable)
      'timetable': {
        for (final e in customTimetable.entries)
          '${e.key}': e.value.map((s) => s.toJson()).toList(),
      },
  };

  factory WebReport.fromJson(Map<String, dynamic> j) => WebReport(
    studentName: (j['studentName'] ?? '') as String,
    program: (j['program'] ?? '') as String,
    semester: (j['semester'] ?? '') as String,
    academicYear: (j['academicYear'] ?? '') as String,
    collegeType: (j['collegeType'] ?? '') as String,
    startDate: (j['startDate'] ?? '') as String,
    endDate: (j['endDate'] ?? '') as String,
    fileName: (j['fileName'] ?? '') as String,
    uploadedAt:
        DateTime.tryParse((j['uploadedAt'] ?? '') as String) ?? DateTime.now(),
    source: (j['source'] ?? 'local') as String,
    overallTarget: ((j['overallTarget'] ?? 75) as num).toDouble(),
    subjects: [
      for (final s in (j['subjects'] as List? ?? const []))
        Subject.fromMap(Map<String, dynamic>.from(s as Map)),
    ],
    lectures: [
      for (final l in (j['lectures'] as List? ?? const []))
        WebLecture.fromJson(Map<String, dynamic>.from(l as Map)),
    ],
    fixedStats: {
      for (final e in ((j['fixedStats'] as Map?) ?? const {}).entries)
        int.parse(e.key as String): {
          'attended': ((e.value as Map)['attended'] as num).toInt(),
          'total': ((e.value as Map)['total'] as num).toInt(),
        },
    },
    termEnd: (j['termEnd'] ?? '') as String,
    skippedRows: ((j['skipped'] ?? 0) as num).toInt(),
    hasCustomTimetable: j['timetable'] is Map,
    customTimetable: {
      for (final e in ((j['timetable'] as Map?) ?? const {}).entries)
        int.parse(e.key as String): [
          for (final s in e.value as List)
            TimetableSlot.fromJson(Map<String, dynamic>.from(s as Map)),
        ],
    },
  );
}

/// The web build's only persistence: one JSON document in the browser.
///
/// `shared_preferences` is backed by `window.localStorage` on web, so nothing
/// here touches Firebase — no Firestore write and no Auth account, anonymous or
/// otherwise. Clearing site data (or [clear]) removes the report entirely.
class WebReportStore extends ChangeNotifier {
  WebReportStore._();

  static final WebReportStore instance = WebReportStore._();

  static const _storageKey = 'web_report_v1';

  static const browserPreferenceKeys = {
    _storageKey,
    'themeMode',
    'web_android_prompt_dismissed_at',
  };

  WebReport? _report;
  bool _loaded = false;

  WebReport? get report => _report;
  bool get hasReport => _report != null;
  bool get isLoaded => _loaded;

  /// Reads the saved report. Cheap (localStorage, no network) so the web
  /// startup awaits it before the router's first redirect runs.
  Future<void> load({bool refresh = true}) async {
    await _pendingWrite;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (refresh) await prefs.reload();
      final raw = prefs.getString(_storageKey);
      _report = raw == null
          ? null
          : WebReport.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (e) {
      // A corrupt or older-format entry is not worth crashing over; the user
      // simply uploads again.
      debugPrint('Web report restore skipped: ${e.runtimeType}');
      _report = null;
    }
    _loaded = true;
    notifyListeners();
  }

  Future<bool>? _pendingWrite;

  Future<bool> save(WebReport report) => _write((_) => report);

  Future<bool> clear() => _write((_) => null, remove: true);

  Future<bool> setLectureStatus(WebLecture lecture, String status) =>
      setLecturesStatus([lecture], status);

  /// Applies [status] to every lecture in [targets] with a single save.
  Future<bool> setLecturesStatus(Iterable<WebLecture> targets, String status) =>
      _write((r) {
        if (r == null) return r;
        final keys = targets.map((l) => l.key).toSet();
        if (keys.isEmpty) return r;
        return r.copyWith(
          lectures: [
            for (final l in r.lectures)
              keys.contains(l.key) ? l.withStatus(status) : l,
          ],
        );
      });

  /// Marks [slot] (a placeholder from [WebReport.expectedOn]) as [status], or
  /// removes the simulated lecture when [status] is null.
  Future<bool> simulate(WebLecture slot, String? status) => _write((r) {
    if (r == null) return r;
    final rest = r.lectures.where((l) => l.key != slot.key).toList();
    if (status != null) {
      rest.add(
        WebLecture(
          date: slot.date,
          subjectId: slot.subjectId,
          time: slot.time,
          status: status,
          simulated: true,
        ),
      );
    }
    return r.copyWith(lectures: rest);
  });

  /// Applies [status] to every slot with one save (null clears them).
  Future<bool> simulateAll(List<WebLecture> slots, String? status) =>
      _write((r) {
        if (r == null) return r;
        final keys = slots.map((l) => l.key).toSet();
        final rest = r.lectures.where((l) => !keys.contains(l.key)).toList();
        if (status != null) {
          for (final s in slots) {
            rest.add(
              WebLecture(
                date: s.date,
                subjectId: s.subjectId,
                time: s.time,
                status: status,
                simulated: true,
              ),
            );
          }
        }
        return r.copyWith(lectures: rest);
      });

  /// Saves a day-off plan in one write. Real lectures and other days' plans
  /// are preserved.
  Future<bool> saveDayPlan(DateTime day, Set<String> missedKeys) => _write((r) {
    if (r == null || !r.canSimulate(day)) return r;
    return _replaceDayPlans(r, r.expectedOn(day), missedKeys.contains);
  });

  Future<bool> saveAbsencePlan(
    AbsencePlan plan, {
    required DateTime uploadedAt,
  }) => _write((r) {
    final from = r?.lastRecordedDay;
    final end = r?.termEndDay;
    if (r == null ||
        from == null ||
        end == null ||
        r.uploadedAt != uploadedAt) {
      return r;
    }
    final first = firstPlannableAbsence(from, DateTime.now());
    final slots = r.expectedBetween(from, end).where((slot) {
      final day = slot.day!;
      return !day.isBefore(first) && plan.includes(day);
    }).toList();
    return _replaceDayPlans(r, slots, (_) => true);
  });

  WebReport _replaceDayPlans(
    WebReport r,
    List<WebLecture> slots,
    bool Function(String) isMissed,
  ) {
    if (slots.isEmpty) return r;
    final dates = slots.map((slot) => slot.baseDate).toSet();
    return r.copyWith(
      lectures: [
        for (final lecture in r.lectures)
          if (!lecture.simulated || !dates.contains(lecture.baseDate)) lecture,
        for (final slot in slots)
          WebLecture(
            date: slot.date,
            subjectId: slot.subjectId,
            time: slot.time,
            status: isMissed(slot.key) ? 'A' : 'P',
            simulated: true,
          ),
      ],
    );
  }

  /// Saves the user's weekly timetable; null goes back to the one
  /// inferred from the report. Simulated lectures that no longer match a slot
  /// would otherwise keep counting toward every number, so they are dropped.
  Future<bool> setTimetable(Map<int, List<TimetableSlot>>? weekly) => _write((
    r,
  ) {
    if (r == null) return r;
    final next = r.copyWith(
      hasCustomTimetable: weekly != null,
      customTimetable: {
        for (final e in (weekly ?? const <int, List<TimetableSlot>>{}).entries)
          if (e.value.isNotEmpty) e.key: e.value,
      },
    );
    final valid = <String>{};
    final simDays = [
      for (final l in r.lectures)
        if (l.simulated && l.day != null) l.day!,
    ];
    if (simDays.isNotEmpty) {
      final last = r.lastRecordedDay ?? simDays.first;
      final end = simDays.reduce((a, b) => a.isAfter(b) ? a : b);
      for (final l in next.expectedBetween(last, end)) {
        valid.add(l.key);
      }
    }
    return next.copyWith(
      lectures: [
        for (final l in r.lectures)
          if (!l.simulated || valid.contains(l.key)) l,
      ],
    );
  });

  Future<bool> clearSimulation() => _write((r) {
    if (r == null) return r;
    return r.copyWith(lectures: r.lectures.where((l) => !l.simulated).toList());
  });

  Future<bool> revertAllEdits() => _write((r) {
    if (r == null) return r;
    return r.copyWith(
      lectures: [
        for (final l in r.lectures)
          l.isEdited ? l.withStatus(l.originalStatus!) : l,
      ],
    );
  });

  Future<bool> setOverallTarget(double value) => _write((r) {
    if (r == null) return r;
    return r.copyWith(overallTarget: value);
  });

  /// Saves the last day of term used by projections; null clears it.
  Future<bool> setTermEnd(DateTime? day) => _write((r) {
    if (r == null) return r;
    return r.copyWith(termEnd: day == null ? '' : formatIsoDay(day));
  });

  Future<bool> setSubjectTarget(int subjectId, double value) =>
      _setSubjectTargets((s) => s.id == subjectId, value);

  Future<bool> setAllSubjectTargets(double value) =>
      _setSubjectTargets((_) => true, value);

  Future<bool> _setSubjectTargets(bool Function(Subject) where, double value) =>
      _write((r) {
        if (r == null) return r;
        return r.copyWith(
          subjects: [
            for (final s in r.subjects)
              where(s)
                  ? Subject(
                      id: s.id,
                      name: s.name,
                      requiredPercent: value,
                      semester: s.semester,
                    )
                  : s,
          ],
        );
      });

  Future<bool> _write(
    WebReport? Function(WebReport?) change, {
    bool remove = false,
  }) {
    final previous = _pendingWrite;
    Future<bool> commit() async {
      if (previous != null) await previous;
      try {
        final next = change(_report);
        if (!remove && identical(next, _report)) return false;
        final prefs = await SharedPreferences.getInstance();
        final saved = next == null
            ? await prefs.remove(_storageKey)
            : await prefs.setString(_storageKey, jsonEncode(next.toJson()));
        if (!saved) return false;
        _report = next;
        notifyListeners();
        return true;
      } catch (error) {
        debugPrint('Web report storage failed: ${error.runtimeType}');
        return false;
      }
    }

    final operation = commit();
    _pendingWrite = operation;
    return operation.whenComplete(() {
      if (identical(_pendingWrite, operation)) _pendingWrite = null;
    });
  }
}
