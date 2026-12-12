import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/logic/audio_length.dart';
import 'package:videomilla/core/logic/native_render_spec.dart';
import 'package:videomilla/core/models/render_spec.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/models/sound_choice.dart';
import 'package:videomilla/core/models/style_preset.dart';

RenderSegment still(String id, int start, int ms, [MotionKind motion = MotionKind.zoomIn]) =>
    RenderSegment(shotId: id, kind: SegmentKind.still, path: 'p/$id.jpg', startMs: start, durationMs: ms, motion: motion);

AudioEvent voice(String name, int at, int ms) => AudioEvent(path: 'p/$name.wav', offsetMs: at, durationMs: ms);

String _res(String ref) => '/m/$ref';
String _sil(int ms) => '/s/silence_$ms.wav';

NativeSpec build(RenderSpec spec, {String? soundRef}) =>
    toNativeSpec(spec, resolve: _res, silencePath: _sil, outputPath: '/m/p/render.mp4', checkpointDir: '/c/p', soundRef: soundRef);

RenderSpec fourSegments({List<AudioEvent>? audio, List<Caption> captions = const <Caption>[], ColorGrade grade = const ColorGrade(), SoundChoice? sound}) {
  return RenderSpec(
    width: 720,
    height: 1280,
    segments: <RenderSegment>[
      still('s1', 0, 3000),
      const RenderSegment(shotId: 's2', kind: SegmentKind.clip, path: 'p/s2.mp4', startMs: 3000, durationMs: 4000),
      still('s3', 7000, 3000, MotionKind.panLeft),
      still('s4', 10000, 5000, MotionKind.hold),
    ],
    audioEvents: audio ?? <AudioEvent>[voice('a', 0, 2000), voice('b', 3000, 1500), voice('c', 7000, 4000), voice('d', 10500, 2000)],
    captions: captions,
    totalMs: 15000,
    grade: grade,
    language: 'ar',
    sound: sound,
  );
}

void main() {
  group('grouping', () {
    test('segments are grouped three at a time', () {
      final n = build(fourSegments());
      expect(n.groups, hasLength(2));
      expect(n.groups[0].segments, hasLength(3));
      expect(n.groups[1].segments, hasLength(1));
      expect(n.groups[0].checkpointFile, 'grp_0.mp4');
      expect(n.groups[1].startMs, 10000);
      expect(n.groups[0].durationMs, 10000);
      expect(n.groups[1].durationMs, 5000);
    });

    test('paths are resolved, clips have no motion and stills carry their curve', () {
      final n = build(fourSegments());
      final seg = n.groups[0].segments;
      expect(seg[0].path, '/m/p/s1.jpg');
      expect(seg[0].type, 'still');
      expect(seg[0].scale1, 1.12);
      expect(seg[1].type, 'clip');
      expect(seg[1].toJson().containsKey('motion'), isFalse);
      expect(seg[2].x0, 0.04);
      expect(seg[2].x1, -0.04);
    });

    test('right-to-left is set from the language and the spec validates', () {
      final n = build(fourSegments());
      expect(n.rtl, isTrue);
      expect(n.validate(), isEmpty);
      expect(n.toJson()['version'], 1);
    });

    test('segments that are not back to back are refused', () {
      final spec = RenderSpec(
        width: 720,
        height: 1280,
        segments: <RenderSegment>[still('a', 0, 3000), still('b', 3500, 3000)],
        audioEvents: const <AudioEvent>[],
        captions: const <Caption>[],
        totalMs: 6500,
      );
      expect(() => build(spec), throwsA(isA<NativeSpecException>()));
    });

    test('an empty spec is refused', () {
      const spec = RenderSpec(width: 720, height: 1280, segments: <RenderSegment>[], audioEvents: <AudioEvent>[], captions: <Caption>[], totalMs: 0);
      expect(() => build(spec), throwsA(isA<NativeSpecException>()));
    });
  });

  group('audio sequence', () {
    test('voices are placed at their time and gaps are filled with silence', () {
      final n = build(fourSegments());
      final a0 = n.groups[0].audio;
      expect(<String>[for (final a in a0) a.kind], <String>['voice', 'silence', 'voice', 'silence', 'voice']);
      expect(<int>[for (final a in a0) a.durationMs], <int>[2000, 1000, 1500, 2500, 3000]);
      expect(a0.fold<int>(0, (s, a) => s + a.durationMs), 10000);
      final a1 = n.groups[1].audio;
      expect(<int>[for (final a in a1) a.durationMs], <int>[500, 2000, 2500]);
      expect(a1.fold<int>(0, (s, a) => s + a.durationMs), 5000);
    });

    test('a voice that runs past its room is cut there', () {
      final n = build(fourSegments());
      final last = n.groups[0].audio.last;
      expect(last.kind, 'voice');
      expect(last.trimMs, 3000);
      expect(n.groups[0].audio.first.trimMs, isNull);
    });

    test('the silence lengths are collected so the files can be made', () {
      expect(build(fourSegments()).silenceDurationsMs, <int>{1000, 2500, 500});
      expect(build(fourSegments()).groups[0].audio[1].path, '/s/silence_1000.wav');
    });

    test('two voices at the same moment are refused', () {
      final spec = fourSegments(audio: <AudioEvent>[voice('a', 0, 2000), voice('b', 0, 1000)]);
      expect(() => build(spec), throwsA(isA<NativeSpecException>()));
    });

    test('no audio at all is one silence per group', () {
      final n = build(fourSegments(audio: <AudioEvent>[]));
      expect(n.groups[0].audio, hasLength(1));
      expect(n.groups[0].audio.single.durationMs, 10000);
      expect(n.validate(), isEmpty);
    });
  });

  group('captions', () {
    test('a caption across two segments is split into local times', () {
      final n = build(fourSegments(captions: const <Caption>[Caption(startMs: 2500, endMs: 3500, text: 'hello')]));
      final s1 = n.groups[0].segments[0].captions.single;
      final s2 = n.groups[0].segments[1].captions.single;
      expect((s1.startMs, s1.endMs), (2500, 3000));
      expect((s2.startMs, s2.endMs), (0, 500));
      expect(n.groups[0].segments[2].captions, isEmpty);
    });
  });

  group('background sound', () {
    test('a user file fades out only in the last group', () {
      final n = build(fourSegments(sound: const SoundChoice(source: SoundSource.user, userPath: 'sounds/u.mp3', volume: 30, fadeMs: 2000)));
      expect(n.sound!.path, '/m/sounds/u.mp3');
      expect(n.sound!.volume, 0.3);
      expect(n.groups[0].soundFadeStartMs, isNull);
      expect(n.groups[1].soundFadeStartMs, 3000);
    });

    test('a library track uses the cached reference', () {
      final n = build(fourSegments(sound: const SoundChoice(source: SoundSource.library, trackId: 'rain')), soundRef: 'sounds/rain.mp3');
      expect(n.sound!.path, '/m/sounds/rain.mp3');
    });

    test('no sound, or a library track that is not cached, gives none', () {
      expect(build(fourSegments()).sound, isNull);
      expect(build(fourSegments(sound: const SoundChoice(source: SoundSource.library, trackId: 'rain'))).sound, isNull);
    });
  });

  group('validate', () {
    test('reports lengths that do not add up', () {
      const bad = NativeSpec(
        width: 720,
        height: 1280,
        fps: 25,
        rtl: false,
        language: 'en',
        captionStyle: 'bold',
        fontFamily: 'x',
        fontPaths: <String>[],
        gradeMatrix: <double>[],
        outputPath: '/o',
        checkpointDir: '/c',
        silenceDurationsMs: <int>{},
        groups: <NativeGroup>[
          NativeGroup(
            index: 0,
            startMs: 0,
            durationMs: 2000,
            checkpointFile: 'grp_0.mp4',
            segments: <NativeSegment>[NativeSegment(type: 'still', path: '/a', durationMs: 1000)],
            audio: <NativeAudioItem>[NativeAudioItem.silence(path: '/s', durationMs: 500)],
          ),
        ],
      );
      final problems = bad.validate();
      expect(problems.any((p) => p.contains('segments add up')), isTrue);
      expect(problems.any((p) => p.contains('audio adds up')), isTrue);
    });

    test('an odd size is reported', () {
      final n = build(fourSegments());
      final odd = NativeSpec(
        width: 721,
        height: n.height,
        fps: n.fps,
        rtl: n.rtl,
        language: n.language,
        captionStyle: n.captionStyle,
        fontFamily: n.fontFamily,
        fontPaths: n.fontPaths,
        gradeMatrix: n.gradeMatrix,
        outputPath: n.outputPath,
        checkpointDir: n.checkpointDir,
        groups: n.groups,
        silenceDurationsMs: n.silenceDurationsMs,
      );
      expect(odd.validate(), contains('size must be positive and even'));
    });
  });

  group('colour grade matrix', () {
    void expectClose(List<double> a, List<double> b) {
      expect(a, hasLength(16));
      for (var i = 0; i < 16; i++) {
        expect(a[i], closeTo(b[i], 1e-9), reason: 'element $i');
      }
    }

    test('no grade is the identity', () {
      expectClose(gradeMatrix(const ColorGrade()), <double>[1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
    });

    test('saturation 0 makes every row the luma weights', () {
      final m = gradeMatrix(const ColorGrade(saturation: 0));
      expect(<double>[m[0], m[4], m[8]], <double>[0.213, 0.715, 0.072]);
      expect(<double>[m[1], m[5], m[9]], <double>[0.213, 0.715, 0.072]);
      expect(<double>[m[2], m[6], m[10]], <double>[0.213, 0.715, 0.072]);
    });

    test('contrast scales around mid grey', () {
      final m = gradeMatrix(const ColorGrade(contrast: 1.2));
      expect(m[0], closeTo(1.2, 1e-9));
      expect(m[5], closeTo(1.2, 1e-9));
      expect(m[12], closeTo(-0.1, 1e-9));
    });

    test('a full hue turn changes nothing', () {
      expectClose(gradeMatrix(const ColorGrade(hue: 360)), <double>[1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
    });

    test('a tint is a small offset, and a bad tint is ignored', () {
      final m = gradeMatrix(const ColorGrade(tint: '#FF0000'));
      expect(m[12], closeTo(0.03725, 1e-9));
      expect(m[13], closeTo(-0.03725, 1e-9));
      expectClose(gradeMatrix(const ColorGrade(tint: 'red')), <double>[1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
    });
  });

  group('wav and mp3 length', () {
    test('silence has the length asked for', () {
      final bytes = silenceWav(1000);
      expect(bytes.length, 44 + 88200);
      expect(wavDurationMs(bytes), 1000);
      expect(wavDurationMs(silenceWav(2500)), 2500);
      expect(() => silenceWav(0), throwsArgumentError);
    });

    test('bytes that are not a wav give null', () {
      expect(wavDurationMs(Uint8List(10)), isNull);
      expect(wavDurationMs(Uint8List(100)), isNull);
    });

    Uint8List mp3(int frames, {bool id3 = false}) {
      final body = Uint8List(417 * frames);
      for (var i = 0; i < frames; i++) {
        body[i * 417] = 0xff;
        body[i * 417 + 1] = 0xfb;
        body[i * 417 + 2] = 0x90;
        body[i * 417 + 3] = 0x00;
      }
      if (!id3) return body;
      final tag = Uint8List.fromList(<int>[0x49, 0x44, 0x33, 4, 0, 0, 0, 0, 0, 0]);
      return Uint8List.fromList(<int>[...tag, ...body]);
    }

    test('mp3 frames are counted, with or without an id3 tag', () {
      expect(mp3DurationMs(mp3(100)), 2612);
      expect(mp3DurationMs(mp3(100, id3: true)), 2612);
      expect(audioDurationMs(mp3(100), 'audio/mpeg'), 2612);
      expect(audioDurationMs(silenceWav(500), 'audio/wav'), 500);
    });

    test('junk gives null', () {
      expect(mp3DurationMs(Uint8List(50)), isNull);
      expect(audioDurationMs(Uint8List(50), 'application/octet-stream'), isNull);
    });
  });
}
