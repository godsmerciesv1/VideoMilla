import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/render_spec.dart';
import 'package:videomilla/core/models/sound_choice.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/core/services/render_service.dart';
import 'package:videomilla/platform/shared/kv_backend.dart';
import 'package:videomilla/platform/shared/web_render_plan.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:web/web.dart' as web;

const List<String> _probeCodecs = <String>['avc1.640028', 'avc1.4d0028', 'avc1.42001f'];

/// The in-browser renderer (blueprint F127). The Dart side prepares everything the browser worker needs and
/// keeps the checkpoints; the drawing and encoding happen in `js/render_worker.js` on an OffscreenCanvas, and the
/// audio is mixed on the page by `js/audio_mix.js`.
///
/// Checkpoints are groups of encoded packets, saved as the worker finishes them under
/// `<projectId>/render_<fingerprint>/group_<n>`. The fingerprint covers the plan and the content of every
/// picture, clip and audio file, so an edited shot never reuses a stale checkpoint. After a reload the same
/// render continues from the first missing group. Checkpoints of older renders are deleted when a new one starts.
///
/// Unproven until gate G1 (speed, caption shaping, encoders on the Redmi A5).
class WebRenderer implements RenderService, RenderHost {
  @override
  Future<void> moveToBackground() async {} // a browser tab cannot be sent away, and leaving it is warned about

  WebRenderer(
    this._store,
    this._checkpoints, {
    this.workerUrl = 'js/render_worker.js',
    this.fonts = const <Map<String, String>>[],
    this.fontFamily = 'sans-serif',
  });

  final ProjectStore _store;
  final KvBackend _checkpoints;
  final String workerUrl;

  /// Caption fonts to load in the worker, each `{family, url, weight}`. The asset files arrive with batch p7a.
  final List<Map<String, String>> fonts;
  final String fontFamily;

  web.Worker? _worker;
  Completer<void>? _cancelled;

  // ---- support ----

  @override
  Future<RenderSupport> probe() async {
    for (final name in const <String>['VideoEncoder', 'AudioEncoder', 'OffscreenCanvas', 'Worker']) {
      if (!globalContext.hasProperty(name.toJS).toDart) return RenderSupport.noWebCodecs;
    }
    try {
      final encoder = globalContext.getProperty<JSObject>('VideoEncoder'.toJS);
      for (final codec in _probeCodecs) {
        final config = <String, Object>{'codec': codec, 'width': 720, 'height': 1280, 'framerate': 25}.jsify();
        final result = await encoder.callMethod<JSPromise<JSObject>>('isConfigSupported'.toJS, config).toDart;
        if (result.getProperty<JSBoolean>('supported'.toJS).toDart) return RenderSupport.supported;
      }
    } on Object {
      return RenderSupport.noEncoder;
    }
    return RenderSupport.noEncoder;
  }

  // ---- rendering ----

  @override
  Future<RenderResult> render(
    RenderSpec spec, {
    required String projectId,
    void Function(RenderProgress progress)? onProgress,
    int resumeFrom = 0,
  }) async {
    if (_worker != null) throw const AppError.renderFailed(detail: 'already_running');
    final support = await probe();
    if (support != RenderSupport.supported) throw AppError.unsupportedBrowser(detail: support.name);
    try {
      return await _render(spec, projectId, onProgress, allowRestart: true);
    } finally {
      _worker?.terminate();
      _worker = null;
    }
  }

  Future<RenderResult> _render(
    RenderSpec spec,
    String projectId,
    void Function(RenderProgress progress)? onProgress, {
    required bool allowRestart,
  }) async {
    onProgress?.call(const RenderProgress(fraction: 0, phase: RenderPhase.preparing));
    final plan = buildWebPlan(spec, soundRef: await _soundRef(spec.sound), fonts: fonts, fontFamily: fontFamily);
    final groups = plan['groups'] as List<dynamic>;
    final groupCount = groups.length;
    final segmentCount = spec.segments.length;

    // Read every file once: the fingerprint needs the content, and the worker needs the bytes.
    final refs = <String>{...videoAssetsFor(plan, Iterable<int>.generate(groupCount)), ...audioAssetsFor(plan)};
    final bytes = <String, Uint8List>{};
    for (final ref in refs) {
      final b = await _store.readMedia(ref);
      if (b == null || b.isEmpty) throw const AppError.renderFailed(detail: 'missing_media');
      bytes[ref] = b;
    }
    final key = _fingerprint(plan, bytes);
    final prefix = '$projectId/render_$key/';
    await _dropOtherCheckpoints(projectId, prefix);

    final done = <int, Uint8List>{};
    for (var i = 0; i < groupCount; i++) {
      final saved = await _checkpoints.getBytes(KvStores.checkpoints, '${prefix}group_$i');
      if (saved != null && saved.isNotEmpty) done[i] = saved;
    }
    final pending = <int>[for (var i = 0; i < groupCount; i++) if (!done.containsKey(i)) i];

    final audio = await _mixAudio(plan, bytes);

    final transfer = <JSAny>[];
    final assets = JSObject();
    if (pending.isNotEmpty) {
      for (final ref in videoAssetsFor(plan, pending)) {
        final buffer = Uint8List.fromList(bytes[ref]!).buffer.toJS;
        assets.setProperty(ref.toJS, buffer);
        transfer.add(buffer);
      }
    }
    final doneObject = JSObject();
    for (final entry in done.entries) {
      final buffer = Uint8List.fromList(entry.value).buffer.toJS;
      doneObject.setProperty('${entry.key}'.toJS, buffer);
      transfer.add(buffer);
    }
    JSObject? audioObject;
    if (audio != null) {
      audioObject = audio;
      transfer.add(audio.getProperty<JSAny>('data'.toJS));
    }

    final finished = Completer<Uint8List>();
    final saves = <Future<void>>[];
    final worker = web.Worker(workerUrl.toJS, web.WorkerOptions(type: 'module'));
    _worker = worker;
    _cancelled = Completer<void>();

    worker.onmessage = ((web.MessageEvent event) {
      final data = event.data as JSObject;
      final type = data.getProperty<JSString>('type'.toJS).toDart;
      switch (type) {
        case 'progress':
          final fraction = data.getProperty<JSNumber>('fraction'.toJS).toDartDouble;
          final joining = data.getProperty<JSString>('phase'.toJS).toDart == 'joining';
          onProgress?.call(RenderProgress(
            fraction: fraction,
            phase: joining ? RenderPhase.joining : RenderPhase.encoding,
            segmentsDone: (fraction / 0.97 * segmentCount).floor().clamp(0, segmentCount),
          ));
        case 'group':
          final index = data.getProperty<JSNumber>('index'.toJS).toDartInt;
          final packed = data.getProperty<JSArrayBuffer>('data'.toJS).toDart.asUint8List();
          // A checkpoint that cannot be saved (storage full) must not fail the render itself.
          saves.add(_checkpoints.putBytes(KvStores.checkpoints, '${prefix}group_$index', packed).catchError((Object _) {}));
        case 'done':
          if (!finished.isCompleted) finished.complete(data.getProperty<JSArrayBuffer>('data'.toJS).toDart.asUint8List());
        case 'error':
          final code = data.getProperty<JSString>('code'.toJS).toDart;
          if (!finished.isCompleted) finished.completeError(_errorFor(code));
        default:
          break; // warnings (for example a missing font) are not failures
      }
    }).toJS;
    worker.onerror = ((web.Event _) {
      if (!finished.isCompleted) finished.completeError(const AppError.renderFailed(detail: 'worker_crashed'));
    }).toJS;

    final message = JSObject()
      ..setProperty('type'.toJS, 'init'.toJS)
      ..setProperty('plan'.toJS, plan.jsify())
      ..setProperty('assets'.toJS, assets)
      ..setProperty('done'.toJS, doneObject)
      ..setProperty('audio'.toJS, audioObject);
    worker.postMessage(message, transfer.toJS);

    try {
      final mp4 = await Future.any<Uint8List>(<Future<Uint8List>>[
        finished.future,
        _cancelled!.future.then<Uint8List>((_) => throw const AppError.renderFailed(detail: 'cancelled')),
      ]);
      await Future.wait(saves);
      final ref = await _store.putMedia(projectId, 'final_$key.mp4', mp4);
      await _deleteCheckpoints(prefix);
      return RenderResult(path: ref, durationMs: spec.totalMs);
    } on AppError catch (e) {
      // Groups from different runs were encoded with different settings: start again from nothing, once.
      if (e.detail == 'config_mismatch' && allowRestart) {
        worker.terminate();
        _worker = null;
        await _deleteCheckpoints(prefix);
        return _render(spec, projectId, onProgress, allowRestart: false);
      }
      rethrow;
    }
  }

  AppError _errorFor(String code) {
    switch (code) {
      case 'unsupported':
      case 'no_video_encoder':
      case 'no_audio_encoder':
        return AppError.unsupportedBrowser(detail: code);
      default:
        return AppError.renderFailed(detail: code);
    }
  }

  Future<String?> _soundRef(SoundChoice? sound) async {
    if (sound == null || sound.source == SoundSource.none) return null;
    final ref = sound.source == SoundSource.user ? sound.userPath : await _store.readMeta('sound_ref:${sound.trackId}');
    if (ref == null || ref.isEmpty) throw const AppError.renderFailed(detail: 'sound_not_downloaded');
    return ref;
  }

  Future<JSObject?> _mixAudio(Map<String, dynamic> plan, Map<String, Uint8List> bytes) async {
    final events = plan['audio'] as List<dynamic>;
    final sound = plan['sound'];
    if (events.isEmpty && sound == null) return null;
    final assets = JSObject();
    for (final ref in audioAssetsFor(plan)) {
      assets.setProperty(ref.toJS, Uint8List.fromList(bytes[ref]!).buffer.toJS);
    }
    try {
      return await globalContext
          .callMethod<JSPromise<JSObject?>>('videoMillaMixAudio'.toJS, events.jsify(), (sound as Map<String, dynamic>?).jsify(), (plan['totalMs'] as int).toJS, assets)
          .toDart;
    } on Object {
      throw const AppError.renderFailed(detail: 'audio_mix_failed');
    }
  }

  // ---- checkpoints ----

  /// Identifies one render: the plan plus the content of every file it uses (length and a sample of the start
  /// and end, which differ whenever a picture or clip was regenerated).
  String _fingerprint(Map<String, dynamic> plan, Map<String, Uint8List> bytes) {
    final out = BytesBuilder()..add(utf8.encode(jsonEncode(plan)));
    for (final ref in bytes.keys.toList()..sort()) {
      final b = bytes[ref]!;
      out
        ..add(utf8.encode('|$ref|${b.length}|'))
        ..add(b.sublist(0, b.length < 2048 ? b.length : 2048))
        ..add(b.sublist(b.length < 2048 ? 0 : b.length - 2048));
    }
    return sha256.convert(out.takeBytes()).toString().substring(0, 24);
  }

  Future<void> _dropOtherCheckpoints(String projectId, String keep) async {
    for (final k in await _checkpoints.keys(KvStores.checkpoints, prefix: '$projectId/render_')) {
      if (!k.startsWith(keep)) await _checkpoints.delete(KvStores.checkpoints, k);
    }
  }

  Future<void> _deleteCheckpoints(String prefix) async {
    for (final k in await _checkpoints.keys(KvStores.checkpoints, prefix: prefix)) {
      await _checkpoints.delete(KvStores.checkpoints, k);
    }
  }

  @override
  Future<void> cancel() async {
    final c = _cancelled;
    if (c != null && !c.isCompleted) c.complete();
    _worker?.terminate();
  }

  // ---- keeping the tab alive ----

  @override
  Future<void> keepAlive() async {
    try {
      await WakelockPlus.enable();
    } on Object {
      // Not every browser has a wake lock; the checkpoints still protect the work.
    }
    web.window.onbeforeunload = ((web.Event e) => e.preventDefault()).toJS;
  }

  @override
  Future<void> release() async {
    try {
      await WakelockPlus.disable();
    } on Object {
      // Nothing to release.
    }
    web.window.onbeforeunload = null;
  }

  @override
  Stream<void> get timeouts => const Stream<void>.empty();
}
