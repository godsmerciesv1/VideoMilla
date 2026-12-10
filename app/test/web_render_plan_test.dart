import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/render_spec.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/models/sound_choice.dart';
import 'package:videomilla/core/models/style_preset.dart';
import 'package:videomilla/platform/shared/web_render_plan.dart';

RenderSegment still(String id, int start, int dur, MotionKind m) =>
    RenderSegment(shotId: id, kind: SegmentKind.still, path: 'p/$id.jpg', startMs: start, durationMs: dur, motion: m);

RenderSpec spec({int segments = 7, SoundChoice? sound, String language = 'en'}) => RenderSpec(
      width: 720,
      height: 1280,
      fps: 25,
      segments: <RenderSegment>[
        for (var i = 0; i < segments; i++)
          i == 1
              ? const RenderSegment(shotId: 's1', kind: SegmentKind.clip, path: 'p/s1.mp4', startMs: 4000, durationMs: 5000, motion: MotionKind.animate)
              : still('s$i', i == 0 ? 0 : 4000 + (i - 1) * 4000 + (i > 1 ? 1000 : 0), 4000, MotionKind.zoomIn),
      ],
      audioEvents: const <AudioEvent>[AudioEvent(path: 'a/n.mp3', offsetMs: 0, durationMs: 3500, kind: AudioKind.narration)],
      captions: const <Caption>[Caption(startMs: 0, endMs: 3500, text: 'Hello.')],
      grade: const ColorGrade(hue: 0, saturation: 1.1, contrast: 1, tint: '#FFAA00'),
      language: language,
      captionStyle: CaptionStyle.clean,
      totalMs: 30000,
      sound: sound,
    );

void main() {
  test('segments are grouped by three, in order, with their motion curves and no curve for clips', () {
    final plan = buildWebPlan(spec());
    final groups = plan['groups'] as List<dynamic>;
    expect(groups.length, 3); // 7 segments: 3 + 3 + 1
    expect((groups[0] as Map<String, dynamic>)['index'], 0);
    final first = (groups[0] as Map<String, dynamic>)['segments'] as List<dynamic>;
    expect(first.length, 3);
    final s0 = first[0] as Map<String, dynamic>;
    expect(s0['kind'], 'still');
    expect(s0['scale0'], 1.0);
    expect(s0['scale1'], 1.12);
    final clip = first[1] as Map<String, dynamic>;
    expect(clip['kind'], 'clip');
    expect(clip.containsKey('scale0'), isFalse);
    expect(((groups[2] as Map<String, dynamic>)['segments'] as List<dynamic>).length, 1);
  });

  test('size, captions, style, direction, font and grade are carried over', () {
    final plan = buildWebPlan(spec(language: 'ar'), fontFamily: 'Noto Sans Arabic', fonts: <Map<String, String>>[<String, String>{'family': 'Noto Sans Arabic', 'url': 'f.ttf', 'weight': '700'}]);
    expect(plan['width'], 720);
    expect(plan['height'], 1280);
    expect(plan['fps'], 25);
    expect(plan['captionStyle'], 'clean');
    expect(plan['rtl'], isTrue);
    expect(plan['font'], 'Noto Sans Arabic');
    expect((plan['fonts'] as List<dynamic>).length, 1);
    expect((plan['captions'] as List<dynamic>).length, 1);
    expect(((plan['grade'] as Map<String, dynamic>)['filter']), 'saturate(1.1)');
    expect(((plan['grade'] as Map<String, dynamic>)['tint']), '#FFAA00');
    expect(buildWebPlan(spec())['rtl'], isFalse);
  });

  test('right-to-left languages are Arabic, Hebrew and Urdu, including regional codes', () {
    for (final l in <String>['ar', 'he', 'ur', 'ar_EG']) {
      expect(isRtlLanguage(l), isTrue, reason: l);
    }
    for (final l in <String>['en', 'pt_BR', 'zh_Hant', 'hi']) {
      expect(isRtlLanguage(l), isFalse, reason: l);
    }
  });

  test('the grade filter lists only what changes, and is none for an unchanged grade', () {
    expect(gradeFilter(const ColorGrade(hue: 0, saturation: 1, contrast: 1)), 'none');
    expect(gradeFilter(const ColorGrade(hue: 12, saturation: 1.25, contrast: 0.9)), 'hue-rotate(12deg) saturate(1.25) contrast(0.9)');
  });

  test('a background sound is included only when chosen and downloaded; its volume is a fraction', () {
    expect(buildWebPlan(spec())['sound'], isNull);
    expect(buildWebPlan(spec(sound: const SoundChoice(source: SoundSource.library, trackId: 'rain')))['sound'], isNull); // not downloaded: no ref
    final plan = buildWebPlan(spec(sound: const SoundChoice(source: SoundSource.library, trackId: 'rain', volume: 20, fadeMs: 2000)), soundRef: '_sounds/rain.mp3');
    final sound = plan['sound'] as Map<String, dynamic>;
    expect(sound['asset'], '_sounds/rain.mp3');
    expect(sound['volume'], 0.2);
    expect(sound['fadeMs'], 2000);
    expect(buildWebPlan(spec(sound: const SoundChoice()), soundRef: 'x')['sound'], isNull); // none chosen
  });

  test('the files a set of groups needs are listed, and the audio files separately', () {
    final plan = buildWebPlan(spec(sound: const SoundChoice(source: SoundSource.user, userPath: '_sounds/mine.mp3')), soundRef: '_sounds/mine.mp3');
    expect(videoAssetsFor(plan, <int>[0]), <String>{'p/s0.jpg', 'p/s1.mp4', 'p/s2.jpg'});
    expect(videoAssetsFor(plan, <int>[2]).length, 1);
    expect(videoAssetsFor(plan, const <int>[]), isEmpty);
    expect(audioAssetsFor(plan), <String>{'a/n.mp3', '_sounds/mine.mp3'});
  });
}
