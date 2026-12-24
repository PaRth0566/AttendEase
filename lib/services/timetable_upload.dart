import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show Uint8List, visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:shared_preferences/shared_preferences.dart';

import '../database/db_helper.dart';
import '../database/subject_dao.dart';
import 'timetable_learner.dart';
import 'timetable_matcher.dart';
import 'timetable_memory.dart';
import 'timetable_photo_reader.dart';
import 'timetable_service.dart';

/// One lecture on an uploaded timetable, for the student to check.
class DraftLecture {
  DraftLecture({
    required this.minute,
    required this.label,
    required this.subject,
    this.printed,
    this.misprint = false,
    this.unseen = false,
    this.added = false,
  });

  final int minute;

  /// The name on the timetable.
  final String label;

  /// The SAP subject it will be saved as; null while there is none to match.
  String? subject;

  /// What the timetable has here, when SAP keeps showing [subject] instead.
  String? printed;

  /// The timetable contradicts itself here.
  bool misprint;

  /// [subject] was worked out from when it is taught on other days, under a
  /// name that doesn't match, and SAP has yet to show it here.
  bool unseen;

  /// Not found on the timetable, though SAP keeps showing it.
  bool added;

  bool get needsLook =>
      subject == null || printed != null || misprint || unseen || added;
}

/// An uploaded timetable, read and matched but not saved.
class TimetableDraft {
  TimetableDraft({
    required this.semester,
    required this.days,
    required this.subjects,
    required this.since,
  });

  final int semester;
  final Map<int, List<DraftLecture>> days;

  /// Everything the semester's reports hold, to choose from.
  final List<String> subjects;
  final String since;

  int get needingLook =>
      days.values.expand((day) => day).where((l) => l.needsLook).length;

  /// Builds the draft from what was read and what SAP has recorded.
  factory TimetableDraft.from(
    ReadTimetable read, {
    required int semester,
    required List<String> subjects,
    required List<Map<String, String>> records,
  }) {
    final matched = matchSubjects(
      {
        for (final MapEntry(key: day, value: lectures) in read.days.entries)
          day: DayPlan(
            since: read.since,
            slots: [
              for (final l in lectures) PlannedLecture(l.label, null, l.minute),
            ],
          ),
      },
      subjects: subjects,
      records: records,
    );
    final current = TimetableLearner.settledSlots([
      for (final r in records)
        if (r['date']!.split('_').first.compareTo(read.since) > 0) r,
    ]);
    var last = read.since;
    for (final r in records) {
      final date = r['date']!.split('_').first;
      if (date.compareTo(last) > 0) last = date;
    }
    return TimetableDraft(
      semester: semester,
      subjects: subjects,
      // Whatever SAP has by now is settled on the review page. Only what comes
      // after it can call the timetable into question.
      since: last,
      days: {
        for (final MapEntry(key: day, value: lectures) in read.days.entries)
          day: _withMissed(current[day] ?? const [], [
            for (final l in lectures)
              () {
                final subject = matched[l.label];
                final sap = [
                  for (final s in current[day] ?? const <InferredSlot>[])
                    if ((s.minute - l.minute).abs() < 30) s.subject,
                ];
                final differs = sap.length == 1 && sap.single != subject;
                final seenHere = records.any(
                  (r) =>
                      r['subject'] == subject &&
                      DateTime.parse(r['date']!.split('_').first).weekday ==
                          day &&
                      (clockMinutes(r['time']!) - l.minute).abs() < 30,
                );
                return DraftLecture(
                  minute: l.minute,
                  label: l.label,
                  subject: differs ? sap.single : subject,
                  printed: differs ? l.label : null,
                  misprint: l.unsure && !differs && sap.isEmpty,
                  unseen:
                      subject != null &&
                      !differs &&
                      !seenHere &&
                      nameLikeness(l.label, subject) < 0.6,
                );
              }(),
          ]),
      },
    );
  }

  /// [lectures] and whatever SAP has in a period the page left empty: a cell
  /// that couldn't be read looks the same as a free one.
  static List<DraftLecture> _withMissed(
    List<InferredSlot> sap,
    List<DraftLecture> lectures,
  ) => [
    ...lectures,
    for (final s in sap)
      if (!lectures.any((l) => (l.minute - s.minute).abs() < 30) &&
          sap.where((o) => o.subject == s.subject).length >
              lectures.where((l) => l.subject == s.subject).length)
        DraftLecture(
          minute: s.minute,
          label: s.subject,
          subject: s.subject,
          added: true,
        ),
  ]..sort((a, b) => a.minute.compareTo(b.minute));

  Map<int, DayPlan> get plans => {
    for (final MapEntry(key: day, value: lectures) in days.entries)
      day: DayPlan(
        since: since,
        uploaded: true,
        slots: [
          for (final l in lectures)
            PlannedLecture(
              l.printed == null ? l.label : l.subject!,
              l.subject,
              l.minute,
            ),
        ],
      ),
  };
}

/// Reads a timetable out of a photo or PDF, on this phone.
class TimetableUpload {
  const TimetableUpload();

  static const _channel = MethodChannel('com.parthm.attendease/timetable_ocr');

  static const fileTypes = [
    'jpg',
    'jpeg',
    'png',
    'webp',
    'heic',
    'heif',
    'pdf',
  ];

  /// Android refuses photos much larger than this anyway.
  static const _maxBytes = 25 * 1024 * 1024;

  /// The file the student picks, or null when they back out.
  Future<Uint8List?> pick() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: fileTypes,
      withData: true,
    );
    final file = result?.files.firstOrNull;
    if (file == null) return null;
    final bytes = file.bytes;
    if (bytes == null) {
      throw const FormatException('That file couldn\'t be opened.');
    }
    if (bytes.length > _maxBytes) {
      throw const FormatException(
        'That file is too big. Try a screenshot of it.',
      );
    }
    return bytes;
  }

  /// Throws a [FormatException] with a message for the student when there is
  /// no timetable to be found.
  Future<TimetableDraft> read(Uint8List bytes) async {
    // Upright first; a photo taken sideways without saying so reads as noise.
    for (final turn in const [0, 90, 270, 180]) {
      final List<Object?>? pages;
      try {
        pages = await _channel.invokeMethod<List<Object?>>('readWords', {
          'bytes': bytes,
          'turn': turn,
        });
      } on Exception {
        throw const FormatException(
          'That file couldn\'t be read. Try a clear photo or a screenshot.',
        );
      }
      for (final page in pages ?? const <Object?>[]) {
        final read = readTimetable(wordsFrom(page! as List<Object?>));
        if (read != null) return _draft(read);
      }
    }
    throw const FormatException(
      'No timetable found in that file. Make sure the days and times are '
      'visible, and hold the phone straight above the page.',
    );
  }

  @visibleForTesting
  static List<OcrWord> wordsFrom(List<Object?> page) => [
    for (final w in page.cast<Map<Object?, Object?>>())
      OcrWord(
        w['t']! as String,
        (w['l']! as num).toDouble(),
        (w['u']! as num).toDouble(),
        (w['r']! as num).toDouble(),
        (w['d']! as num).toDouble(),
      ),
  ];

  Future<TimetableDraft> _draft(ReadTimetable read) async {
    final prefs = await SharedPreferences.getInstance();
    final semester = prefs.getInt('semester') ?? 1;
    final db = await DBHelper.instance.database;
    final subjects = await SubjectDao().getSubjectsBySemester(semester);
    return TimetableDraft.from(
      read,
      semester: semester,
      subjects: [for (final s in subjects) s.name],
      records: await TimetableService.recordedLectures(db, semester),
    );
  }

  Future<void> save(TimetableDraft draft) =>
      const TimetableService().saveUpload(draft.semester, draft.plans);
}
