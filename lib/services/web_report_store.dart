import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:intl/intl.dart';

import '../models/subject.dart';
import 'local_pdf_parser.dart';

/// One lecture row from an uploaded report.
///
/// [date] keeps the parser's `yyyy-MM-dd` form, including the `_n` suffix it
/// adds to a second lecture of the same subject on one day, so the shape stays
/// interchangeable with what `calculation_utils.dart` expects.
@immutable
class WebLecture {
  final String date;
  final int subjectId;
  final String time;

  /// `P` present, `A` absent, `NU` not updated yet, `NC` not conducted.
  final String status;

  /// The status the report itself carried, set only once the user has changed
  /// it from the calendar. Lets the UI flag and revert local edits.
  final String? originalStatus;

  /// A "what if" lecture the user marked on a day after the report ends. It
  /// counts toward every number exactly like a real one, but is drawn faded
  /// and can be cleared in one go.
  final bool simulated;

  const WebLecture({
    required this.date,
    required this.subjectId,
    required this.time,
    required this.status,
    this.originalStatus,
    this.simulated = false,
  });

  /// Unique within a report: the parser already de-duplicates on
  /// subject + date + time.
  String get key => '$date|$subjectId|$time';

  String get baseDate => date.split('_').first;

  DateTime? get day => DateTime.tryParse(baseDate);

  bool get isEdited =>
      !simulated && originalStatus != null && originalStatus != status;

  /// Minutes since midnight for ordering a day's lectures, from "9:20:01 AM".
  int get minuteOfDay {
    final m = RegExp(
      r'(\d{1,2}):(\d{2})(?::\d{2})?\s*([AP]M)',
      caseSensitive: false,
    ).firstMatch(time);
    if (m == null) return 0;
    var h = int.parse(m.group(1)!) % 12;
    if (m.group(3)!.toUpperCase() == 'PM') h += 12;
    return h * 60 + int.parse(m.group(2)!);
  }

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

/// One recurring lecture in the weekly timetable.
@immutable
class TimetableSlot {
  final int subjectId;

  /// Display time such as `9:20:00 AM`; empty when unknown.
  final String time;

  const TimetableSlot(this.subjectId, this.time);

  int get minuteOfDay => WebLecture(
    date: '',
    subjectId: subjectId,
    time: time,
    status: 'NU',
  ).minuteOfDay;

  Map<String, dynamic> toJson() => {'s': subjectId, 't': time};

  factory TimetableSlot.fromJson(Map<String, dynamic> j) =>
      TimetableSlot((j['s'] as num).toInt(), (j['t'] ?? '') as String);
}

/// Everything the web dashboard, calendar and profile need, read from one PDF.
@immutable
class WebReport {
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

  int get editedCount => lectures.where((l) => l.isEdited).length;

  int get simulatedCount => lectures.where((l) => l.simulated).length;

  /// The last day the report itself covers. Days after it can be simulated.
  late final DateTime? lastRecordedDay = _findLastRecordedDay();

  DateTime? _findLastRecordedDay() {
    DateTime? last;
    for (final l in lectures) {
      if (l.simulated) continue;
      final d = l.day;
      if (d != null && (last == null || d.isAfter(last))) last = d;
    }
    return last;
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
  List<WebLecture> expectedOn(DateTime day) =>
      _expectedOn(day, weeklySlots);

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
      slots.addAll(_expectedOn(d, weekly).take(count - slots.length));
    }
    return slots;
  }

  /// [expectedOn] for every day in `(from, to]`, building the week once.
  List<WebLecture> expectedBetween(DateTime from, DateTime to) {
    final weekly = weeklySlots;
    final out = <WebLecture>[];
    for (var d = DateTime(from.year, from.month, from.day + 1);
        !d.isAfter(to);
        d = DateTime(d.year, d.month, d.day + 1)) {
      out.addAll(_expectedOn(d, weekly));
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

  /// Unmarked placeholders for [day] from [weekly]. A subject held twice that
  /// day gets a `_2` date suffix, the same scheme the parser uses for real rows.
  List<WebLecture> _expectedOn(
    DateTime day,
    Map<int, List<TimetableSlot>> weekly,
  ) {
    final slots = weekly[day.weekday];
    if (slots == null) return const [];
    final base = DateFormat('yyyy-MM-dd').format(day);
    final seen = <int, int>{};
    final out = <WebLecture>[];
    for (final slot in slots) {
      final n = seen[slot.subjectId] = (seen[slot.subjectId] ?? 0) + 1;
      out.add(
        WebLecture(
          date: n > 1 ? '${base}_$n' : base,
          subjectId: slot.subjectId,
          time: slot.time,
          status: 'NU',
          simulated: true,
        ),
      );
    }
    out.sort((a, b) => a.minuteOfDay.compareTo(b.minuteOfDay));
    return out;
  }

  String subjectName(int id) =>
      _subjectNames[id] ?? 'Unknown';

  late final Map<int, String> _subjectNames = {
    for (final s in subjects.reversed)
      if (s.id case final id?) id: s.name,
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
    final slots = r.expectedOn(day);
    if (slots.isEmpty) return r;
    final date = slots.first.baseDate;
    return r.copyWith(
      lectures: [
        for (final lecture in r.lectures)
          if (!lecture.simulated || lecture.baseDate != date) lecture,
        for (final slot in slots)
          WebLecture(
            date: slot.date,
            subjectId: slot.subjectId,
            time: slot.time,
            status: missedKeys.contains(slot.key) ? 'A' : 'P',
            simulated: true,
          ),
      ],
    );
  });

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
    return r.copyWith(
      termEnd: day == null ? '' : DateFormat('yyyy-MM-dd').format(day),
    );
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
