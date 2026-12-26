// Gate G15 test harness (throwaway, never merged into main). It drives the app's real Android renderer with
// pictures and tones made on the phone, and shows the time taken, the ABIs and any resume.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:videomilla/core/logic/native_render_spec.dart';
import 'package:videomilla/core/models/render_spec.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/platform/android/foreground_service.dart';
import 'package:videomilla/platform/android/native_renderer.dart';
import 'package:videomilla/platform/android/render_bridge.dart';

const List<(String, String)> _scripts = <(String, String)>[
  ('Latin', 'The quick brown fox — Ça va très bien'),
  ('Cyrillic', 'Съешь ещё этих мягких булок'),
  ('Devanagari', 'क्षत्रिय ज्ञान श्रद्धा हिन्दी'),
  ('Thai', 'ที่นี่มีน้ำใจและความรู้'),
  ('Arabic', 'لا إله في المدينة ١٢٣'),
  ('Hebrew', 'שָׁלוֹם עוֹלָם 2026'),
  ('Bengali', 'বাংলা ভাষায় শিক্ষা ক্ষমতা'),
  ('Urdu', 'اُردو زبان میں کہانی'),
  ('Japanese', '今日はいい天気ですね。'),
  ('Korean', '오늘 날씨가 정말 좋네요.'),
  ('Chinese', '今天天氣很好，我們去公園。'),
];

const int _segmentMs = 3000;

void main() => runApp(const Directionality(textDirection: TextDirection.ltr, child: _Harness()));

class _Harness extends StatefulWidget {
  const _Harness();

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  final MethodChannelRenderBridge _bridge = MethodChannelRenderBridge();
  final List<String> _log = <String>[];
  String _progress = '';
  bool _busy = false;
  late final Directory _dir;
  late final NativeRenderer _renderer;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    _dir = await Directory('${(await getApplicationSupportDirectory()).path}/g15').create(recursive: true);
    _renderer = NativeRenderer(
      bridge: _bridge,
      host: ForegroundServiceHost(_bridge),
      mediaPath: (ref) => '${_dir.path}/${ref.replaceAll('/', '_')}',
      cacheDir: getTemporaryDirectory,
    );
    _say('ABIs: ${(await _bridge.supportedAbis()).join(', ')}');
    _say('Free: ${(await _bridge.freeBytes()) ~/ (1024 * 1024)} MB');
    _say('Hardware encoder: ${await _bridge.hasHardwareEncoder()}');
  }

  void _say(String line) {
    if (mounted) setState(() => _log.add(line));
  }

  // Inputs are made once and kept, so a render stopped by closing the app can resume.
  Future<String> _picture(int i) async {
    final ref = 'pic$i.png';
    final file = File('${_dir.path}/$ref');
    if (await file.exists()) return ref;
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    canvas.drawRect(const Rect.fromLTWH(0, 0, 720, 1280), Paint()..color = Color.fromARGB(255, 40 + (i * 67) % 180, 40 + (i * 31) % 160, 90 + (i * 47) % 150));
    for (var x = 60; x < 720; x += 120) {
      for (var y = 60; y < 1280; y += 120) {
        canvas.drawCircle(Offset(x.toDouble(), y.toDouble()), 14, Paint()..color = const Color.fromARGB(120, 255, 255, 255));
      }
    }
    final text = TextPainter(text: TextSpan(text: '${i + 1}', style: const TextStyle(fontSize: 260, color: Color.fromARGB(255, 255, 255, 255))), textDirection: TextDirection.ltr)..layout();
    text.paint(canvas, Offset((720 - text.width) / 2, 360));
    final image = await rec.endRecording().toImage(720, 1280);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    await file.writeAsBytes(png!.buffer.asUint8List(), flush: true);
    return ref;
  }

  // A short loud beep at the very start: it should be heard exactly as the picture changes.
  Future<String> _beep() async {
    const ref = 'beep.wav';
    final file = File('${_dir.path}/$ref');
    if (await file.exists()) return ref;
    final bytes = silenceWav(2500);
    final data = ByteData.sublistView(bytes);
    for (var s = 0; s < 44100 ~/ 5; s++) {
      data.setInt16(44 + s * 2, (s ~/ 25).isEven ? 12000 : -12000, Endian.little);
    }
    await file.writeAsBytes(bytes, flush: true);
    return ref;
  }

  Future<RenderSpec> _spec(int count, {String? clipRef, int clipMs = 0}) async {
    final segments = <RenderSegment>[];
    final audio = <AudioEvent>[];
    final captions = <Caption>[];
    var at = 0;
    const motions = <MotionKind>[MotionKind.zoomIn, MotionKind.zoomOut, MotionKind.panLeft, MotionKind.panRight];
    final beep = await _beep();
    if (clipRef != null) {
      segments.add(RenderSegment(shotId: 'clip', kind: SegmentKind.clip, path: clipRef, startMs: 0, durationMs: clipMs));
      captions.add(Caption(startMs: 0, endMs: clipMs, text: 'This part is a video clip'));
      at = clipMs;
    }
    for (var i = 0; i < count; i++) {
      final (name, sample) = _scripts[i % _scripts.length];
      segments.add(RenderSegment(shotId: 's$i', kind: SegmentKind.still, path: await _picture(i % _scripts.length), startMs: at, durationMs: _segmentMs, motion: motions[i % motions.length]));
      audio.add(AudioEvent(path: beep, offsetMs: at, durationMs: 2500));
      captions.add(Caption(startMs: at, endMs: at + _segmentMs, text: '$name: $sample'));
      at += _segmentMs;
    }
    return RenderSpec(width: 720, height: 1280, segments: segments, audioEvents: audio, captions: captions, totalMs: at);
  }

  Future<bool> _run(String label, String project, Future<RenderSpec> Function() build) async {
    if (_busy) return false;
    setState(() => _busy = true);
    try {
      final spec = await build();
      final watch = Stopwatch()..start();
      int? firstDone;
      final result = await _renderer.render(spec, projectId: project, onProgress: (p) {
        firstDone ??= p.segmentsDone;
        if (mounted) setState(() => _progress = '${(p.fraction * 100).round()}% · ${p.segmentsDone} groups done');
      });
      watch.stop();
      final seconds = watch.elapsedMilliseconds / 1000;
      final ratio = seconds / (spec.totalMs / 1000);
      _say('$label: ${seconds.toStringAsFixed(1)} s for ${spec.totalMs ~/ 1000} s of video = ${ratio.toStringAsFixed(2)}x (limit 6x)');
      if ((firstDone ?? 0) > 0) _say('$label resumed: $firstDone groups were already done');
      await _bridge.saveToGallery('${_dir.path}/${result.path.replaceAll('/', '_')}', 'g15_$project.mp4');
      _say('$label saved to the gallery as g15_$project.mp4');
      return true;
    } on Object catch (e) {
      _say('$label FAILED: $e');
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // A new name every time, so tests 1 to 3 always render from scratch and the time is real.
  String _fresh(String name) => '$name-${DateTime.now().millisecondsSinceEpoch}';

  Future<void> _clipTest() async {
    final done = <File>[
      await for (final f in _dir.list())
        if (f is File && f.path.split('/').last.startsWith('captions-') && f.path.endsWith('_render.mp4')) f,
    ]..sort((a, b) => a.path.compareTo(b.path));
    if (done.isEmpty) {
      _say('Run test 1 first');
      return;
    }
    // Only 6 s of the 33 s captions video is asked for: the result must be 15 s long.
    final ref = done.last.path.split('/').last;
    await _run('Clip', _fresh('clip'), () => _spec(3, clipRef: ref, clipMs: 6000));
  }

  // Keeps one name until its video is finished AND shown here, so a closed app can carry on.
  Future<void> _resumeTest() async {
    final marker = File('${_dir.path}/resume.txt');
    final name = await marker.exists() ? await marker.readAsString() : _fresh('resume');
    await marker.writeAsString(name, flush: true);
    final ok = await _run('Close-the-app', name, () => _spec(30));
    if (ok) await marker.delete();
  }

  Widget _button(String label, VoidCallback onTap) => GestureDetector(
        onTap: _busy ? null : onTap,
        child: Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(18),
          color: _busy ? const Color(0xFF888888) : const Color(0xFF4338CA),
          child: Text(label, style: const TextStyle(fontSize: 17, color: Color(0xFFFFFFFF))),
        ),
      );

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: const Color(0xFFFFFFFF),
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
                      _button('1. Captions test (33 s)', () => _run('Captions', _fresh('captions'), () => _spec(_scripts.length))),
              _button('2. Long test (90 s)', () => _run('Long', _fresh('long'), () => _spec(30))),
              _button('3. Clip test (run 1 first)', _clipTest),
              _button('4. Close-the-app test (90 s)', _resumeTest),
              Text(_progress, style: const TextStyle(fontSize: 17, color: Color(0xFF111114))),
              for (final line in _log) Padding(padding: const EdgeInsets.only(top: 8), child: Text(line, style: const TextStyle(fontSize: 15, color: Color(0xFF111114)))),
            ],
          ),
        ),
      );
}
