// The lecture rows of a real SAP report from the first six weeks of a
// semester, with the timetable the college later put up. Marks are left out:
// every lecture that took place is 'P', and only 'NU' rows are kept as they
// were, because the timetable learner reads those two differently from 'NC'.

const cc = 'Cloud Computing DIV D';
const cis = 'Cryptography& Information Security DIV D';
const ai = 'Artificial Intelligence DIV D';
const or = 'Operation Research DIV D';
const iot = 'Internet Of Things DIV D';
const ccPrac = 'Cloud Computing Practical';
const prac11 = 'Computer Science Practical XI';
const prac12 = 'Computer Science Practical XII';
const prac13 = 'Computer Science Practical XIII';

/// date -> its lectures in the report's order. A trailing `?` is an NU row.
const _days = <String, List<(String, String)>>{
  '2026-11-16': [(cc, '7:00:01 AM'), (cc, '8:00:01 AM'), (cis, '9:00:01 AM'), (ai, '9:20:01 AM')],
  '2026-11-17': [(cis, '7:00:01 AM'), (cis, '8:00:01 AM'), (ai, '9:20:01 AM')],
  '2026-11-18': [(ai, '7:00:01 AM')],
  '2026-11-19': [(or, '7:00:01 AM'), (or, '8:00:01 AM')],
  '2026-11-20': [(iot, '7:00:01 AM'), (cc, '7:00:01 AM')],
  '2026-11-21': [(iot, '7:00:01 AM'), (iot, '8:00:01 AM')],
  '2026-11-23': [(cc, '7:00:01 AM'), (cc, '8:00:01 AM'), (ai, '9:20:01 AM'), (prac12, '11:00:01 AM'), (prac12, '12:00:01 PM')],
  '2026-11-25': [(ai, '7:00:01 AM'), (ai, '9:20:01 AM?'), (ccPrac, '9:20:01 AM'), (ccPrac, '10:20:01 AM'), (prac13, '11:30:01 AM'), (prac13, '12:30:01 PM')],
  '2026-11-26': [(or, '7:00:01 AM'), (or, '8:00:01 AM')],
  '2026-11-27': [(cc, '7:00:01 AM'), (cis, '8:00:01 AM')],
  '2026-11-28': [(iot, '7:00:01 AM'), (iot, '8:00:01 AM')],
  '2026-11-30': [(cc, '7:00:01 AM'), (cc, '8:00:01 AM'), (ai, '9:20:01 AM'), (prac12, '11:00:01 AM'), (prac12, '12:00:01 PM')],
  '2026-12-01': [(cis, '7:00:01 AM'), (cis, '8:00:01 AM'), (iot, '9:20:01 AM')],
  '2026-12-02': [(ai, '7:00:01 AM'), (ai, '8:00:01 AM'), (ccPrac, '9:20:01 AM'), (ccPrac, '10:20:01 AM'), (prac13, '11:30:01 AM'), (prac13, '12:30:01 PM')],
  '2026-12-03': [(or, '7:00:01 AM'), (or, '8:00:01 AM')],
  '2026-12-04': [(cc, '7:00:01 AM'), (cis, '8:00:01 AM')],
  '2026-12-05': [(iot, '7:00:01 AM'), (iot, '8:00:01 AM')],
  '2026-12-07': [(cc, '7:00:01 AM'), (cc, '8:00:01 AM'), (ai, '9:20:01 AM'), (prac12, '11:00:01 AM'), (prac12, '12:00:01 PM')],
  '2026-12-08': [(cis, '7:00:01 AM'), (cis, '8:00:01 AM'), (iot, '9:20:01 AM'), (prac11, '11:00:01 AM'), (prac11, '12:00:01 PM')],
  '2026-12-09': [(ai, '7:00:01 AM'), (ai, '8:00:01 AM'), (ccPrac, '9:20:01 AM'), (ccPrac, '10:20:01 AM'), (prac13, '11:30:01 AM'), (prac13, '12:30:01 PM')],
  '2026-12-10': [(or, '7:00:01 AM'), (or, '8:00:01 AM')],
  '2026-12-11': [(cc, '7:00:01 AM'), (cis, '8:00:01 AM')],
  '2026-12-14': [(cc, '7:00:01 AM'), (cc, '8:00:01 AM'), (ai, '9:20:01 AM'), (prac12, '11:00:01 AM'), (prac12, '12:00:01 PM')],
  '2026-12-15': [(cis, '7:00:01 AM'), (cis, '8:00:01 AM'), (prac11, '11:00:01 AM'), (prac11, '12:00:01 PM')],
  '2026-12-16': [(ai, '7:00:01 AM'), (ai, '8:00:01 AM'), (ccPrac, '9:20:01 AM'), (ccPrac, '10:20:01 AM'), (prac13, '11:30:01 AM'), (prac13, '12:30:01 PM')],
  '2026-12-17': [(or, '7:00:01 AM'), (or, '8:00:01 AM')],
  '2026-12-18': [(cc, '7:00:01 AM'), (cis, '8:00:01 AM')],
  '2026-12-19': [(iot, '7:00:01 AM'), (iot, '8:00:01 AM')],
  '2026-12-21': [(cc, '7:00:01 AM'), (cc, '8:00:01 AM'), (ai, '9:20:01 AM'), (prac12, '11:00:01 AM'), (prac12, '12:00:01 PM')],
  '2026-12-22': [(cis, '7:00:01 AM'), (cis, '8:00:01 AM'), (iot, '9:20:01 AM'), (prac11, '11:00:01 AM'), (prac11, '12:00:01 PM')],
  '2026-12-23': [(cc, '8:00:01 AM?'), (ccPrac, '9:20:01 AM?'), (ccPrac, '10:20:01 AM?'), (prac13, '11:30:01 AM'), (prac13, '12:30:01 PM')],
};

/// The rows as the parser emits them, `_2` suffixes included.
final List<Map<String, String>> semesterStartReport = [
  for (final MapEntry(key: date, value: lectures) in _days.entries)
    for (final (i, (subject, time)) in lectures.indexed)
      {
        'date': switch (lectures.take(i).where((l) => l.$1 == subject).length) {
          0 => date,
          final n => '${date}_${n + 1}',
        },
        'subject': subject,
        'time': time.replaceAll('?', ''),
        'status': time.endsWith('?') ? 'NU' : 'P',
      },
];

/// The college's printed timetable in the report's own subject names. The
/// print has Tuesday 9:20 as "Major I (T) (AJ)", but AJ teaches Major III and
/// SAP records Major III there, so that slot is Internet of Things.
const collegeTimetable = <int, List<String>>{
  DateTime.monday: [cc, cc, ai, prac12, prac12],
  DateTime.tuesday: [cis, cis, iot, prac11, prac11],
  DateTime.wednesday: [ai, ai, ccPrac, ccPrac, prac13, prac13],
  DateTime.thursday: [or, or],
  DateTime.friday: [cc, cis],
  DateTime.saturday: [iot, iot],
};

/// How many lectures of the week [learned] gets wrong: missing plus extra.
int timetableErrors(Map<int, List<String>> learned) {
  var errors = 0;
  for (var day = 1; day <= 7; day++) {
    final want = [...?collegeTimetable[day]];
    for (final subject in learned[day] ?? const <String>[]) {
      if (!want.remove(subject)) errors++;
    }
    errors += want.length;
  }
  return errors;
}
