import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/logic/native_render_spec.dart';
import 'package:videomilla/core/models/render_spec.dart';
import 'package:videomilla/core/services/render_service.dart';
import 'package:videomilla/platform/android/render_bridge.dart';

/// Free space the renderer wants before it starts (intermediate files plus the final video).
const int minFreeBytesToRender = 200 * 1024 * 1024;

/// The Android renderer (blueprint F132): writes the native spec, hands it to the foreground service through
/// the bridge, maps the service's events to progress, and resumes from the checkpoint files a stopped render
/// left behind. The encoding itself is Kotlin (Media3), added in batch n2 and proven at gate G15.
class NativeRenderer implements RenderService {
  NativeRenderer({
    required this._bridge,
    required this._host,
    required this._mediaPath,
    required this._cacheDir,
    this.fontPathsFor,
    this.soundRefFor,
  });

  final RenderBridge _bridge;
  final RenderHost _host;
  final String? Function(String ref) _mediaPath;
  final Future<Directory> Function() _cacheDir;

  /// Caption font files for a content language, best first (the Kotlin renderer uses the first that loads and the
  /// system fonts fill any missing glyphs). The font files arrive with batch p7a.
  final List<String> Function(String language)? fontPathsFor;

  /// The media reference of the cached library track for a [RenderSpec] that uses one.
  final Future<String?> Function(RenderSpec spec)? soundRefFor;

  Completer<RenderResult>? _active;
  String? _activeProject;
  bool _busy = false;
  bool _cancelRequested = false;

  /// The media reference the finished video is stored under, so deleting the project deletes it.
  static String outputRef(String projectId) => '$projectId/render.mp4';

  @override
  Future<RenderSupport> probe() async {
    try {
      return await _bridge.hasHardwareEncoder() ? RenderSupport.supported : RenderSupport.noEncoder;
    } on Object {
      return RenderSupport.noEncoder;
    }
  }

  Future<Directory> _projectDir(String projectId) async {
    final root = await _cacheDir();
    return Directory('${root.path}/render/${safeName(projectId)}');
  }

  /// The folder name a project's intermediates use inside the cache.
  static String safeName(String s) => s.replaceAll(RegExp('[^A-Za-z0-9_-]'), '_');

  String _requirePath(String ref) {
    final path = _mediaPath(ref);
    if (path == null) throw const AppError.renderFailed(detail: 'media_unavailable');
    return path;
  }

  @override
  Future<RenderResult> render(
    RenderSpec spec, {
    required String projectId,
    void Function(RenderProgress progress)? onProgress,
    int resumeFrom = 0,
  }) async {
    if (_busy) throw const AppError.renderFailed(detail: 'already_rendering');
    _busy = true; // set before the first await, so two quick calls cannot both start
    _cancelRequested = false;
    _activeProject = projectId;
    try {
      return await _render(spec, projectId: projectId, onProgress: onProgress);
    } finally {
      _busy = false;
      _activeProject = null;
    }
  }

  Future<RenderResult> _render(
    RenderSpec spec, {
    required String projectId,
    void Function(RenderProgress progress)? onProgress,
  }) async {
    if (await probe() != RenderSupport.supported) throw const AppError.renderFailed(detail: 'no_encoder');
    if (await _bridge.freeBytes() < minFreeBytesToRender) throw const AppError.storageFull(detail: 'render');

    final dir = await _projectDir(projectId);
    final silenceDir = Directory('${(await _cacheDir()).path}/render/silence');
    final outRef = outputRef(projectId);

    final soundRef = await soundRefFor?.call(spec);
    final NativeSpec native;
    try {
      native = toNativeSpec(
        spec,
        resolve: _requirePath,
        silencePath: (ms) => '${silenceDir.path}/silence_$ms.wav',
        outputPath: _requirePath(outRef),
        checkpointDir: dir.path,
        soundRef: soundRef,
        fontPaths: fontPathsFor?.call(spec.language) ?? const <String>[],
      );
    } on NativeSpecException catch (e) {
      throw AppError.renderFailed(detail: e.message);
    }
    final problems = native.validate();
    if (problems.isNotEmpty) throw AppError.renderFailed(detail: problems.first);
    final (missing, signature) = await _scan(native);
    if (missing > 0) throw AppError.renderFailed(detail: 'missing_media:$missing');

    await dir.create(recursive: true);
    await File(native.outputPath).parent.create(recursive: true);
    await _writeSilences(silenceDir, native.silenceDurationsMs);
    final specFile = File('${dir.path}/spec.json');
    final text = jsonEncode(native.toJson());
    // The fingerprint covers the spec AND the size and time of every input file, so a picture or voice that was
    // regenerated under the same name is a different video.
    final fingerprint = sha256.convert(utf8.encode('$text|$signature')).toString();
    final shaFile = File('${dir.path}/spec.sha');
    final output = File(native.outputPath);
    final previous = await shaFile.exists() ? await shaFile.readAsString() : '';
    if (previous != fingerprint) {
      await _deleteCheckpoints(dir); // a different video: the old pieces do not belong to it
      if (await output.exists()) await output.delete(); // and neither does an old finished video
      await shaFile.writeAsString(fingerprint, flush: true);
    } else if (await output.exists() && await output.length() > 0) {
      // The service finished this very video while the app was closed (or it was rendered before): reuse it.
      await _deleteCheckpoints(dir);
      final total = native.groups.fold<int>(0, (sum, g) => sum + g.durationMs);
      onProgress?.call(RenderProgress(fraction: 1, phase: RenderPhase.joining, segmentsDone: native.groups.length));
      return RenderResult(path: outRef, durationMs: total);
    }
    await specFile.writeAsString(text, flush: true);
    final done = await _firstMissingGroup(dir, native.groups.length);

    if (_cancelRequested) throw const AppError.renderFailed(detail: 'canceled');
    final completer = Completer<RenderResult>();
    _active = completer;
    var groupsDone = done;
    StreamSubscription<RenderEvent>? sub;
    try {
      sub = _bridge.events.listen((e) {
        if (completer.isCompleted) return;
        switch (e) {
          case GroupDone(:final index):
            groupsDone = index + 1 > groupsDone ? index + 1 : groupsDone;
            onProgress?.call(RenderProgress(fraction: groupsDone / native.groups.length, segmentsDone: groupsDone));
          case RenderProgressEvent(:final fraction):
            onProgress?.call(RenderProgress(fraction: fraction, segmentsDone: groupsDone));
          case RenderDone(:final durationMs):
            onProgress?.call(RenderProgress(fraction: 1, phase: RenderPhase.joining, segmentsDone: native.groups.length));
            completer.complete(RenderResult(path: outRef, durationMs: durationMs > 0 ? durationMs : spec.totalMs));
          case RenderErrorEvent(:final code):
            completer.completeError(AppError.renderFailed(detail: code.isEmpty ? 'native_error' : code));
          case RenderTimeout():
            completer.completeError(const AppError.renderFailed(detail: 'service_timeout'));
        }
      });
      onProgress?.call(RenderProgress(fraction: native.groups.isEmpty ? 0 : done / native.groups.length, phase: RenderPhase.preparing, segmentsDone: done));
      await _host.keepAlive();
      await _bridge.startRender(specFile.path);
      final result = await completer.future;
      await _deleteCheckpoints(dir);
      return result;
    } on AppError {
      rethrow;
    } on Object catch (e) {
      throw AppError.renderFailed(detail: 'bridge:${e.runtimeType}');
    } finally {
      await sub?.cancel();
      _active = null;
      try {
        await _host.release();
      } on Object {
        // The service may already be gone; nothing more to release.
      }
    }
  }

  @override
  Future<void> cancel() async {
    if (_busy) _cancelRequested = true; // also stops a render that is still preparing
    final completer = _active;
    final project = _activeProject;
    try {
      await _bridge.cancel();
    } on Object {
      // Nothing to cancel natively.
    }
    if (completer != null && !completer.isCompleted) completer.completeError(const AppError.renderFailed(detail: 'canceled'));
    if (project != null) {
      final dir = await _projectDir(project);
      if (await dir.exists()) await _deleteCheckpoints(dir);
    }
  }

  /// How many input files are missing, and a signature of the rest (path, size, modified time).
  Future<(int, String)> _scan(NativeSpec spec) async {
    final paths = <String>{
      for (final g in spec.groups) ...<String>[
        for (final s in g.segments) s.path,
        for (final a in g.audio)
          if (a.kind == 'voice') a.path,
      ],
      if (spec.sound != null) spec.sound!.path,
    }.toList()
      ..sort();
    var missing = 0;
    final parts = <String>[];
    for (final p in paths) {
      final f = File(p);
      if (!await f.exists()) {
        missing++;
        continue;
      }
      final stat = await f.stat();
      parts.add('$p:${stat.size}:${stat.modified.millisecondsSinceEpoch}');
    }
    return (missing, parts.join(';'));
  }

  Future<void> _writeSilences(Directory dir, Set<int> durations) async {
    await dir.create(recursive: true);
    for (final ms in durations) {
      final file = File('${dir.path}/silence_$ms.wav');
      if (!await file.exists()) await file.writeAsBytes(silenceWav(ms), flush: true);
    }
  }

  Future<int> _firstMissingGroup(Directory dir, int groups) async {
    for (var i = 0; i < groups; i++) {
      final f = File('${dir.path}/grp_$i.mp4');
      if (!await f.exists() || await f.length() == 0) return i;
    }
    return groups;
  }

  Future<void> _deleteCheckpoints(Directory dir) async {
    if (!await dir.exists()) return;
    await for (final e in dir.list()) {
      final name = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (e is File && (name.startsWith('grp_') || name == 'spec.json')) await e.delete();
    }
  }
}
