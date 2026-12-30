import 'dart:convert';
import 'dart:typed_data';

import 'package:videomilla/core/errors/app_error.dart';

/// The largest script file accepted (blueprint Section 5.1).
const int maxScriptFileBytes = 100 * 1024;

/// Reads an imported .txt script: UTF-8, or UTF-16 with a byte-order mark. Anything else, a file that is too
/// large, or a binary file renamed to .txt is refused.
String decodeScriptFile(Uint8List bytes) {
  const refused = AppError.invalidOutput(detail: 'unreadable_text_file');
  if (bytes.length > maxScriptFileBytes) throw refused;
  String text;
  if (bytes.length >= 2 && ((bytes[0] == 0xFF && bytes[1] == 0xFE) || (bytes[0] == 0xFE && bytes[1] == 0xFF))) {
    if (bytes.length.isOdd) throw refused;
    final little = bytes[0] == 0xFF;
    text = String.fromCharCodes(<int>[
      for (var i = 2; i + 1 < bytes.length; i += 2) little ? bytes[i] | (bytes[i + 1] << 8) : (bytes[i] << 8) | bytes[i + 1],
    ]);
  } else {
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      throw refused;
    }
    if (text.startsWith('\uFEFF')) text = text.substring(1);
  }
  if (text.contains('\u0000')) throw refused;
  return text;
}
