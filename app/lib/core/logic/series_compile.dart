import 'package:videomilla/core/models/render_spec.dart';
import 'package:videomilla/core/models/sound_choice.dart';

/// Joins the render plans of finished episodes into one plan, in order (blueprint Section 5.9: finished episodes
/// compile into one MP4 on the device at no cost). Each episode's segments, audio and captions are moved later by
/// the length of everything before it. The episodes of a series share the bible's shape, so the output size, frame
/// rate, language and grade come from the first plan; plans of another size are refused.
///
/// Background sound: each episode chose its own at its own render and that choice is not kept, so a compile has none
/// unless the person picks one for the whole video. [sound] is that one choice, laid under the whole joined video.
RenderSpec joinRenderPlans(List<RenderSpec> plans, {SoundChoice? sound}) {
  if (plans.isEmpty) throw ArgumentError('nothing to join');
  final first = plans.first;
  final segments = <RenderSegment>[];
  final audio = <AudioEvent>[];
  final captions = <Caption>[];
  var offset = 0;
  for (final p in plans) {
    if (p.width != first.width || p.height != first.height || p.fps != first.fps) {
      throw ArgumentError('episodes differ in size or frame rate');
    }
    for (final s in p.segments) {
      segments.add(RenderSegment(
        shotId: s.shotId,
        kind: s.kind,
        path: s.path,
        startMs: s.startMs + offset,
        durationMs: s.durationMs,
        motion: s.motion,
      ));
    }
    for (final a in p.audioEvents) {
      audio.add(AudioEvent(
        path: a.path,
        offsetMs: a.offsetMs + offset,
        durationMs: a.durationMs,
        kind: a.kind,
        characterId: a.characterId,
      ));
    }
    for (final c in p.captions) {
      captions.add(Caption(startMs: c.startMs + offset, endMs: c.endMs + offset, text: c.text));
    }
    offset += p.totalMs;
  }
  return RenderSpec(
    width: first.width,
    height: first.height,
    fps: first.fps,
    segments: List<RenderSegment>.unmodifiable(segments),
    audioEvents: List<AudioEvent>.unmodifiable(audio),
    captions: List<Caption>.unmodifiable(captions),
    totalMs: offset,
    grade: first.grade,
    language: first.language,
    captionStyle: first.captionStyle,
    sound: (sound == null || sound.isNone) ? null : sound,
  );
}
