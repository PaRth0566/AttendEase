import 'package:attend_ease/services/timetable_photo_reader.dart';

/// The college's printed timetable for the semester in
/// `semester_start_report.dart`, as words with their places on the photo.
/// Teachers' names are left out of the list of papers; their initials stay,
/// since the reader uses them to spot a misprint.
final List<OcrWord> printedTimetable = [
  ..._line(143, [(304, 'Computer Science')]),
  ..._line(161, [(273, 'With effective from 23.11.2026')]),
  ..._line(177, [(20, 'CLASS : T.Y.B.Sc.'), (264, 'Room No.'), (387, '934'), (637, 'DIVISION -C')]),
  ..._line(196, [
    (54, 'TIME'), (158, 'MONDAY'), (258, 'TUESDAY'), (353, 'WEDNESDAY'), //
    (453, 'THURSDAY'), (557, 'FRIDAY'), (639, 'SATURDAY'),
  ]),
  ..._line(213, [(45, '7.00 a.m.')]),
  ..._line(222, [
    (157, 'Elective (T)'), (462, 'Minor (T)'), (550, 'Elective (T)'), (641, 'Major III (T)'), //
  ]),
  ..._line(231, [(67, 'to'), (243, 'Major II (T) (ZM)'), (353, 'Major I (T) (NJ)')]),
  ..._line(240, [(175, '(OM)'), (479, '(AJ)'), (566, '(OM)'), (662, '(AJ)')]),
  ..._line(249, [(47, '8.00 a.m.')]),
  ..._line(266, [(47, '8.00 a.m.')]),
  ..._line(274, [
    (158, 'Elective (T)'), (462, 'Minor (T)'), (548, 'Major II (T)'), (641, 'Major III (T)'), //
  ]),
  ..._line(283, [(67, 'to'), (243, 'Major II (T) (ZM)')]),
  ..._line(292, [(175, '(OM)'), (479, '(AJ)'), (566, '(ZM)'), (662, '(AJ)')]),
  ..._line(300, [(47, '9.00 a.m.'), (353, 'Major I (T) (NJ)')]),
  ..._line(318, [(47, '9.20 a.m.')]),
  ..._line(327, [(160, 'Major I (T)'), (355, 'Elective (P) (OM)')]),
  ..._line(335, [(67, 'to'), (249, 'Major I (T) (AJ)')]),
  ..._line(344, [(178, '(NJ)'), (386, '(ZM)')]),
  ..._line(352, [(44, '10.20 a.m.')]),
  ..._line(368, [(44, '10.20 a.m.')]),
  ..._line(377, [(355, 'Elective (P) (OM)')]),
  ..._line(386, [(70, 'to')]),
  ..._line(394, [(386, '(ZM)')]),
  ..._line(402, [(45, '11.20 a.m.')]),
  // This row's times run back over the one before it, as printed.
  ..._line(419, [(46, '11.00 a.m.'), (364, '11.30 to 1.30')]),
  ..._line(436, [
    (71, 'to'), (156, 'Major III (P) (AJ'), (243, 'Major I(P) (NJ) (OM)'), (357, 'Major II (P) (ZM)'), //
  ]),
  ..._line(453, [(46, '01.00 p.m.'), (182, ')(OM)'), (388, '(AS)')]),
  ..._line(487, [(60, 'Paper'), (163, 'Paper Title'), (300, 'Teacher Name')]),
  ..._line(519, [(153, 'Artificial'), (256, 'Teacher'), (357, 'Practical :')]),
  ..._line(535, [(62, 'Major I'), (153, 'Intelligence'), (284, '(NJ)'), (384, '(AS)')]),
  ..._line(552, [(153, 'Cryptography')]),
  ..._line(567, [(153, 'and Network'), (357, 'Practical :')]),
  ..._line(583, [(60, 'Major II'), (153, 'Security'), (250, 'Teacher'), (384, '(AS)')]),
  ..._line(616, [(155, 'Internet of'), (256, 'Teacher'), (357, 'Practical :')]),
  ..._line(631, [(60, 'Major III'), (155, 'Things'), (284, '(AJ)'), (384, '(OM)')]),
  ..._line(647, [(155, 'Cloud'), (372, 'Teacher')]),
  ..._line(663, [(62, 'Elective'), (155, 'Computing'), (250, 'Teacher')]),
  ..._line(679, [(172, 'Operation'), (256, 'Teacher')]),
  ..._line(695, [(66, 'Minor'), (174, 'Research'), (284, '(AJ)')]),
];

List<OcrWord> _line(double y, List<(double, String)> cells) => [
  for (final (left, text) in cells) ...wordsAt(left, y, text),
];

/// [text] set in type about 5 pixels wide and 12 high, starting at [left].
List<OcrWord> wordsAt(double left, double y, String text) {
  final out = <OcrWord>[];
  var x = left;
  for (final word in text.split(' ')) {
    final width = word.length * 5.0;
    out.add(OcrWord(word, x, y - 6, x + width, y + 6));
    x += width + 4;
  }
  return out;
}
