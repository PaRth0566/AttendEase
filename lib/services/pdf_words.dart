import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/painting.dart'
    show Color, FontWeight, Offset, TextPainter, TextSpan, TextStyle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// One piece of the student's own text, as it is to appear.
typedef PdfWords = ({
  String text,
  double size,
  PdfColor color,

  /// How wide it may get before it wraps.
  double width,
});

/// Text the student wrote, in whatever script they wrote it.
///
/// The document's font has Latin letters only, and the pdf package cannot shape
/// scripts whose letters join or change places, so a subject called गणित or
/// 🧪 Lab came out as a row of crossed boxes. The phone can draw both. Such text
/// is drawn by it and put in as a picture; the rest stays real text, which can be
/// searched and copied.
class PdfWordBook {
  const PdfWordBook._(this._pictures);

  /// Draws nothing itself: every text is left to the document's font.
  static const PdfWordBook plain = PdfWordBook._({});

  final Map<PdfWords, ({pw.ImageProvider image, double width, double height})>
  _pictures;

  /// Sharp when printed.
  static const double _scale = 4;

  /// Draws whichever of [words] [font] has no letters for.
  static Future<PdfWordBook> of(Iterable<PdfWords> words, ByteData font) async {
    final Map<int, int> letters = TtfParser(font).charToGlyphIndexMap;
    final pictures =
        <PdfWords, ({pw.ImageProvider image, double width, double height})>{};
    for (final PdfWords words in words.toSet()) {
      if (words.text.runes.every(letters.containsKey)) continue;
      try {
        pictures[words] = await _draw(words);
      } catch (error) {
        // Boxes are better than no report.
        debugPrint('[Report] could not draw a name: $error');
      }
    }
    return PdfWordBook._(pictures);
  }

  static Future<({pw.ImageProvider image, double width, double height})> _draw(
    PdfWords words,
  ) async {
    final painter = TextPainter(
      text: TextSpan(
        text: words.text,
        style: TextStyle(
          fontFamily: 'Inter',
          fontWeight: FontWeight.w600,
          fontSize: words.size,
          height: 1.25,
          color: Color(words.color.toInt()),
        ),
      ),
      textDirection: ui.TextDirection.ltr,
      maxLines: 2,
      ellipsis: '…',
    )..layout(maxWidth: words.width);
    final recorder = ui.PictureRecorder();
    painter.paint(ui.Canvas(recorder)..scale(_scale), Offset.zero);
    final ui.Picture picture = recorder.endRecording();
    final double width = painter.width, height = painter.height;
    painter.dispose();
    final ui.Image image = await picture.toImage(
      (width * _scale).ceil(),
      (height * _scale).ceil(),
    );
    picture.dispose();
    final ByteData? png = await image.toByteData(
      format: ui.ImageByteFormat.png,
    );
    image.dispose();
    return (
      image: pw.MemoryImage(png!.buffer.asUint8List()),
      width: width,
      height: height,
    );
  }

  pw.Widget show(PdfWords words) {
    final picture = _pictures[words];
    if (picture == null) {
      return pw.Text(
        words.text,
        maxLines: 2,
        style: pw.TextStyle(
          fontSize: words.size,
          color: words.color,
          fontWeight: pw.FontWeight.bold,
        ),
      );
    }
    return pw.Align(
      alignment: pw.Alignment.centerLeft,
      widthFactor: 1,
      heightFactor: 1,
      child: pw.Image(
        picture.image,
        width: picture.width,
        height: picture.height,
      ),
    );
  }
}
