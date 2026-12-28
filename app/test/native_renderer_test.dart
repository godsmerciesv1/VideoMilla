import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/render_spec.dart';
import 'package:videomilla/core/services/render_service.dart';
import 'package:videomilla/platform/android/native_renderer.dart';
import 'package:videomilla/platform/android/render_bridge.dart';

class FakeBridge implements RenderBridge {
  @override
  Future<void> moveToBackground() async {}

  final StreamController<RenderEvent> controller = StreamController<RenderEvent>.broadcast();
  int free = 1024 * 1024 * 1024;
  bool encoder = true;
  int cancels = 0;
  final List<String> specPaths = <String>[];

  /// Runs when a render starts; it plays the part of the Kotlin service.
  Future<void> Function(String specPath, StreamController<RenderEvent> events)? script;

  @override
  Stream<RenderEvent> get events => controller.stream;

  @override
  Future<void> startRender(String specPath) async {
    specPaths.add(specPath);
    final s = script;
    if (s != null) unawaited(Future<void>.microtask(() => s(specPath, controller)));
  }

  @override
  Future<void> cancel() async => cancels++;

  @override
  Future<bool> hasHardwareEncoder() async => encoder;

  @override
  Future<int> freeBytes() async => free;

  @override
  Future<void> startService({RenderTexts texts = const RenderTexts()}) async {}

  @override
  Future<void> stopService() async {}

  @override
  Future<String> saveToGallery(String path, String displayName) async => displayName;

  @override
  Future<List<String>> supportedAbis() async => const <String>['arm64-v8a'];
}

class FakeHost implements RenderHost {
  int sentAway = 0;

  @override
  Future<void> moveToBackground() async => sentAway++;

  int kept = 0;
  int released = 0;

  @override
  Future<void> keepAlive() async => kept++;

  @override
  Future<void> release() async => released++;

  @override
  Stream<void> get timeouts => const Stream<void>.empty();
}

RenderSpec spec({int firstMs = 3000}) => RenderSpec(
      width: 720,
      height: 1280,
      segments: <RenderSegment>[
        RenderSegment(shotId: 's1', kind: SegmentKind.still, path: 'p1/s1.jpg', startMs: 0, durationMs: firstMs),
        RenderSegment(shotId: 's2', kind: SegmentKind.clip, path: 'p1/s2.mp4', startMs: firstMs, durationMs: 4000),
        RenderSegment(shotId: 's3', kind: SegmentKind.still, path: 'p1/s3.jpg', startMs: firstMs + 4000, durationMs: 3000),
        RenderSegment(shotId: 's4', kind: SegmentKind.still, path: 'p1/s4.jpg', startMs: firstMs + 7000, durationMs: 3000),
      ],
      audioEvents: const <AudioEvent>[AudioEvent(path: 'p1/n1.wav', offsetMs: 0, durationMs: 2000)],
      captions: const <Caption>[],
      totalMs: firstMs + 10000,
    );

AppError _err(Object? e) => e as AppError;

void main() {
  late Directory root;
  late Directory media;
  late Directory cache;
  late FakeBridge bridge;
  late FakeHost host;
  late NativeRenderer renderer;

  void makeMedia({bool skipClip = false}) {
    for (final ref in <String>['p1/s1.jpg', 'p1/s3.jpg', 'p1/s4.jpg', 'p1/n1.wav', if (!skipClip) 'p1/s2.mp4']) {
      final f = File('${media.path}/$ref')..createSync(recursive: true);
      f.writeAsBytesSync(Uint8List.fromList(<int>[1, 2, 3]));
    }
  }

  Directory projectDir() => Directory('${cache.path}/render/p1');

  setUp(() {
    root = Directory.systemTemp.createTempSync('vm_render_');
    media = Directory('${root.path}/media')..createSync();
    cache = Directory('${root.path}/cache')..createSync();
    bridge = FakeBridge();
    host = FakeHost();
    renderer = NativeRenderer(
      bridge: bridge,
      host: host,
      mediaPath: (ref) => '${media.path}/$ref',
      cacheDir: () async => cache,
    );
    makeMedia();
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  test('probe follows the encoder', () async {
    expect(await renderer.probe(), RenderSupport.supported);
    bridge.encoder = false;
    expect(await renderer.probe(), RenderSupport.noEncoder);
  });

  test('a render writes the spec, keeps the service alive, reports progress and returns the video', () async {
    bridge.script = (path, events) async {
      events.add(const RenderProgressEvent(fraction: 0.25, groupIndex: 0));
      events.add(const GroupDone(index: 0, path: 'g0'));
      events.add(const GroupDone(index: 1, path: 'g1'));
      events.add(const RenderDone(path: 'x', durationMs: 13000));
    };
    final progress = <RenderProgress>[];
    final result = await renderer.render(spec(), projectId: 'p1', onProgress: progress.add);
    expect(result.path, 'p1/render.mp4');
    expect(result.durationMs, 13000);
    expect(host.kept, 1);
    expect(host.released, 1);
    expect(progress.first.phase, RenderPhase.preparing);
    expect(progress.last.phase, RenderPhase.joining);
    expect(progress.last.fraction, 1);
    expect(progress.any((p) => p.fraction == 0.25), isTrue);
    // the silence the audio needs was made, and the intermediates were cleaned up
    expect(File('${cache.path}/render/silence/silence_8000.wav').existsSync(), isTrue);
    expect(File('${projectDir().path}/spec.json').existsSync(), isFalse);
  });

  test('the spec file holds the resolved paths and the output path', () async {
    String? seen;
    bridge.script = (path, events) async {
      seen = File(path).readAsStringSync();
      events.add(const RenderDone(path: 'x', durationMs: 1));
    };
    await renderer.render(spec(), projectId: 'p1');
    expect(seen, contains('${media.path}/p1/s1.jpg'));
    expect(seen, contains('${media.path}/p1/render.mp4'));
    expect(seen, contains('grp_0.mp4'));
  });

  test('a native error becomes a render failure with its code', () async {
    bridge.script = (path, events) async => events.add(const RenderErrorEvent(code: 'encoder_died', message: 'x'));
    await expectLater(
      renderer.render(spec(), projectId: 'p1'),
      throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.render).having((e) => e.detail, 'detail', 'encoder_died')),
    );
    expect(host.released, 1);
  });

  test('the Android 15 timeout is reported and keeps the checkpoints', () async {
    bridge.script = (path, events) async {
      File('${projectDir().path}/grp_0.mp4').writeAsBytesSync(<int>[1, 2]);
      events.add(const RenderTimeout());
    };
    await expectLater(renderer.render(spec(), projectId: 'p1'), throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'service_timeout')));
    expect(File('${projectDir().path}/grp_0.mp4').existsSync(), isTrue);
  });

  test('missing media stops the render before it starts', () async {
    File('${media.path}/p1/s2.mp4').deleteSync();
    await expectLater(renderer.render(spec(), projectId: 'p1'), throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'missing_media:1')));
    expect(bridge.specPaths, isEmpty);
  });

  test('media that is not on disk (store in memory) is reported', () async {
    final r = NativeRenderer(bridge: bridge, host: host, mediaPath: (ref) => null, cacheDir: () async => cache);
    await expectLater(r.render(spec(), projectId: 'p1'), throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'media_unavailable')));
  });

  test('too little free space is a storage error, and no encoder is a render error', () async {
    bridge.free = 50 * 1024 * 1024;
    await expectLater(renderer.render(spec(), projectId: 'p1'), throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.storage)));
    bridge.free = 1024 * 1024 * 1024;
    bridge.encoder = false;
    await expectLater(renderer.render(spec(), projectId: 'p1'), throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'no_encoder')));
    expect(bridge.specPaths, isEmpty);
  });

  test('an unchanged video resumes from the first missing checkpoint', () async {
    bridge.script = (path, events) async {
      File('${File(path).parent.path}/grp_0.mp4').writeAsBytesSync(<int>[1, 2, 3]);
      events.add(const RenderErrorEvent(code: 'boom', message: ''));
    };
    await expectLater(renderer.render(spec(), projectId: 'p1'), throwsA(isA<AppError>()));

    var existedAtStart = false;
    bridge.script = (path, events) async {
      existedAtStart = File('${File(path).parent.path}/grp_0.mp4').existsSync();
      events.add(const RenderDone(path: 'x', durationMs: 5));
    };
    final progress = <RenderProgress>[];
    await renderer.render(spec(), projectId: 'p1', onProgress: progress.add);
    expect(existedAtStart, isTrue);
    expect(progress.first.segmentsDone, 1);
    expect(progress.first.fraction, 0.5);
  });

  test('a changed video throws the old checkpoints away', () async {
    bridge.script = (path, events) async {
      File('${File(path).parent.path}/grp_0.mp4').writeAsBytesSync(<int>[1, 2, 3]);
      events.add(const RenderErrorEvent(code: 'boom', message: ''));
    };
    await expectLater(renderer.render(spec(), projectId: 'p1'), throwsA(isA<AppError>()));

    var existedAtStart = true;
    bridge.script = (path, events) async {
      existedAtStart = File('${File(path).parent.path}/grp_0.mp4').existsSync();
      events.add(const RenderDone(path: 'x', durationMs: 5));
    };
    final progress = <RenderProgress>[];
    await renderer.render(spec(firstMs: 3500), projectId: 'p1', onProgress: progress.add);
    expect(existedAtStart, isFalse);
    expect(progress.first.segmentsDone, 0);
  });

  test('a second render while one runs is refused, and cancel stops the first and clears its pieces', () async {
    bridge.script = (path, events) async {
      File('${File(path).parent.path}/grp_0.mp4').writeAsBytesSync(<int>[1]);
    };
    final first = renderer.render(spec(), projectId: 'p1');
    final firstCheck = expectLater(first, throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'canceled')));
    while (bridge.specPaths.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await expectLater(renderer.render(spec(), projectId: 'p2'), throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'already_rendering')));
    await renderer.cancel();
    await firstCheck;
    expect(bridge.cancels, 1);
    expect(File('${projectDir().path}/grp_0.mp4').existsSync(), isFalse);
    expect(host.released, 1);
  });

  group('a video that is already finished', () {
    File output() => File('${media.path}/p1/render.mp4');

    test('is reused when the service finished it while the app was closed', () async {
      // The service wrote the video, but the app never heard "done" (it was closed).
      bridge.script = (path, events) async {
        output().writeAsBytesSync(<int>[1, 2, 3]);
        events.add(const RenderTimeout());
      };
      await expectLater(renderer.render(spec(), projectId: 'p1'), throwsA(isA<AppError>()));
      expect(bridge.specPaths, hasLength(1));

      final progress = <RenderProgress>[];
      final result = await renderer.render(spec(), projectId: 'p1', onProgress: progress.add);
      expect(bridge.specPaths, hasLength(1)); // nothing was started again
      expect(host.kept, 1);
      expect(result.path, 'p1/render.mp4');
      expect(result.durationMs, 13000);
      expect(progress.last.fraction, 1);
      expect(File('${projectDir().path}/spec.json').existsSync(), isFalse);
    });

    test('is reused after a normal success too (re-rendering the same video is free)', () async {
      bridge.script = (path, events) async {
        output().writeAsBytesSync(<int>[1, 2, 3]);
        events.add(const RenderDone(path: 'x', durationMs: 1));
      };
      await renderer.render(spec(), projectId: 'p1');
      await renderer.render(spec(), projectId: 'p1');
      expect(bridge.specPaths, hasLength(1));
    });

    test('is NOT reused when a picture was regenerated under the same name', () async {
      bridge.script = (path, events) async {
        output().writeAsBytesSync(<int>[1, 2, 3]);
        events.add(const RenderDone(path: 'x', durationMs: 1));
      };
      await renderer.render(spec(), projectId: 'p1');

      File('${media.path}/p1/s1.jpg').writeAsBytesSync(<int>[9, 9, 9, 9, 9]); // same path, new picture
      var outputAtStart = true;
      bridge.script = (path, events) async {
        outputAtStart = output().existsSync();
        events.add(const RenderDone(path: 'x', durationMs: 1));
      };
      await renderer.render(spec(), projectId: 'p1');
      expect(bridge.specPaths, hasLength(2));
      expect(outputAtStart, isFalse); // the old video was removed before rendering again
    });

    test('is NOT reused when the video changed, and the old one is removed', () async {
      bridge.script = (path, events) async {
        output().writeAsBytesSync(<int>[1, 2, 3]);
        events.add(const RenderDone(path: 'x', durationMs: 1));
      };
      await renderer.render(spec(), projectId: 'p1');

      var outputAtStart = true;
      bridge.script = (path, events) async {
        outputAtStart = output().existsSync();
        events.add(const RenderErrorEvent(code: 'boom', message: ''));
      };
      await expectLater(renderer.render(spec(firstMs: 3500), projectId: 'p1'), throwsA(isA<AppError>()));
      expect(outputAtStart, isFalse);

      // The failed attempt must not make the OLD video look like the new one.
      var started = false;
      bridge.script = (path, events) async {
        started = true;
        events.add(const RenderDone(path: 'x', durationMs: 1));
      };
      await renderer.render(spec(firstMs: 3500), projectId: 'p1');
      expect(started, isTrue);
    });
  });

  test('the finished video is stored under the project, so deleting the project deletes it', () {
    expect(NativeRenderer.outputRef('abc'), 'abc/render.mp4');
    expect(_err(const AppError.renderFailed(detail: 'x')).detail, 'x');
  });
}
