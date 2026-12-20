import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/logic/render_plan.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/sound_choice.dart';
import 'package:videomilla/core/models/style_preset.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/core/services/render_service.dart';

enum RenderStage { idle, checking, rendering, done, failed, canceled, unsupported }

@immutable
class RenderStatus {
  const RenderStatus({
    this.stage = RenderStage.idle,
    this.fraction = 0,
    this.phase = RenderPhase.preparing,
    this.segmentsDone = 0,
    this.resultPath,
    this.durationMs,
    this.fallbackPath,
    this.timedOut = false,
    this.support,
    this.error,
  });

  final RenderStage stage;
  final double fraction;
  final RenderPhase phase;
  final int segmentsDone;
  final String? resultPath;
  final int? durationMs;

  /// The images-and-audio archive made when the video could not be rendered.
  final String? fallbackPath;

  /// The system ended the background work (Android 15). Progress is saved: tap Resume.
  final bool timedOut;
  final RenderSupport? support;
  final AppError? error;

  bool get busy => stage == RenderStage.checking || stage == RenderStage.rendering;

  /// The images-and-audio export is offered when rendering is impossible or failed.
  bool get canExportFallback => stage == RenderStage.unsupported || stage == RenderStage.failed;

  RenderStatus copyWith({
    RenderStage? stage,
    double? fraction,
    RenderPhase? phase,
    int? segmentsDone,
    String? resultPath,
    int? durationMs,
    String? fallbackPath,
    bool? timedOut,
    RenderSupport? support,
    AppError? error,
    bool clearError = false,
  }) =>
      RenderStatus(
        stage: stage ?? this.stage,
        fraction: fraction ?? this.fraction,
        phase: phase ?? this.phase,
        segmentsDone: segmentsDone ?? this.segmentsDone,
        resultPath: resultPath ?? this.resultPath,
        durationMs: durationMs ?? this.durationMs,
        fallbackPath: fallbackPath ?? this.fallbackPath,
        timedOut: timedOut ?? this.timedOut,
        support: support ?? this.support,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Loads the style preset (colour grade) for a style. Supplied by the app, which reads the bundled styles file.
typedef StyleLoader = Future<StylePreset> Function(StyleId id);

/// Render state and progress (blueprint F158): start, cancel, resume, the images-and-audio fallback, save and share.
/// Rendering is free and happens on the device or in the browser.
class RenderProvider {
  RenderProvider(
    this._store,
    this._render,
    this._host,
    this._files,
    this._current,
    this._style, {
    this.minFreeBytes = 200 * 1024 * 1024,
  }) {
    _timeouts = _host.timeouts.listen((_) {
      if (view.value.busy) view.value = view.value.copyWith(timedOut: true);
    });
  }

  final ProjectStore _store;
  final RenderService _render;
  final RenderHost _host;
  final FileService _files;
  final CurrentProjectProvider _current;
  final StyleLoader _style;
  final int minFreeBytes;
  StreamSubscription<void>? _timeouts;
  bool _starting = false;

  final ValueNotifier<RenderStatus> view = ValueNotifier<RenderStatus>(const RenderStatus());

  /// Whether this device or browser can render, checked before Render is offered.
  Future<RenderSupport> probe() async {
    try {
      final s = await _render.probe();
      if (s != RenderSupport.supported) view.value = view.value.copyWith(stage: RenderStage.unsupported, support: s);
      return s;
    } on Object {
      return RenderSupport.supported;
    }
  }

  /// Renders the open project. Starting again after an interruption resumes from the saved checkpoints.
  Future<void> start({SoundChoice? sound}) async {
    if (_starting || view.value.busy) return;
    final project = _current.project;
    if (project == null) return;
    _starting = true;
    view.value = RenderStatus(stage: RenderStage.checking, fraction: view.value.fraction, segmentsDone: view.value.segmentsDone);
    var hosting = false;
    try {
      await _current.flush();
      final support = await _render.probe();
      if (support != RenderSupport.supported) {
        view.value = RenderStatus(stage: RenderStage.unsupported, support: support);
        return;
      }
      final free = await _files.freeBytes();
      if (free < minFreeBytes) throw const AppError.storageFull(detail: 'before_render');
      final shots = await _store.loadShots(project.id);
      final clips = await _store.loadClips(project.id);
      final style = await _style(project.styleId);
      final spec = buildRenderPlan(project: project, shots: shots, clips: clips, style: style, sound: sound);
      if (spec.segments.isEmpty) throw const AppError.renderFailed(detail: 'nothing_to_render');

      await _host.keepAlive();
      hosting = true;
      view.value = view.value.copyWith(stage: RenderStage.rendering, timedOut: false, clearError: true);
      final result = await _render.render(
        spec,
        projectId: project.id,
        resumeFrom: view.value.segmentsDone,
        onProgress: (p) {
          if (view.value.stage == RenderStage.rendering) {
            view.value = view.value.copyWith(fraction: p.fraction.clamp(0.0, 1.0).toDouble(), phase: p.phase, segmentsDone: p.segmentsDone);
          }
        },
      );
      view.value = RenderStatus(stage: RenderStage.done, fraction: 1, resultPath: result.path, durationMs: result.durationMs);
    } on AppError catch (e) {
      view.value = _failed(e);
    } on Object catch (e) {
      view.value = _failed(AppError.renderFailed(detail: '$e'));
    } finally {
      if (hosting) {
        try {
          await _host.release();
        } on Object {
          // Nothing to do: the work is already finished or failed.
        }
      }
      _starting = false;
    }
  }

  RenderStatus _failed(AppError e) {
    if (view.value.stage == RenderStage.canceled) return view.value;
    return RenderStatus(stage: RenderStage.failed, fraction: view.value.fraction, segmentsDone: view.value.segmentsDone, error: e);
  }

  /// Same as [start]: the renderer looks at what it has already saved.
  Future<void> resume({SoundChoice? sound}) => start(sound: sound);

  Future<void> cancel() async {
    if (!view.value.busy) return;
    view.value = view.value.copyWith(stage: RenderStage.canceled);
    try {
      await _render.cancel();
    } on Object {
      // The render ends on its own.
    }
  }

  /// Approved pictures and audio as one archive, when a video cannot be made.
  Future<bool> exportFallback() async {
    final project = _current.project;
    if (project == null) return false;
    try {
      final shots = await _store.loadShots(project.id);
      final ref = await _files.exportFallback(project, shots);
      view.value = view.value.copyWith(fallbackPath: ref);
      return true;
    } on AppError catch (e) {
      view.value = view.value.copyWith(error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(error: AppError.storageFull(detail: '$e'));
    }
    return false;
  }

  /// Saves the finished video to the gallery (Android) or downloads it (web). The display name, or null on failure.
  Future<String?> save() async {
    final path = view.value.resultPath;
    if (path == null) return null;
    try {
      return await _files.saveToGallery(path);
    } on AppError catch (e) {
      view.value = view.value.copyWith(error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(error: AppError.storageFull(detail: '$e'));
    }
    return null;
  }

  Future<bool> share() async {
    final path = view.value.resultPath ?? view.value.fallbackPath;
    if (path == null) return false;
    try {
      await _files.share(path, mimeType: view.value.resultPath != null ? 'video/mp4' : 'application/zip');
      return true;
    } on AppError catch (e) {
      view.value = view.value.copyWith(error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(error: AppError.offline(detail: '$e'));
    }
    return false;
  }

  void reset() => view.value = const RenderStatus();

  Future<void> dispose() async {
    await _timeouts?.cancel();
    view.dispose();
  }
}
