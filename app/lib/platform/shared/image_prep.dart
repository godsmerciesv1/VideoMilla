import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:videomilla/core/errors/app_error.dart';

/// Reference-picture preparation (blueprint F122), pure Dart so it runs on Android and the web.
/// The picture is decoded, turned upright, shrunk so its longest side is at most [maxSide], and saved again
/// as a JPEG at quality 85. Saving it again drops the EXIF data (location, camera) on purpose.
Uint8List prepareReference(Uint8List raw, {int maxSide = 512}) => _reencode(raw, maxSide, 85);

/// A small preview of a picture, longest side [maxSide] (360 by default), for lists and the shot board.
Uint8List thumbnail(Uint8List raw, [int maxSide = 360]) => _reencode(raw, maxSide, 80);

Uint8List _reencode(Uint8List raw, int maxSide, int quality) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(raw);
  } on Object {
    decoded = null;
  }
  if (decoded == null) throw const AppError.invalidOutput(retriable: false, detail: 'unreadable_image');

  var image = img.bakeOrientation(decoded);
  final longest = math.max(image.width, image.height);
  if (longest > maxSide) {
    image = image.width >= image.height
        ? img.copyResize(image, width: maxSide, interpolation: img.Interpolation.average)
        : img.copyResize(image, height: maxSide, interpolation: img.Interpolation.average);
  }
  image.exif.clear();
  return Uint8List.fromList(img.encodeJpg(image, quality: quality));
}
