import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/platform/android/media_files.dart';

void main() {
  late Directory dir;
  late MediaFiles files;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('vm_media_');
    files = MediaFiles(Directory('${dir.path}/media'));
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('safe keys are accepted and unsafe ones refused', () {
    expect(MediaFiles.isSafeKey('proj/pic_1.jpg'), isTrue);
    expect(MediaFiles.isSafeKey('a/b/c.mp4'), isTrue);
    for (final bad in <String>['', '/abs', '../x', 'a/../b', 'a//b', 'a/./b', r'a\b', 'a:b', 'a\u0000b', 'a/']) {
      expect(MediaFiles.isSafeKey(bad), isFalse, reason: bad);
    }
  });

  test('an unsafe key never touches the disk', () async {
    expect(() => files.pathFor('../escape'), throwsArgumentError);
    await expectLater(files.put('../escape', Uint8List(1)), throwsArgumentError);
    expect(File('${dir.path}/escape').existsSync(), isFalse);
  });

  test('put, get, exists, size and delete', () async {
    await files.put('p/a.bin', Uint8List.fromList(<int>[1, 2, 3]));
    expect(await files.get('p/a.bin'), <int>[1, 2, 3]);
    expect(await files.exists('p/a.bin'), isTrue);
    expect(await files.sizeOf('p/a.bin'), 3);
    expect(files.pathFor('p/a.bin'), endsWith('/media/p/a.bin'));
    await files.delete('p/a.bin');
    expect(await files.get('p/a.bin'), isNull);
    expect(await files.sizeOf('p/a.bin'), 0);
    await files.delete('p/a.bin'); // deleting what is gone is fine
  });

  test('writing replaces and leaves no partial file behind', () async {
    await files.put('p/a.bin', Uint8List.fromList(<int>[1]));
    await files.put('p/a.bin', Uint8List.fromList(<int>[9, 9]));
    expect(await files.get('p/a.bin'), <int>[9, 9]);
    expect(await files.keys(), <String>['p/a.bin']);
  });

  test('keys can be listed by prefix, including nested ones', () async {
    await files.put('p1/a', Uint8List(1));
    await files.put('p1/sub/b', Uint8List(1));
    await files.put('p2/c', Uint8List(1));
    expect((await files.keys(prefix: 'p1/')).toList()..sort(), <String>['p1/a', 'p1/sub/b']);
    expect(await files.keys(prefix: 'zzz/'), isEmpty);
    expect(await files.keys(), hasLength(3));
  });

  test('an empty folder lists nothing', () async {
    expect(await files.keys(), isEmpty);
  });

  test('a leftover .part file is not listed', () async {
    await files.put('p/a', Uint8List(1));
    File('${files.pathFor('p/a')}.part').writeAsBytesSync(<int>[1]);
    expect(await files.keys(), <String>['p/a']);
  });
}
