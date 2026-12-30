import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/platform/shared/app_assets.dart';
import 'package:videomilla/platform/shared/text_file.dart';
import 'package:videomilla/sound_preview.dart';
import 'package:videomilla/widgets/preview_player.dart';

class _Bundle extends CachingAssetBundle {
  _Bundle(this.text);
  final String text;
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(Uint8List.fromList(utf8.encode(text)));
}

class _Player implements PreviewPlayer {
  _Player(this.log, this.name);
  final List<String> log;
  final String name;
  @override
  final ValueNotifier<PreviewState> state = ValueNotifier<PreviewState>(const PreviewState());
  @override
  Future<void> initialize() async {}
  @override
  Widget buildView(BuildContext context) => const SizedBox.shrink();
  @override
  Future<void> play() async => log.add('play $name');
  @override
  Future<void> pause() async {}
  @override
  Future<void> seekTo(Duration position) async {}
  @override
  Future<void> dispose() async => log.add('dispose $name');
}

void main() {
  group('an imported script file', () {
    Uint8List b(List<int> v) => Uint8List.fromList(v);
    final refused = throwsA(isA<AppError>());

    test('UTF-8, with or without a mark', () {
      expect(decodeScriptFile(b(utf8.encode('Héllo'))), 'Héllo');
      expect(decodeScriptFile(b(<int>[0xEF, 0xBB, 0xBF, 0x41])), 'A');
    });
    test('UTF-16 in either byte order', () {
      expect(decodeScriptFile(b(<int>[0xFF, 0xFE, 0x41, 0x00])), 'A');
      expect(decodeScriptFile(b(<int>[0xFE, 0xFF, 0x00, 0x41])), 'A');
    });
    test('refuses binary, invalid and oversized files', () {
      expect(() => decodeScriptFile(b(<int>[0x89, 0x50, 0xFF, 0x00])), refused);
      expect(() => decodeScriptFile(b(<int>[0x41, 0x00, 0x41])), refused);
      expect(() => decodeScriptFile(Uint8List(maxScriptFileBytes + 1)), refused);
    });
  });

  group('bundled styles', () {
    test('reads the style that was asked for', () async {
      final bundle = _Bundle('{"styles":[{"id":"comic","name":"Comic Book","styleText":"bold"}]}');
      expect((await loadStyle(StyleId.comic, bundle: bundle)).styleText, 'bold');
    });
    test('falls back to a plain style while the file does not exist', () async {
      final style = await loadStyle(StyleId.watercolor, bundle: _Bundle('not json'));
      expect(style.id, StyleId.watercolor);
      expect(style.styleText, isEmpty);
    });
  });

  test('fetching text refuses anything but a success', () async {
    expect(await fetchText(Uri.parse('https://x.test/a'), client: MockClient((r) async => http.Response('[]', 200))), '[]');
    await expectLater(fetchText(Uri.parse('https://x.test/a'), client: MockClient((r) async => http.Response('no', 404))), throwsStateError);
  });

  test('a new sound preview stops the one before', () async {
    final log = <String>[];
    var n = 0;
    final preview = SoundPreview((ref) async => Uri.parse('file:///$ref'), createPlayer: (uri) => _Player(log, '${n++}'));
    await preview.play('a');
    await preview.play('b');
    await preview.stop();
    expect(log, <String>['play 0', 'dispose 0', 'play 1', 'dispose 1']);
  });
}
