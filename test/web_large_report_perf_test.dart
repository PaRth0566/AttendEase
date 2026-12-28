import 'package:attend_ease/models/attendance_point.dart';
import 'package:attend_ease/models/attendance_schedule.dart';
import 'package:attend_ease/models/subject.dart';
import 'package:attend_ease/services/web_report_store.dart';
import 'package:attend_ease/screens/web/web_insights.dart';
import 'package:attend_ease/utils/attendance_absence.dart';
import 'package:attend_ease/utils/attendance_projection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

WebReport _buildLargeReport() {
  final subjects = [
    for (var i = 1; i <= 24; i++)
      Subject(id: i, name: 'Subject $i', requiredPercent: 75, semester: 4),
  ];
  final start = DateTime(2026, 7, 1);
  final lectures = <WebLecture>[];
  var day = start;
  var count = 0;
  final times = [
    '9:20:00 AM',
    '10:20:00 AM',
    '11:20:00 AM',
    '12:30:00 PM',
    '1:30:00 PM',
    '2:30:00 PM',
    '3:30:00 PM',
    '4:30:00 PM',
  ];
  while (count < 3200) {
    if (day.weekday <= DateTime.saturday) {
      final date = formatIsoDay(day);
      for (var slot = 0; slot < 8 && count < 3200; slot++) {
        final subjectId = ((count + day.weekday) % 24) + 1;
        final status = switch (count % 17) {
          0 => 'A',
          1 => 'NU',
          2 => 'NC',
          _ => 'P',
        };
        lectures.add(
          WebLecture(
            date: date,
            subjectId: subjectId,
            time: times[slot],
            status: status,
          ),
        );
        count++;
      }
    }
    day = DateTime(day.year, day.month, day.day + 1);
  }
  final customTimetable = <int, List<TimetableSlot>>{
    for (var wd = DateTime.monday; wd <= DateTime.saturday; wd++)
      wd: [
        for (var s = 0; s < 8; s++)
          TimetableSlot(((wd * 4 + s) % 24) + 1, times[s]),
      ],
  };
  final end = DateTime(day.year, day.month, day.day + 90);
  return WebReport(
    studentName: 'Benchmark Student',
    program: 'B.Tech CS',
    semester: 'Semester 4',
    academicYear: '2026-27',
    collegeType: 'degree',
    startDate: formatIsoDay(start),
    endDate: formatIsoDay(day),
    fileName: 'bench.pdf',
    uploadedAt: DateTime(2026, 12, 1),
    source: 'local',
    overallTarget: 75,
    subjects: subjects,
    lectures: lectures,
    fixedStats: const {},
    termEnd: formatIsoDay(end),
    customTimetable: customTimetable,
    hasCustomTimetable: true,
  );
}

// Warm up before timing. Keep machine-dependent timings out of assertions.
void _measure(String label, int repeats, num Function(int) query) {
  num checksum = 0;
  for (var i = 0; i < 3; i++) {
    checksum += query(i);
  }
  final samples = <int>[];
  for (var run = 0; run < 7; run++) {
    final watch = Stopwatch()..start();
    for (var i = 0; i < repeats; i++) {
      checksum += query(i);
    }
    samples.add(watch.elapsedMicroseconds);
  }
  samples.sort();
  debugPrint('PERF $label x$repeats medianUs=${samples[3]} checksum=$checksum');
}

void main() {
  test('repeated queries on 3200 lectures and 24 subjects', () {
    final report = _buildLargeReport();
    final end = report.termEndDay!;
    final from = report.lastRecordedDay!;
    final slots = report.expectedBetween(from, end);
    final marked = report.copyWith(
      lectures: [
        ...report.lectures,
        for (final slot in slots.take(40))
          slot.withStatus(slot.subjectId.isEven ? 'A' : 'P'),
      ],
    );
    final base = ProjectionBase.prepare(report: marked, end: end)!;
    _measure('schedule', 10, (_) => report.expectedBetween(from, end).length);
    _measure(
      'standouts',
      5,
      (_) => standoutsFor(report, 75).fold<int>(0, (n, s) => n + s.text.length),
    );
    _measure(
      'prepare',
      5,
      (_) => ProjectionBase.prepare(report: marked, end: end)!.total,
    );
    _measure(
      'slider',
      20,
      (i) => Projection.buildFromBase(
        base: base,
        target: 75,
        custom: CustomScenario(countMode: true, missCount: i * 5),
      ).lines.last.finalPct,
    );
    _measure(
      'recurring',
      20,
      (i) => Projection.buildFromBase(
        base: base,
        target: 75,
        custom: CustomScenario(
          skipMinutes: const {560},
          skipWeekdays: {1 + i % 6},
        ),
      ).lines.last.finalPct,
    );
    _measure('counts', 100, (_) => marked.simulatedCount + marked.editedCount);
  });

  test('reusing a forecast keeps saved marks separate from date plans', () {
    final report = _buildLargeReport().copyWith(
      lectures: const [
        WebLecture(date: '2026-08-02', subjectId: 1, time: '', status: 'P'),
        WebLecture(date: '2026-08-01', subjectId: 1, time: '', status: 'A'),
        WebLecture(date: '2026-08-02', subjectId: 2, time: '', status: 'NU'),
      ],
      customTimetable: const {
        1: [
          TimetableSlot(1, '2:00 PM'),
          TimetableSlot(1, '9:00 AM'),
          TimetableSlot(2, ''),
        ],
        2: [TimetableSlot(1, '9:00 AM')],
      },
    );
    final monday = DateTime(2026, 8, 3);
    final tuesday = DateTime(2026, 8, 4);
    final slots = report.expectedOn(monday);
    expect(slots.map((s) => s.key), [
      '2026-08-03|2|',
      '2026-08-03_2|1|9:00 AM',
      '2026-08-03|1|2:00 PM',
    ]);
    final marked = report.copyWith(
      lectures: [
        ...report.lectures,
        slots[1].withStatus('P'),
        slots[2].withStatus('A'),
      ],
    );
    expect(report.simulatedCount, 0);
    expect(marked.simulatedCount, 2);
    expect(marked.weekdayCounts[1], (1, 2));
    expect(report.weekdayCounts[1], isNull);
    final restored = WebReport.fromJson(marked.toJson());
    final base = ProjectionBase.prepare(report: restored, end: tuesday)!;
    Projection scenario(CustomScenario custom) =>
        Projection.buildFromBase(base: base, target: 75, custom: custom);
    const recurring = CustomScenario(skipMinutes: {540, 0});
    final result = scenario(recurring);
    expect(result.history.map((point) => point.pct), [0, 50]);
    expect(result.pending, 1);
    expect(result.simulatedAhead, 2);
    expect(result.left, 2);
    // The untimed lecture remains open even if minute zero is selected.
    expect(result.lines.map((l) => l.attended), [3, 2, 2]);
    final plan = AbsencePlan.specific([monday]);
    expect(plan.within(monday, tuesday), same(plan));
    final range = AbsencePlan.range(monday, tuesday);
    expect(range.within(monday, tuesday), same(range));
    expect(range.within(tuesday, tuesday)!.includes(monday), isFalse);
    final impact = AbsenceImpactSummary.build(
      report: restored,
      end: tuesday,
      plan: plan,
      overallTarget: 75,
      subjects: restored.subjects,
      overallOnlyTarget: false,
    );
    expect(impact.overall.missed, 3);
    expect(impact.overall.finalAttended, 2);
    expect(impact.overall.finalTotal, 6);
    final dated = scenario(CustomScenario(absence: plan));
    expect(dated.left, 4);
    expect(dated.simulatedAhead, 0);
    expect(dated.lines.map((l) => l.attended), [4, 2, 1]);
    expect(scenario(recurring).lines.last.finalPct, 50);
    final scoped = Projection.build(
      report: restored,
      subjectId: 1,
      target: 75,
      end: tuesday,
      custom: recurring,
    )!;
    expect(scoped.pending, 0);
    expect(scoped.left, 1);
    expect(scoped.lines.last.attended, 1);
  });

  test('fast lecture date and time helpers match edge cases', () {
    expect(parseLectureDay('2026-08-12'), DateTime(2026, 8, 12));
    expect(parseLectureDay('2026-08-12_2'), DateTime(2026, 8, 12));
    expect(parseLectureDay('2024-02-29'), DateTime(2024, 2, 29));
    expect(parseLectureDay('2026-02-29'), isNull);
    expect(parseLectureDay('2026-13-01'), isNull);
    expect(parseLectureDay('not-a-date'), isNull);
    expect(formatIsoDay(DateTime(2026, 1, 5)), '2026-01-05');
    expect(lectureMinuteOfDay('9:20:00 AM'), 9 * 60 + 20);
    expect(lectureMinuteOfDay('12:05 PM'), 12 * 60 + 5);
    expect(lectureMinuteOfDay('12:05 AM'), 5);
    expect(shortLectureTime('9:20:00 AM'), '9:20 AM');
    expect(shortLectureTime('10:45 PM'), '10:45 PM');
  });

  test('large report indexes match reference results and benchmark fast', () {
    final report = _buildLargeReport();
    final end = report.termEndDay!;

    // Verify firstCountedDay matches runningAttendance even when earliest row is NU/NC.
    final withLeadingUnmarked = report.copyWith(
      lectures: [
        const WebLecture(
          date: '2026-06-01',
          subjectId: 1,
          time: '9:20:00 AM',
          status: 'NC',
        ),
        ...report.lectures,
      ],
    );
    final refFirst = runningAttendance(
      withLeadingUnmarked.lectures.map((l) => (l.day, l.status)),
    ).firstOrNull?.day;
    expect(withLeadingUnmarked.firstCountedDay, refFirst);
    expect(withLeadingUnmarked.firstRecordedDay, DateTime(2026, 6, 1));

    // Verify sortedLecturesBySubject matches naive sort for every subject.
    for (final s in report.subjects) {
      final expected =
          report.lectures.where((l) => l.subjectId == s.id).toList()
            ..sort((a, b) {
              final c = a.baseDate.compareTo(b.baseDate);
              return c != 0 ? c : a.minuteOfDay.compareTo(b.minuteOfDay);
            });
      expect(
        report.sortedLecturesBySubject[s.id]?.map((l) => l.key).toList(),
        expected.map((l) => l.key).toList(),
      );
    }

    // Verify buildFromBase equals Projection.build across scenarios.
    final swBase = Stopwatch()..start();
    final base = ProjectionBase.prepare(report: report, end: end)!;
    swBase.stop();

    final swScenario = Stopwatch()..start();
    for (var miss = 0; miss < 20; miss++) {
      final p = Projection.buildFromBase(
        base: base,
        target: 75,
        custom: CustomScenario(countMode: true, missCount: miss * 5),
      );
      expect(p.lines.length, 3);
    }
    swScenario.stop();

    final plan = AbsencePlan.range(
      report.lastRecordedDay!.add(const Duration(days: 5)),
      report.lastRecordedDay!.add(const Duration(days: 12)),
    );
    final swAbsence = Stopwatch()..start();
    final summary = AbsenceImpactSummary.build(
      report: report,
      end: end,
      plan: plan,
      overallTarget: 75,
      subjects: report.subjects,
      overallOnlyTarget: false,
    );
    swAbsence.stop();

    final ref = Projection.build(
      report: report,
      target: 75,
      end: end,
      custom: CustomScenario(countMode: true, missCount: 25),
    )!;
    final cached = Projection.buildFromBase(
      base: base,
      target: 75,
      custom: CustomScenario(countMode: true, missCount: 25),
    );
    expect(cached.attended, ref.attended);
    expect(cached.total, ref.total);
    expect(cached.left, ref.left);
    expect(cached.maxMiss, ref.maxMiss);
    expect(cached.lines.last.finalPct, closeTo(ref.lines.last.finalPct, 1e-9));
    expect(summary.subjects.length, 24);

    debugPrint(
      'PERF 3200 lectures / 24 subjects / 90d: '
      'prepare=${swBase.elapsedMilliseconds}ms, '
      '20x scenario=${swScenario.elapsedMilliseconds}ms, '
      'absence=${swAbsence.elapsedMilliseconds}ms',
    );
  });
}
