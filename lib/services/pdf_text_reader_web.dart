import 'dart:typed_data';

import 'pdf_text_reader.dart' deferred as reader;

Future<String> readPdfText(Uint8List bytes) async {
  await reader.loadLibrary();
  return reader.readPdfText(bytes);
}
