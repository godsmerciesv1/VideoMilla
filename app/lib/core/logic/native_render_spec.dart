import 'dart:math' as math;
import 'dart:typed_data';

import 'package:videomilla/core/logic/render_plan.dart' show curveFor;
import 'package:videomilla/core/models/render_spec.dart';
import 'package:videomilla/core/models/sound_choice.dart';
import 'package:videomilla/core/models/style_preset.dart';

/// Segments per checkpoint group on Android (the unit that is encoded and saved together).
const int nativeGroupSize = 3;

/// The spec cannot be rendered as given (for example two voices overlap).
class NativeSpecException implements Exception {
  const NativeSpecException(this.message);
  final String message;

  @override
  String toString() => 'NativeSpecException: $message';
}

class NativeCaption {
  const NativeCaption({required this.startMs, required this.endMs, required this.text});

  /// Times are local to the segment the caption sits in.
  final int startMs;
  final int endMs;
  final String text;

  Map<String, dynamic> toJson() => <String, dynamic>{'startMs': startMs, 'endMs': endMs, 'text': text};
}

class NativeSegment {
  const NativeSegment({
    required this.type,
    required this.path,
    required this.durationMs,
    this.scale0 = 1,
    this.scale1 = 1,
    this.x0 = 0,
    this.x1 = 0,
    this.captions = const <NativeCaption>[],
  });

  /// `still` or `clip`.
  final String type;

  /// Absolute file path.
  final String path;
  final int durationMs;

  /// Motion curve of a still: scale and horizontal offset (a fraction of the width) at the start and the end.
  final double scale0;
  final double scale1;
  final double x0;
  final double x1;
  final List<NativeCaption> captions;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'type': type,
        'path': path,
        'durationMs': durationMs,
        if (type == 'still') 'motion': <String, dynamic>{'scale0': scale0, 'scale1': scale1, 'x0': x0, 'x1': x1},
        'captions': <Map<String, dynamic>>[for (final c in captions) c.toJson()],
      };
}

/// One piece of the group's single audio sequence: a voice file, or silence that fills a gap.
class NativeAudioItem {
  const NativeAudioItem.voice({required this.path, required this.durationMs, this.trimMs}) : kind = 'voice';
  const NativeAudioItem.silence({required this.path, required this.durationMs})
      : kind = 'silence',
        trimMs = null;

  final String kind;
  final String path;

  /// How long this item plays on the timeline.
  final int durationMs;

  /// When set, only the first [trimMs] of the file is used (the voice runs into the next one).
  final int? trimMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'kind': kind,
        'path': path,
        'durationMs': durationMs,
        'trimMs': ?trimMs,
      };
}

class NativeGroup {
  const NativeGroup({
    required this.index,
    required this.startMs,
    required this.durationMs,
    required this.checkpointFile,
    required this.segments,
    required this.audio,
    this.soundFadeStartMs,
  });

  final int index;
  final int startMs;
  final int durationMs;

  /// File name of this group's finished intermediate MP4, for example `grp_0.mp4`.
  final String checkpointFile;
  final List<NativeSegment> segments;
  final List<NativeAudioItem> audio;

  /// Where the background sound starts to fade out, relative to the group start. Only the last group has one.
  final int? soundFadeStartMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'index': index,
        'startMs': startMs,
        'durationMs': durationMs,
        'checkpointFile': checkpointFile,
        'segments': <Map<String, dynamic>>[for (final s in segments) s.toJson()],
        'audio': <Map<String, dynamic>>[for (final a in audio) a.toJson()],
        'soundFadeStartMs': ?soundFadeStartMs,
      };
}

class NativeSound {
  const NativeSound({required this.path, required this.volume, required this.fadeMs});

  final String path;

  /// 0 to 1.
  final double volume;
  final int fadeMs;

  Map<String, dynamic> toJson() => <String, dynamic>{'path': path, 'volume': volume, 'fadeMs': fadeMs};
}

/// What the Kotlin renderer reads (blueprint F130).
class NativeSpec {
  const NativeSpec({
    required this.width,
    required this.height,
    required this.fps,
    required this.rtl,
    required this.language,
    required this.captionStyle,
    required this.fontFamily,
    required this.fontPaths,
    required this.gradeMatrix,
    required this.outputPath,
    required this.checkpointDir,
    required this.groups,
    required this.silenceDurationsMs,
    this.sound,
  });

  final int width;
  final int height;
  final int fps;
  final bool rtl;
  final String language;
  final String captionStyle;
  final String fontFamily;
  final List<String> fontPaths;

  /// 4x4 colour matrix in column-major order, applied to (r, g, b, 1). The fourth column is the offset.
  final List<double> gradeMatrix;
  final String outputPath;
  final String checkpointDir;
  final List<NativeGroup> groups;
  final NativeSound? sound;

  /// Every silence length the audio sequences use, so the caller can create those files first.
  final Set<int> silenceDurationsMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'version': 1,
        'width': width,
        'height': height,
        'fps': fps,
        'rtl': rtl,
        'language': language,
        'captionStyle': captionStyle,
        'fontFamily': fontFamily,
        'fontPaths': fontPaths,
        'gradeMatrix': gradeMatrix,
        'outputPath': outputPath,
        'checkpointDir': checkpointDir,
        'groups': <Map<String, dynamic>>[for (final g in groups) g.toJson()],
        'sound': sound?.toJson(),
      };

  /// Problems that would make the render fail or come out wrong. Empty means the spec is sound.
  List<String> validate() {
    final problems = <String>[];
    if (width <= 0 || height <= 0 || width.isOdd || height.isOdd) problems.add('size must be positive and even');
    if (fps <= 0) problems.add('fps must be positive');
    if (groups.isEmpty) problems.add('no segments to render');
    for (final g in groups) {
      if (g.segments.isEmpty) problems.add('group ${g.index} has no segments');
      var videoMs = 0;
      for (final s in g.segments) {
        if (s.durationMs <= 0) problems.add('group ${g.index} has a segment with no length');
        videoMs += s.durationMs;
      }
      if (videoMs != g.durationMs) problems.add('group ${g.index}: segments add up to $videoMs ms, not ${g.durationMs} ms');
      var audioMs = 0;
      for (final a in g.audio) {
        if (a.durationMs <= 0) problems.add('group ${g.index} has an audio item with no length');
        audioMs += a.durationMs;
      }
      if (audioMs != g.durationMs) problems.add('group ${g.index}: audio adds up to $audioMs ms, not ${g.durationMs} ms');
    }
    return problems;
  }
}

/// Builds the native spec from the platform-neutral one.
///
/// * [resolve] turns a media reference into an absolute file path.
/// * [soundRef] is the media reference of the cached library track (a user's own file comes from the choice).
/// * [silencePath] names the silence file of a given length; the files themselves are made by the renderer
///   from [NativeSpec.silenceDurationsMs] (see [silenceWav]).
/// * Segments are grouped three at a time, the checkpoint unit. Each group has ONE audio sequence: voices never
///   overlap, so each voice file is placed at its time and gaps are filled with silence, which makes the audio
///   exactly as long as the group's video. A voice that runs into the next one is cut at that point.
NativeSpec toNativeSpec(
  RenderSpec spec, {
  required String Function(String ref) resolve,
  required String Function(int ms) silencePath,
  required String outputPath,
  required String checkpointDir,
  String? soundRef,
  String fontFamily = 'sans-serif',
  List<String> fontPaths = const <String>[],
  int groupSize = nativeGroupSize,
}) {
  if (spec.segments.isEmpty) throw const NativeSpecException('no segments to render');
  final silences = <int>{};
  final groups = <NativeGroup>[];
  final totalEnd = spec.segments.last.endMs;
  final sound = spec.hasSound ? spec.sound! : null;
  final ref = sound == null ? null : (sound.source == SoundSource.user ? sound.userPath : soundRef);

  for (var i = 0; i * groupSize < spec.segments.length; i++) {
    final slice = spec.segments.skip(i * groupSize).take(groupSize).toList();
    final start = slice.first.startMs;
    final end = slice.last.endMs;
    for (var k = 1; k < slice.length; k++) {
      if (slice[k].startMs != slice[k - 1].endMs) {
        throw NativeSpecException('segments ${slice[k - 1].shotId} and ${slice[k].shotId} are not back to back');
      }
    }
    final isLast = (i + 1) * groupSize >= spec.segments.length;
    groups.add(NativeGroup(
      index: i,
      startMs: start,
      durationMs: end - start,
      checkpointFile: 'grp_$i.mp4',
      segments: <NativeSegment>[for (final s in slice) _segment(s, spec, resolve)],
      audio: _audioFor(spec.audioEvents, start, end, resolve, silencePath, silences),
      soundFadeStartMs: (isLast && sound != null) ? math.max(0, totalEnd - sound.fadeMs - start) : null,
    ));
  }

  return NativeSpec(
    width: spec.width,
    height: spec.height,
    fps: spec.fps,
    rtl: _isRtl(spec.language),
    language: spec.language,
    captionStyle: spec.captionStyle.name,
    fontFamily: fontFamily,
    fontPaths: fontPaths,
    gradeMatrix: gradeMatrix(spec.grade),
    outputPath: outputPath,
    checkpointDir: checkpointDir,
    groups: groups,
    silenceDurationsMs: silences,
    sound: (sound != null && ref != null)
        ? NativeSound(path: resolve(ref), volume: sound.volume / 100, fadeMs: sound.fadeMs)
        : null,
  );
}

const Set<String> _rtl = <String>{'ar', 'he', 'ur'};
bool _isRtl(String language) => _rtl.contains(language.split('_').first);

NativeSegment _segment(RenderSegment s, RenderSpec spec, String Function(String) resolve) {
  final captions = <NativeCaption>[
    for (final c in spec.captions)
      if (c.startMs < s.endMs && c.endMs > s.startMs)
        NativeCaption(
          startMs: math.max(c.startMs, s.startMs) - s.startMs,
          endMs: math.min(c.endMs, s.endMs) - s.startMs,
          text: c.text,
        ),
  ];
  if (s.kind == SegmentKind.clip) {
    return NativeSegment(type: 'clip', path: resolve(s.path), durationMs: s.durationMs, captions: captions);
  }
  final c = curveFor(s.motion);
  return NativeSegment(
    type: 'still',
    path: resolve(s.path),
    durationMs: s.durationMs,
    scale0: c.scale0,
    scale1: c.scale1,
    x0: c.x0,
    x1: c.x1,
    captions: captions,
  );
}

List<NativeAudioItem> _audioFor(
  List<AudioEvent> all,
  int start,
  int end,
  String Function(String) resolve,
  String Function(int) silencePath,
  Set<int> silences,
) {
  final events = <AudioEvent>[
    for (final e in all)
      if (e.offsetMs >= start && e.offsetMs < end) e,
  ]..sort((a, b) => a.offsetMs.compareTo(b.offsetMs));

  final items = <NativeAudioItem>[];
  var cursor = start;
  void gap(int ms) {
    if (ms <= 0) return;
    silences.add(ms);
    items.add(NativeAudioItem.silence(path: silencePath(ms), durationMs: ms));
  }

  for (var i = 0; i < events.length; i++) {
    final e = events[i];
    if (e.offsetMs < cursor) {
      throw NativeSpecException('voices overlap at ${e.offsetMs} ms');
    }
    gap(e.offsetMs - cursor);
    final limit = i + 1 < events.length ? events[i + 1].offsetMs : end;
    final room = limit - e.offsetMs;
    if (room <= 0) throw NativeSpecException('voices overlap at ${e.offsetMs} ms');
    if (e.durationMs <= room) {
      items.add(NativeAudioItem.voice(path: resolve(e.path), durationMs: e.durationMs));
      cursor = e.offsetMs + e.durationMs;
    } else {
      items.add(NativeAudioItem.voice(path: resolve(e.path), durationMs: room, trimMs: room));
      cursor = limit;
    }
  }
  gap(end - cursor);
  return items;
}

/// The colour grade as a 4x4 matrix, column-major, for Media3's RGB matrix effect (applied to r, g, b, 1).
///
/// It follows the web renderer's filter, so both give the same look: hue rotation, then saturation, then
/// contrast (CSS definitions). The optional tint is the web's soft-light overlay at 18% approximated as a
/// small offset; the exact amount is tuned at G2 and G15.
List<double> gradeMatrix(ColorGrade g) {
  var m = _identity3();
  if (g.hue.abs() > 0.01) m = _mul3(_hue(g.hue), m);
  if ((g.saturation - 1).abs() > 0.001) m = _mul3(_saturate(g.saturation), m);
  final c = g.contrast;
  final offset = <double>[0, 0, 0];
  if ((c - 1).abs() > 0.001) {
    m = <List<double>>[for (final row in m) <double>[for (final v in row) v * c]];
    for (var i = 0; i < 3; i++) {
      offset[i] += 0.5 - 0.5 * c;
    }
  }
  final tint = _parseTint(g.tint);
  if (tint != null) {
    for (var i = 0; i < 3; i++) {
      offset[i] += 0.0745 * (tint[i] - 0.5);
    }
  }
  return <double>[
    m[0][0], m[1][0], m[2][0], 0, //
    m[0][1], m[1][1], m[2][1], 0,
    m[0][2], m[1][2], m[2][2], 0,
    offset[0], offset[1], offset[2], 1,
  ];
}

List<double>? _parseTint(String? hex) {
  if (hex == null) return null;
  final m = RegExp(r'^#([0-9a-fA-F]{6})$').firstMatch(hex);
  if (m == null) return null;
  final v = int.parse(m.group(1)!, radix: 16);
  return <double>[((v >> 16) & 255) / 255, ((v >> 8) & 255) / 255, (v & 255) / 255];
}

List<List<double>> _identity3() => <List<double>>[
      <double>[1, 0, 0],
      <double>[0, 1, 0],
      <double>[0, 0, 1],
    ];

/// a * b
List<List<double>> _mul3(List<List<double>> a, List<List<double>> b) => <List<double>>[
      for (var r = 0; r < 3; r++)
        <double>[for (var c = 0; c < 3; c++) a[r][0] * b[0][c] + a[r][1] * b[1][c] + a[r][2] * b[2][c]],
    ];

List<List<double>> _saturate(double s) => <List<double>>[
      <double>[0.213 + 0.787 * s, 0.715 - 0.715 * s, 0.072 - 0.072 * s],
      <double>[0.213 - 0.213 * s, 0.715 + 0.285 * s, 0.072 - 0.072 * s],
      <double>[0.213 - 0.213 * s, 0.715 - 0.715 * s, 0.072 + 0.928 * s],
    ];

List<List<double>> _hue(double degrees) {
  final a = degrees * math.pi / 180;
  final c = math.cos(a);
  final s = math.sin(a);
  return <List<double>>[
    <double>[0.213 + c * 0.787 - s * 0.213, 0.715 - c * 0.715 - s * 0.715, 0.072 - c * 0.072 + s * 0.928],
    <double>[0.213 - c * 0.213 + s * 0.143, 0.715 + c * 0.285 + s * 0.140, 0.072 - c * 0.072 - s * 0.283],
    <double>[0.213 - c * 0.213 - s * 0.787, 0.715 - c * 0.715 + s * 0.715, 0.072 + c * 0.928 + s * 0.072],
  ];
}

/// A silent 16-bit mono WAV of [ms] milliseconds, used to fill gaps in the audio sequence.
Uint8List silenceWav(int ms, {int sampleRate = 44100}) {
  if (ms <= 0) throw ArgumentError.value(ms, 'ms', 'must be positive');
  final samples = (sampleRate * ms / 1000).round();
  final dataBytes = samples * 2;
  final out = ByteData(44 + dataBytes);
  void tag(int offset, String s) {
    for (var i = 0; i < 4; i++) {
      out.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  out.setUint32(4, 36 + dataBytes, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  out.setUint32(16, 16, Endian.little);
  out.setUint16(20, 1, Endian.little); // PCM
  out.setUint16(22, 1, Endian.little); // mono
  out.setUint32(24, sampleRate, Endian.little);
  out.setUint32(28, sampleRate * 2, Endian.little);
  out.setUint16(32, 2, Endian.little);
  out.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  out.setUint32(40, dataBytes, Endian.little);
  return out.buffer.asUint8List();
}

/// The length of a PCM WAV file in milliseconds, or null when the bytes are not a readable WAV.
int? wavDurationMs(Uint8List bytes) {
  if (bytes.length < 44) return null;
  final d = ByteData.sublistView(bytes);
  String tag(int o) => String.fromCharCodes(bytes.sublist(o, o + 4));
  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') return null;
  var offset = 12;
  int? byteRate;
  while (offset + 8 <= bytes.length) {
    final id = tag(offset);
    final size = d.getUint32(offset + 4, Endian.little);
    if (id == 'fmt ' && offset + 8 + 12 <= bytes.length) {
      byteRate = d.getUint32(offset + 8 + 8, Endian.little);
    } else if (id == 'data') {
      if (byteRate == null || byteRate <= 0) return null;
      final available = math.min(size, bytes.length - offset - 8);
      return (available * 1000 / byteRate).round();
    }
    offset += 8 + size + (size.isOdd ? 1 : 0);
  }
  return null;
}
