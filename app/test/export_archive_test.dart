import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/platform/shared/export_archive.dart';

void main() {
  final project = Project(id: 'p1', title: 'The Lantern', createdAt: DateTime.utc(2026), updatedAt: DateTime.utc(2026));
  Uint8List b(int n) => Uint8List.fromList(<int>[n, n, n]);

  test('only approved shots are exported, in shot order, with their audio and a script', () async {
    final media = <String, Uint8List>{'img/a.jpg': b(1), 'img/b.png': b(2), 'aud/a.mp3': b(3), 'aud/l1.wav': b(4), 'img/c.jpg': b(5)};
    final shots = <Shot>[
      const Shot(id: 'b', sceneId: 's', order: 1, durationMs: 4000, visual: 'v', narration: 'Second.', approved: true, imagePath: 'img/b.png'),
      const Shot(id: 'a', sceneId: 's', order: 0, durationMs: 4000, visual: 'v', narration: 'First.', approved: true, imagePath: 'img/a.jpg', narrationAudioPath: 'aud/a.mp3', lines: <SpeakerLine>[SpeakerLine(characterId: 'mara', text: 'Hi!', audioPath: 'aud/l1.wav')]),
      const Shot(id: 'c', sceneId: 's', order: 2, durationMs: 4000, visual: 'v', imagePath: 'img/c.jpg'), // not approved
    ];
    final bytes = await buildExportArchive(project: project, shots: shots, readMedia: (ref) async => media[ref]);
    final zip = ZipDecoder().decodeBytes(bytes);
    final names = zip.files.map((f) => f.name).toList();
    expect(names, <String>['shot_01.jpg', 'shot_01_narration.mp3', 'shot_01_line_1.wav', 'shot_02.png', 'script.txt']);
    final script = String.fromCharCodes(zip.findFile('script.txt')!.content as List<int>);
    expect(script, contains('The Lantern'));
    expect(script, contains('First.'));
    expect(script, contains('mara: Hi!'));
    expect(script, isNot(contains('Third')));
    expect(zip.findFile('shot_01.jpg')!.content, <int>[1, 1, 1]);
  });

  test('a missing or empty media file is skipped, and a project with nothing approved still gives a script', () async {
    final shots = <Shot>[const Shot(id: 'a', sceneId: 's', order: 0, durationMs: 4000, visual: 'v', approved: true, imagePath: 'gone.jpg')];
    final zip = ZipDecoder().decodeBytes(await buildExportArchive(project: project, shots: shots, readMedia: (ref) async => null));
    expect(zip.files.map((f) => f.name), <String>['script.txt']);
    final none = ZipDecoder().decodeBytes(await buildExportArchive(project: project, shots: const <Shot>[], readMedia: (ref) async => b(1)));
    expect(none.files.map((f) => f.name), <String>['script.txt']);
  });
}
