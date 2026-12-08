import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/platform/shared/image_prep.dart';

Uint8List _png(int w, int h) {
  final image = img.Image(width: w, height: h);
  img.fill(image, color: img.ColorRgb8(200, 30, 30));
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  group('prepareReference', () {
    test('a wide picture is shrunk so its longest side is 512 and saved as a JPEG', () {
      final out = prepareReference(_png(1000, 600));
      final decoded = img.decodeJpg(out)!;
      expect(decoded.width, 512);
      expect(decoded.height, inInclusiveRange(306, 308));
    });

    test('a tall picture is limited by its height', () {
      final decoded = img.decodeJpg(prepareReference(_png(600, 1200)))!;
      expect(decoded.height, 512);
      expect(decoded.width, inInclusiveRange(255, 257));
    });

    test('a small picture is not enlarged', () {
      final decoded = img.decodeJpg(prepareReference(_png(64, 64)))!;
      expect(decoded.width, 64);
      expect(decoded.height, 64);
    });

    test('metadata is dropped: a picture carrying camera data comes out without it', () {
      final image = img.Image(width: 100, height: 100);
      img.fill(image, color: img.ColorRgb8(10, 10, 10));
      image.exif.imageIfd.make = 'TestPhone';
      final withExif = Uint8List.fromList(img.encodeJpg(image));
      expect(img.decodeJpg(withExif)!.exif.imageIfd.hasMake, isTrue); // the input really carried it
      expect(img.decodeJpg(prepareReference(withExif))!.exif.imageIfd.hasMake, isFalse);
    });

    test('bytes that are not a picture are refused, not passed on', () {
      expect(
        () => prepareReference(Uint8List.fromList(<int>[1, 2, 3, 4])),
        throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'unreadable_image')),
      );
    });
  });

  group('thumbnail', () {
    test('is 360 on its longest side by default, or the size asked for', () {
      expect(img.decodeJpg(thumbnail(_png(1000, 500)))!.width, 360);
      expect(img.decodeJpg(thumbnail(_png(1000, 500), 100))!.width, 100);
    });
  });
}
