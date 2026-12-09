import 'package:videomilla/core/logic/render_plan.dart' show curveFor;
import 'package:videomilla/core/models/render_spec.dart';
import 'package:videomilla/core/models/sound_choice.dart';
import 'package:videomilla/core/models/style_preset.dart';

/// The checkpoint unit: this many segments are encoded together and saved together (as on Android).
const int renderGroupSize = 3;

/// Languages written right to left.
const Set<String> _rtl = <String>{'ar', 'he', 'ur'};

bool isRtlLanguage(String language) => _rtl.contains(language.split('_').first);

/// The Canvas `filter` string for a style's colour grade, or `none` when the grade changes nothing.
String gradeFilter(ColorGrade g) {
  final parts = <String>[
    if (g.hue.abs() > 0.01) 'hue-rotate(${_num(g.hue)}deg)',
    if ((g.saturation - 1).abs() > 0.001) 'saturate(${_num(g.saturation)})',
    if ((g.contrast - 1).abs() > 0.001) 'contrast(${_num(g.contrast)})',
  ];
  return parts.isEmpty ? 'none' : parts.join(' ');
}

String _num(double v) => v.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');

/// The plain data the browser's render worker and audio mixer read (blueprint F127, F128): the segments in
/// checkpoint groups with their motion curves, the captions, the grade, and the audio. It is JSON-shaped
/// (maps, lists, numbers, strings) so it can be handed straight to JavaScript. [soundRef] is the media
/// reference of the background sound, when the choice is not "none". [fonts] lists caption fonts to load,
/// each `{family, url, weight}`; [fontFamily] is the family the captions use.
Map<String, dynamic> buildWebPlan(
  RenderSpec spec, {
  String? soundRef,
  String fontFamily = 'sans-serif',
  List<Map<String, String>> fonts = const <Map<String, String>>[],
  int groupSize = renderGroupSize,
}) {
  final groups = <Map<String, dynamic>>[];
  for (var i = 0; i * groupSize < spec.segments.length; i++) {
    final slice = spec.segments.skip(i * groupSize).take(groupSize).toList();
    groups.add(<String, dynamic>{
      'index': i,
      'segments': <Map<String, dynamic>>[
        for (final s in slice)
          <String, dynamic>{
            'kind': s.kind.name,
            'asset': s.path,
            'startMs': s.startMs,
            'durationMs': s.durationMs,
            ..._motion(s),
          },
      ],
    });
  }
  final sound = spec.sound;
  final hasSound = sound != null && sound.source != SoundSource.none && soundRef != null;
  return <String, dynamic>{
    'width': spec.width,
    'height': spec.height,
    'fps': spec.fps,
    'totalMs': spec.totalMs,
    'groups': groups,
    'captions': <Map<String, dynamic>>[for (final c in spec.captions) c.toJson()],
    'captionStyle': spec.captionStyle.name,
    'rtl': isRtlLanguage(spec.language),
    'language': spec.language,
    'font': fontFamily,
    'fonts': fonts,
    'grade': <String, dynamic>{'filter': gradeFilter(spec.grade), 'tint': spec.grade.tint},
    'audio': <Map<String, dynamic>>[
      for (final e in spec.audioEvents) <String, dynamic>{'asset': e.path, 'offsetMs': e.offsetMs, 'durationMs': e.durationMs},
    ],
    'sound': hasSound
        ? <String, dynamic>{'asset': soundRef, 'volume': sound.volume / 100, 'fadeMs': sound.fadeMs}
        : null,
  };
}

Map<String, dynamic> _motion(RenderSegment s) {
  if (s.kind != SegmentKind.still) return const <String, dynamic>{};
  final c = curveFor(s.motion);
  return <String, dynamic>{'scale0': c.scale0, 'scale1': c.scale1, 'x0': c.x0, 'x1': c.x1};
}

/// The media references a set of groups needs (pictures and clips).
Set<String> videoAssetsFor(Map<String, dynamic> plan, Iterable<int> groupIndexes) {
  final wanted = groupIndexes.toSet();
  final out = <String>{};
  for (final g in plan['groups'] as List<dynamic>) {
    final group = g as Map<String, dynamic>;
    if (!wanted.contains(group['index'])) continue;
    for (final s in group['segments'] as List<dynamic>) {
      out.add((s as Map<String, dynamic>)['asset'] as String);
    }
  }
  return out;
}

/// The media references the audio mix needs (narration, lines and the background sound).
Set<String> audioAssetsFor(Map<String, dynamic> plan) {
  final out = <String>{
    for (final e in plan['audio'] as List<dynamic>) (e as Map<String, dynamic>)['asset'] as String,
  };
  final sound = plan['sound'];
  if (sound is Map<String, dynamic>) out.add(sound['asset'] as String);
  return out;
}
