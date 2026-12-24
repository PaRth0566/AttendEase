import 'timetable_learner.dart';
import 'timetable_memory.dart';
import 'timetable_photo_reader.dart' show editDistance;

/// Works out which of SAP's subjects each lecture on an uploaded timetable is.
///
/// The two rarely agree on names: the college prints "Cryptography and Network
/// Security" where SAP has "Cryptography& Information Security DIV D", and a
/// practical printed as "Artificial Intelligence" is "Computer Science
/// Practical XI" in the reports. So a name counts for what it can, and the
/// rest comes from when lectures happen: whatever SAP keeps recording on
/// Tuesday at 11:00 is what the timetable has there.

const _fillers = {'and', 'of', 'the', 'in', 'with', 'for', 'to', 'a', 'an'};
const _practicalWords = {
  'practical', 'practicals', 'prac', 'lab', 'laboratory', 'tutorial', //
};

List<String> _words(String name) => name
    .toLowerCase()
    .replaceAll(RegExp(r'\bdiv(?:ision)?\s*[a-z]\b'), ' ')
    .split(RegExp('[^a-z0-9+#]+'))
    .where((w) => w.isNotEmpty)
    .toList();

bool isPracticalName(String name) => _words(name).any(_practicalWords.contains);

/// From 0, nothing in common, to 1, the same subject.
double nameLikeness(String a, String b) {
  final all = [_words(a), _words(b)];
  final [x, y] = [
    for (final words in all)
      [
        for (final w in words)
          if (!_fillers.contains(w) && !_practicalWords.contains(w)) w,
      ],
  ];
  if (x.isEmpty || y.isEmpty) return 0;

  // "IoT", "AI", "DBMS".
  bool initialsOf(List<String> short, List<String> long) =>
      short.length == 1 &&
      short.single.length >= 2 &&
      long.length >= 2 &&
      long.map((w) => w[0]).join() == short.single;
  for (final (short, long) in [(x, y), (y, x)]) {
    final full = [
      for (final w in identical(long, y) ? all[1] : all[0])
        if (!_practicalWords.contains(w)) w,
    ];
    if (initialsOf(short, long) || initialsOf(short, full)) return 0.95;
  }

  final left = [...y];
  var shared = 0;
  for (final w in x) {
    final i = left.indexWhere((o) => _sameWord(w, o));
    if (i < 0) continue;
    left.removeAt(i);
    shared++;
  }
  return 2 * shared / (x.length + y.length);
}

/// The same word, a cut-off one ("Comp" for "Computing"), or a misread one.
bool _sameWord(String a, String b) {
  if (a == b) return true;
  final (short, long) = a.length < b.length ? (a, b) : (b, a);
  if (short.length >= 4 && long.startsWith(short)) return true;
  return short.length >= 5 && editDistance(a, b) <= long.length ~/ 5 + 1;
}

/// One name on an uploaded timetable and every place it stands.
class _Label {
  _Label(this.name) : practical = isPracticalName(name);
  final String name;
  final bool practical;
  final List<(int day, int minute)> slots = [];
}

/// Label → SAP subject, for the lectures of [plans] that have none yet.
///
/// [records] are in the learner's shape. Those from before a plan took effect
/// don't count for it.
Map<String, String> matchSubjects(
  Map<int, DayPlan> plans, {
  required List<String> subjects,
  required List<Map<String, String>> records,
}) {
  final labels = <String, _Label>{};
  final taken = <String>{};
  for (final MapEntry(key: day, value: plan) in plans.entries) {
    for (final p in plan.slots) {
      if (p.subject case final subject?) {
        taken.add(subjectKey(subject));
      } else {
        final label = labels.putIfAbsent(p.label, () => _Label(p.label));
        if (p.minute case final minute?) label.slots.add((day, minute));
      }
    }
  }
  if (labels.isEmpty) return const {};

  // weekday → date → what SAP has, and when.
  final taught = <int, Map<String, List<(int, String)>>>{};
  final weekdays = <String, int>{};
  for (final r in records) {
    if (r['status'] == 'NC') continue;
    final date = r['date']!.split('_').first;
    final day = weekdays.putIfAbsent(date, () => DateTime.parse(date).weekday);
    if (date.compareTo(plans[day]?.since ?? '') <= 0) continue;
    ((taught[day] ??= {})[date] ??= []).add((
      clockMinutes(r['time']!),
      subjectKey(r['subject']!),
    ));
  }

  // Some colleges record a practical under the subject itself.
  final namesPracticals = subjects.any(isPracticalName);
  final pairs = <({double score, String label, String subject, bool shared})>[];
  for (final label in labels.values) {
    for (final subject in subjects) {
      final sameKind = isPracticalName(subject) == label.practical;
      if (!sameKind && (namesPracticals || !label.practical)) continue;
      final key = subjectKey(subject);
      var chances = 0;
      var hits = 0;
      for (final (day, minute) in label.slots) {
        for (final lectures in (taught[day] ?? const {}).values) {
          chances++;
          if (lectures.any((l) => l.$2 == key && (l.$1 - minute).abs() < 30)) {
            hits++;
          }
        }
      }
      final name = nameLikeness(label.name, subject);
      final time = chances == 0 ? 0.0 : hits / chances;
      // A name alone has to be close. Times alone have to repeat, since one
      // lecture could be a substitute's.
      final repeats = time >= 0.4 && hits >= 2;
      final fits = sameKind
          ? name >= 0.6 || (name >= 0.4 && hits > 0) || repeats
          : name >= 0.6 && repeats;
      if (fits) {
        pairs.add((
          score: name + time, label: label.name, subject: subject, //
          shared: !sameKind,
        ));
      }
    }
  }
  pairs.sort((a, b) => b.score.compareTo(a.score));
  final matched = <String, String>{};
  for (final p in pairs) {
    if (matched.containsKey(p.label)) continue;
    if (!p.shared && !taken.add(subjectKey(p.subject))) continue;
    matched[p.label] = p.subject;
  }
  return matched;
}
