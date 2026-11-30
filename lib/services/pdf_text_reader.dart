import 'package:flutter/foundation.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

Future<String> readPdfText(Uint8List bytes) async {
  final document = PdfDocument(inputBytes: bytes);
  try {
    final extractor = PdfTextExtractor(document);
    final text = StringBuffer();
    for (var page = 0; page < document.pages.count; page++) {
      try {
        text.write(
          extractor.extractText(startPageIndex: page, endPageIndex: page),
        );
        text.write(' ');
      } catch (error) {
        debugPrint('[Parser] extractText failed on page $page: $error');
      }
    }
    return text.toString();
  } finally {
    document.dispose();
  }
}
