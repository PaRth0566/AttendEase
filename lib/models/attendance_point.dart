import '../utils/calculation_utils.dart';

class ProjPoint {
  final DateTime day;
  final double pct;
  const ProjPoint(this.day, this.pct);
}

/// Cumulative attendance after each day with present or absent lectures.
List<ProjPoint> runningAttendance(Iterable<(DateTime?, String)> records) {
  final days = <DateTime, ({int attended, int total})>{};
  for (final (day, status) in records) {
    if (day == null || (status != 'P' && status != 'A')) continue;
    final count = days[day] ?? (attended: 0, total: 0);
    days[day] = (
      attended: count.attended + (status == 'P' ? 1 : 0),
      total: count.total + 1,
    );
  }
  var attended = 0, total = 0;
  final points = <ProjPoint>[];
  for (final day in days.keys.toList()..sort()) {
    attended += days[day]!.attended;
    total += days[day]!.total;
    points.add(ProjPoint(day, calculatePercentage(attended, total)));
  }
  return points;
}
