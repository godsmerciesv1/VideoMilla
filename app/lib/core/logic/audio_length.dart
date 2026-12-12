import 'dart:typed_data';

import 'package:videomilla/core/logic/native_render_spec.dart' show wavDurationMs;

/// The length of an audio file in milliseconds, or null when it cannot be read. Reads PCM WAV and MPEG audio
/// layer III (MP3), the two formats the voice services produce. Pure Dart, so Android can measure a cloud voice
/// without decoding it (the web measures with Web Audio instead).
int? audioDurationMs(Uint8List bytes, String mime) {
  final m = mime.toLowerCase();
  if (m.contains('wav') || m.contains('wave')) return wavDurationMs(bytes);
  if (m.contains('mpeg') || m.contains('mp3')) return mp3DurationMs(bytes);
  return wavDurationMs(bytes) ?? mp3DurationMs(bytes);
}

const List<int> _br1 = <int>[0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320];
const List<int> _br2 = <int>[0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160];
const List<List<int>> _rates = <List<int>>[
  <int>[11025, 12000, 8000], // MPEG 2.5
  <int>[0, 0, 0],
  <int>[22050, 24000, 16000], // MPEG 2
  <int>[44100, 48000, 32000], // MPEG 1
];

/// Walks the MP3 frames and adds up their lengths (exact for constant and variable bit rate alike).
int? mp3DurationMs(Uint8List b) {
  var pos = 0;
  if (b.length >= 10 && b[0] == 0x49 && b[1] == 0x44 && b[2] == 0x33) {
    pos = 10 + ((b[6] & 0x7f) << 21 | (b[7] & 0x7f) << 14 | (b[8] & 0x7f) << 7 | (b[9] & 0x7f)); // ID3v2 tag
  }
  var seconds = 0.0;
  var frames = 0;
  while (pos + 4 <= b.length) {
    final h = b[pos] << 24 | b[pos + 1] << 16 | b[pos + 2] << 8 | b[pos + 3];
    final sync = (h >> 21) & 0x7ff;
    final version = (h >> 19) & 3; // 0 = 2.5, 2 = 2, 3 = 1
    final layer = (h >> 17) & 3; // 1 = layer III
    final brIndex = (h >> 12) & 15;
    final srIndex = (h >> 10) & 3;
    final padding = (h >> 9) & 1;
    final valid = sync == 0x7ff && version != 1 && layer == 1 && brIndex != 0 && brIndex != 15 && srIndex != 3;
    if (!valid) {
      pos++;
      continue;
    }
    final sampleRate = _rates[version][srIndex];
    final bitrate = (version == 3 ? _br1[brIndex] : _br2[brIndex]) * 1000;
    final samples = version == 3 ? 1152 : 576;
    final length = (version == 3 ? 144 : 72) * bitrate ~/ sampleRate + padding;
    if (length < 4) {
      pos++;
      continue;
    }
    seconds += samples / sampleRate;
    frames++;
    pos += length;
  }
  return frames == 0 ? null : (seconds * 1000).round();
}
