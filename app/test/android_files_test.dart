import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/platform/android/android_file_service.dart';
import 'package:videomilla/platform/android/android_store_adapter.dart';
import 'package:videomilla/platform/android/foreground_service.dart';
import 'package:videomilla/platform/android/media_files.dart';
import 'package:videomilla/platform/android/render_bridge.dart';

import 'support/fakes.dart';

class _Bridge implements RenderBridge {
  @override
  Future<void> moveToBackground() async {}

  final StreamController<RenderEvent> controller = StreamController<RenderEvent>.broadcast();
  int started = 0;
  int stopped = 0;
  RenderTexts? lastTexts;
  int free = 5000;
  Object? galleryError;
  final List<String> gallery = <String>[];

  @override
  Stream<RenderEvent> get events => controller.stream;

  @override
  Future<void> startService({RenderTexts texts = const RenderTexts()}) async {
    started++;
    lastTexts = texts;
  }

  @override
  Future<void> stopService() async => stopped++;

  @override
  Future<int> freeBytes() async => free;

  @override
  Future<String> saveToGallery(String path, String displayName) async {
    final e = galleryError;
    if (e != null) throw e;
    gallery.add('$path|$displayName');
    return displayName;
  }

  @override
  Future<void> startRender(String specPath) async {}

  @override
  Future<void> cancel() async {}

  @override
  Future<bool> hasHardwareEncoder() async => true;

  @override
  Future<List<String>> supportedAbis() async => const <String>[];
}

class _Media implements MediaPaths {
  _Media(this.files);
  final MediaFiles? files;

  @override
  MediaFiles? get mediaFiles => files;

  @override
  String? mediaPath(String ref) => files?.pathFor(ref);
}

class _Share implements SharePort {
  final List<String> shared = <String>[];

  @override
  Future<void> shareFile(String path, {String? mimeType}) async => shared.add('$path|$mimeType');
}

class _Store extends FakeStore {
  final List<String> deleted = <String>[];

  @override
  Future<void> deleteProject(String id) async => deleted.add(id);
}

void main() {
  group('foreground service host', () {
    test('keepAlive and release drive the service, and only timeouts come through', () async {
      final bridge = _Bridge();
      final host = ForegroundServiceHost(bridge);
      await host.keepAlive();
      await host.release();
      expect((bridge.started, bridge.stopped), (1, 1));
      expect(bridge.lastTexts!.rendering, 'Rendering your video'); // English until the app supplies its own words
      var timeouts = 0;
      final sub = host.timeouts.listen((_) => timeouts++);
      bridge.controller.add(const RenderProgressEvent(fraction: 0.5, groupIndex: 0));
      bridge.controller.add(const RenderTimeout());
      bridge.controller.add(const RenderDone(path: 'x', durationMs: 1));
      await pumpEventQueue();
      expect(timeouts, 1);
      await sub.cancel();
    });
  });

  test('the notification words come from the app when it supplies them', () async {
    final bridge = _Bridge();
    final host = ForegroundServiceHost(bridge, texts: () => const RenderTexts(preparing: 'Se prépare', rendering: 'Création de la vidéo'));
    await host.keepAlive();
    expect(bridge.lastTexts!.preparing, 'Se prépare');
    expect(bridge.lastTexts!.rendering, 'Création de la vidéo');
  });

  group('file service', () {
    late Directory dir;
    late MediaFiles files;
    late _Bridge bridge;
    late _Share share;
    late _Store store;
    late AndroidFileService service;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('vm_files_');
      files = MediaFiles(Directory('${dir.path}/media'));
      bridge = _Bridge();
      share = _Share();
      store = _Store();
      service = AndroidFileService(
        store: store,
        media: _Media(files),
        bridge: bridge,
        cacheDir: () async => Directory('${dir.path}/cache')..createSync(),
        sharePort: share,
        now: () => DateTime(2026, 11, 20, 9, 5, 7),
      );
    });

    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('free space comes from the phone', () async {
      expect(await service.freeBytes(), 5000);
    });

    test('a project size adds up only that project\'s files', () async {
      await files.put('p1/a.jpg', Uint8List(100));
      await files.put('p1/sub/b.mp4', Uint8List(250));
      await files.put('p2/c.jpg', Uint8List(999));
      expect(await service.projectBytes('p1'), 350);
      expect(await service.projectBytes('none'), 0);
    });

    test('a store running in memory has no file sizes', () async {
      final memory = AndroidFileService(store: store, media: _Media(null), bridge: bridge, cacheDir: () async => dir);
      expect(await memory.projectBytes('p1'), 0);
    });

    test('the gallery name is stamped with the time', () {
      expect(AndroidFileService.galleryName(DateTime(2026, 1, 2, 3, 4, 5)), 'VideoMilla_20260102_030405.mp4');
    });

    test('saving copies the real file path to the gallery', () async {
      await files.put('p1/render.mp4', Uint8List(10));
      final name = await service.saveToGallery('p1/render.mp4');
      expect(name, 'VideoMilla_20261120_090507.mp4');
      expect(bridge.gallery.single, '${files.pathFor('p1/render.mp4')}|VideoMilla_20261120_090507.mp4');
    });

    test('saving a file that is not there, or a gallery that refuses, is a clear error', () async {
      await expectLater(service.saveToGallery('p1/none.mp4'), throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'media_missing')));
      await files.put('p1/render.mp4', Uint8List(10));
      bridge.galleryError = PlatformException(code: 'gallery_unsupported');
      await expectLater(service.saveToGallery('p1/render.mp4'), throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'gallery_unsupported')));
    });

    test('sharing passes the file and a type guessed from its name', () async {
      await files.put('p1/render.mp4', Uint8List(1));
      await files.put('p1/export.zip', Uint8List(1));
      await files.put('p1/odd.bin', Uint8List(1));
      await service.share('p1/render.mp4');
      await service.share('p1/export.zip');
      await service.share('p1/odd.bin');
      await service.share('p1/odd.bin', mimeType: 'text/plain');
      expect(share.shared.map((s) => s.split('|').last), <String>['video/mp4', 'application/zip', 'null', 'text/plain']);
      await expectLater(service.share('p1/none.mp4'), throwsA(isA<AppError>()));
    });

    test('deleting a project deletes its store data and its render pieces', () async {
      final pieces = Directory('${dir.path}/cache/render/p_1')..createSync(recursive: true);
      File('${pieces.path}/grp_0.mp4').writeAsBytesSync(<int>[1]);
      await service.deleteProject('p.1');
      expect(store.deleted, <String>['p.1']);
      expect(pieces.existsSync(), isFalse);
    });

    test('the pictures and audio export is stored with the project', () async {
      store.media['img/a.jpg'] = Uint8List.fromList(<int>[1, 2, 3]);
      final project = Project(id: 'p1', title: 'T', createdAt: DateTime.utc(2026), updatedAt: DateTime.utc(2026));
      const shot = Shot(id: 'a', sceneId: 's', order: 0, durationMs: 4000, visual: 'v', narration: 'Hi.', approved: true, imagePath: 'img/a.jpg');
      final ref = await service.exportFallback(project, <Shot>[shot]);
      expect(ref, 'p1/export.zip');
      expect(store.media['p1/export.zip']!.length, greaterThan(20));
    });
  });
}
