import 'dart:io' show File;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show Uint8List, kIsWeb;
import 'package:flutter/services.dart' show PlatformException;

/// The largest report the app will read. A semester's is a few hundred KB, so
/// anything past this is some other PDF. Same limit as MainActivity's, for
/// reports opened from another app.
const int maxReportBytes = 25 * 1024 * 1024;

/// Opens the file picker for one attendance PDF and reads it.
///
/// Null when nothing was chosen. The size is checked before the file is read:
/// loading a film-sized PDF whole ran the phone out of memory and closed the
/// app.
///
/// Throws a [FormatException] with a message for the student.
Future<Uint8List?> pickReportPdf() async {
  final FilePickerResult? result;
  try {
    result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
      withData: kIsWeb,
    );
  } on PlatformException catch (error) {
    // A second tap while the picker is already opening.
    if (error.code == 'already_active') return null;
    rethrow;
  }
  final PlatformFile? file = result?.files.firstOrNull;
  if (file == null) return null;
  checkReportSize(file.size);

  final Uint8List? bytes = kIsWeb || file.path == null
      ? file.bytes
      : await File(file.path!).readAsBytes();
  if (bytes == null || bytes.isEmpty) {
    throw const FormatException('Could not read the selected PDF file.');
  }
  return bytes;
}

/// Refuses a file too big to be an attendance report.
void checkReportSize(int bytes) {
  if (bytes <= maxReportBytes) return;
  throw const FormatException(
    'This PDF is too large to be an attendance report. Choose the one '
    'downloaded from SAP.',
  );
}
