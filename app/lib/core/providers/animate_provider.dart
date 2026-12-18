import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/logic/animation_planner.dart' as planner;
import 'package:videomilla/core/logic/dialogue_planner.dart';
import 'package:videomilla/core/models/clip.dart';
import 'package:videomilla/core/models/generation_job.dart';
import 'package:videomilla/core/models/motion_plan.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/providers/async_lock.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';
import 'package:videomilla/core/providers/job_attempts.dart';
import 'package:videomilla/core/services/clip_service.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/core/services/voice_service.dart';

enum SubmitOutcome { submitted, motionOnly, needsConfirmation, failed, noProject }

@immutable
class AnimateView {
  const AnimateView({
    this.shots = const <Shot>[],
    this.plan,
    this.confirmedHigh = false,
    this.allChecked = false,
    this.submitting = false,
    this.clips = const <String, Clip>{},
    this.errors = const <String, AppError>{},
    this.voiceOver = const <String>{},
    this.error,
  });

  final List<Shot> shots;
  final MotionPlan? plan;
  final bool confirmedHigh;
  final bool allChecked;
  final bool submitting;

  /// The latest clip of each shot, by shot id.
  final Map<String, Clip> clips;
  final Map<String, AppError> errors;

  /// Shots whose lip-sync did not work and play as a voice-over on a pan or zoom instead (the clip is refunded).
  final Set<String> voiceOver;
  final AppError? error;

  List<String> get selected => plan?.selectedShotIds ?? const <String>[];

  /// Shots that can be animated: they have an approved picture.
  List<Shot> get eligible => <Shot>[for (final s in shots) if (s.approved && s.hasImage) s];

  bool get needsHighConfirm => plan?.needsConfirmHigh ?? false;
  bool get needsAllConfirm => plan?.needsConfirmAll ?? false;

  /// The plan's confirmations are given (the red zone needs the button, choosing every shot needs the box too).
  bool get confirmed => (!needsHighConfirm || confirmedHigh) && (!needsAllConfirm || allChecked);

  bool get canSubmit => !submitting && plan != null && confirmed;

  AnimateView copyWith({
    List<Shot>? shots,
    MotionPlan? plan,
    bool? confirmedHigh,
    bool? allChecked,
    bool? submitting,
    Map<String, Clip>? clips,
    Map<String, AppError>? errors,
    Set<String>? voiceOver,
    AppError? error,
    bool clearError = false,
  }) =>
      AnimateView(
        shots: shots ?? this.shots,
        plan: plan ?? this.plan,
        confirmedHigh: confirmedHigh ?? this.confirmedHigh,
        allChecked: allChecked ?? this.allChecked,
        submitting: submitting ?? this.submitting,
        clips: clips ?? this.clips,
        errors: errors ?? this.errors,
        voiceOver: voiceOver ?? this.voiceOver,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Animation: the plan, the slider, the confirmations, line audio, clip submission, waiting and keep or reject
/// (blueprint F156).
class AnimateProvider {
  AnimateProvider(
    this._store,
    this._clips,
    this._voice,
    this._current, {
    this.pollEvery = const Duration(seconds: 5),
    this.autoPoll = true,
    String Function()? newId,
    DateTime Function()? now,
  })  : _attempts = JobAttempts(_store),
        _newId = newId ?? (() => const Uuid().v4()),
        _now = now ?? DateTime.now;

  final ProjectStore _store;
  final ClipGenerator _clips;
  final VoiceService _voice;
  final CurrentProjectProvider _current;
  final JobAttempts _attempts;
  final String Function() _newId;
  final DateTime Function() _now;
  final Duration pollEvery;
  final bool autoPoll;
  final AsyncLock _lock = AsyncLock();
  Timer? _timer;

  final ValueNotifier<AnimateView> view = ValueNotifier<AnimateView>(const AnimateView());

  String? get _projectId => _current.project?.id;

  // ---- loading and the slider ----

  Future<void> load() async {
    final id = _projectId;
    if (id == null) return;
    final shots = List<Shot>.of(await _store.loadShots(id))..sort((a, b) => a.order.compareTo(b.order));
    final clips = <String, Clip>{};
    for (final c in await _store.loadClips(id)) {
      final have = clips[c.shotId];
      if (have == null || c.createdAt.isAfter(have.createdAt)) clips[c.shotId] = c;
    }
    final failed = await _lipSyncFailed(id);
    final eligibleIds = <String>{for (final s in shots) if (s.approved && s.hasImage) s.id};
    var selected = <String>[for (final s in shots) if (s.motion == MotionKind.animate && eligibleIds.contains(s.id)) s.id];
    if (selected.isEmpty && clips.isEmpty) selected = <String>[for (final id in planner.autoSelect(shots)) if (eligibleIds.contains(id)) id];
    view.value = AnimateView(shots: shots, plan: planner.plan(shots, selected), clips: clips, voiceOver: failed);
    _startPolling();
  }

  void _replan(List<String> selected) {
    view.value = view.value.copyWith(plan: planner.plan(view.value.shots, selected), confirmedHigh: false, allChecked: false, clearError: true);
  }

  /// The AI's pick, among the shots that have an approved picture.
  List<String> get recommendedIds {
    final ok = <String>{for (final s in view.value.eligible) s.id};
    return <String>[for (final id in planner.autoSelect(view.value.shots)) if (ok.contains(id)) id];
  }

  void toggle(String shotId) {
    if (!view.value.eligible.any((s) => s.id == shotId)) return;
    final now = List<String>.of(view.value.selected);
    now.contains(shotId) ? now.remove(shotId) : now.add(shotId);
    _replan(now);
  }

  /// Moves the slider to [k] animated shots: adds the best remaining candidates or drops the weakest chosen ones.
  void setCount(int k) {
    final rank = planner.rankShots(view.value.shots);
    final ok = <String>{for (final s in view.value.eligible) s.id};
    final ranked = <String>[for (final id in rank) if (ok.contains(id)) id];
    final target = k.clamp(0, ranked.length);
    final chosen = <String>{...view.value.selected};
    while (chosen.length > target) {
      chosen.remove(ranked.lastWhere(chosen.contains));
    }
    for (final id in ranked) {
      if (chosen.length >= target) break;
      chosen.add(id);
    }
    _replan(<String>[for (final s in view.value.shots) if (chosen.contains(s.id)) s.id]);
  }

  /// "I understand, animate k shots for X credits" (the red zone).
  void confirmHigh() => view.value = view.value.copyWith(confirmedHigh: true);

  void setAllChecked(bool value) => view.value = view.value.copyWith(allChecked: value);

  // ---- submitting ----

  Future<Set<String>> _lipSyncFailed(String project) async {
    final raw = await _store.readMeta('lipsync_failed:$project') ?? '';
    return <String>{for (final x in raw.split(',')) if (x.isNotEmpty) x};
  }

  Future<void> _saveLipSyncFailed(String project, Set<String> ids) => _store.writeMeta('lipsync_failed:$project', ids.join(','));

  Future<void> _replaceShot(String projectId, String shotId, Shot Function(Shot) change) => _lock.run(() async {
        final fresh = await _store.loadShots(projectId);
        final next = <Shot>[for (final s in fresh) s.id == shotId ? change(s) : s];
        await _store.saveShots(projectId, next);
        if (_projectId == projectId) {
          final ordered = List<Shot>.of(next)..sort((a, b) => a.order.compareTo(b.order));
          view.value = view.value.copyWith(shots: ordered, plan: planner.plan(ordered, view.value.selected));
        }
      });

  /// Starts the clips for the chosen shots. Credits are reserved for all of them at once or not at all.
  Future<SubmitOutcome> submit() async {
    if (_projectId == null) return SubmitOutcome.noProject;
    if (!view.value.canSubmit) return SubmitOutcome.needsConfirmation;
    final selected = List<String>.of(view.value.selected);
    final shots = view.value.shots;
    for (final s in shots) {
      final wanted = selected.contains(s.id);
      if (wanted && s.motion != MotionKind.animate) {
        await _replaceShot(_projectId!, s.id, (x) => x.copyWith(motion: MotionKind.animate));
      } else if (!wanted && s.motion == MotionKind.animate) {
        await _replaceShot(_projectId!, s.id, (x) => x.copyWith(motion: MotionKind.zoomIn));
      }
    }
    if (selected.isEmpty) return SubmitOutcome.motionOnly;
    return _submitShots(selected, confirmHigh: view.value.confirmedHigh, confirmAll: view.value.allChecked);
  }

  /// Makes a clip for one shot again (a rejected or failed one). It is charged again.
  Future<SubmitOutcome> regenerate(String shotId) async {
    if (_projectId == null) return SubmitOutcome.noProject;
    await _replaceShot(_projectId!, shotId, (x) => x.copyWith(motion: MotionKind.animate));
    return _submitShots(<String>[shotId], confirmHigh: false, confirmAll: false);
  }

  Future<SubmitOutcome> _submitShots(List<String> ids, {required bool confirmHigh, required bool confirmAll}) async {
    final project = _current.project;
    if (project == null) return SubmitOutcome.noProject;
    view.value = view.value.copyWith(submitting: true, clearError: true);
    try {
      final allShots = List<Shot>.of(await _store.loadShots(project.id))..sort((a, b) => a.order.compareTo(b.order));
      final characters = await _store.loadCharacters(project.id);
      final failedSync = await _lipSyncFailed(project.id);

      // Voice for talking shots: each character's own voice, made before the clip is requested.
      var plans = planDialogue(shots: allShots, characters: characters, narratorVoiceId: project.narratorVoiceId, animatedShotIds: ids.toSet(), lipSyncFailed: failedSync);
      final audio = <String, VoiceFile>{};
      final fallback = <String>{};
      for (final p in plans.where((p) => ids.contains(p.shotId) && p.mode == ShotAudioMode.talking)) {
        final need = p.needs.first;
        try {
          audio[p.shotId] = await _voice.synthesize(
            text: need.text,
            voiceId: need.voiceId ?? 'default',
            language: project.contentLanguage,
            studio: false,
            key: GenerationJob.makeKey(projectId: project.id, shotId: p.shotId, kind: JobKind.tts, attempt: await _attempts.next('${project.id}:${p.shotId}:tts')),
            projectId: project.id,
          );
        } on AppError {
          fallback.add(p.shotId); // no line audio: this shot becomes a voice-over on a moving picture
        }
      }
      if (fallback.isNotEmpty) {
        failedSync.addAll(fallback);
        await _saveLipSyncFailed(project.id, failedSync);
        plans = planDialogue(shots: allShots, characters: characters, narratorVoiceId: project.narratorVoiceId, animatedShotIds: ids.toSet(), lipSyncFailed: failedSync);
      }

      final requests = <ClipRequest>[];
      for (final id in ids) {
        final shot = allShots.where((s) => s.id == id).firstOrNull;
        final imageRef = shot?.imagePath;
        final frame = imageRef == null ? null : await _store.readMedia(imageRef);
        if (shot == null || frame == null) {
          view.value = view.value.copyWith(submitting: false, error: const AppError.persistence(detail: 'picture_missing'));
          return SubmitOutcome.failed;
        }
        final voice = audio[id];
        Uint8List? lineAudio;
        if (voice != null) lineAudio = await _store.readMedia(voice.path);
        final attempt = await _attempts.next('${project.id}:$id:clip');
        requests.add(ClipRequest(
          shotId: id,
          key: GenerationJob.makeKey(projectId: project.id, shotId: id, kind: JobKind.clip, attempt: attempt),
          firstFrame: frame,
          prompt: shot.visual,
          seconds: voice == null ? 5 : math.max(3, (voice.durationMs / 1000).ceil()),
          lineAudio: lineAudio,
          talking: lineAudio != null,
        ));
        if (voice != null) {
          final line = shot.lines.first;
          await _replaceShot(project.id, id, (x) => x.copyWith(lines: <SpeakerLine>[SpeakerLine(characterId: line.characterId, text: line.text, audioPath: voice.path, audioMs: voice.durationMs)]));
        }
      }

      final jobs = await _clips.submit(
        requests,
        projectId: project.id,
        aspect: project.aspect,
        language: project.contentLanguage,
        n: allShots.length,
        k: requests.length,
        confirmHigh: confirmHigh,
        confirmAll: confirmAll,
      );
      final clips = Map<String, Clip>.of(view.value.clips);
      for (final job in jobs) {
        final request = requests.firstWhere((r) => r.key == job.key);
        final clip = Clip(id: _newId(), shotId: job.shotId, key: job.key, seconds: request.seconds, createdAt: _now(), talking: request.talking);
        await _store.saveClip(project.id, clip);
        await _replaceShot(project.id, job.shotId, (x) => x.copyWith(clipId: clip.id));
        clips[job.shotId] = clip;
      }
      final errors = Map<String, AppError>.of(view.value.errors)..removeWhere((k, _) => ids.contains(k));
      view.value = view.value.copyWith(submitting: false, clips: clips, errors: errors, voiceOver: failedSync);
      _startPolling();
      return SubmitOutcome.submitted;
    } on AppError catch (e) {
      view.value = view.value.copyWith(submitting: false, error: e);
      return SubmitOutcome.failed;
    }
  }

  // ---- waiting, keeping and rejecting ----

  bool _active(Clip c) => c.state == ClipState.queued || c.state == ClipState.running;

  void _startPolling() {
    _timer?.cancel();
    _timer = null;
    if (!autoPoll || !view.value.clips.values.any(_active)) return;
    _timer = Timer.periodic(pollEvery, (_) => unawaited(poll()));
  }

  /// Asks the server about every clip still being made and downloads the ones that are ready. Returns whether
  /// anything is still in progress.
  Future<bool> poll() async {
    final project = _projectId;
    if (project == null) return false;
    final waiting = <Clip>[for (final c in view.value.clips.values) if (_active(c)) c];
    if (waiting.isEmpty) {
      _timer?.cancel();
      return false;
    }
    final List<ClipStatus> statuses;
    try {
      statuses = await _clips.status(<String>[for (final c in waiting) c.key]);
    } on AppError {
      return true; // offline for a moment: the next poll tries again
    }
    final clips = Map<String, Clip>.of(view.value.clips);
    final errors = Map<String, AppError>.of(view.value.errors);
    final voiceOver = Set<String>.of(view.value.voiceOver);
    for (final st in statuses) {
      final clip = waiting.where((c) => c.key == st.key).firstOrNull;
      if (clip == null) continue;
      Clip next = clip;
      switch (st.state) {
        case ClipState.queued:
        case ClipState.running:
          next = clip.copyWith(state: st.state);
        case ClipState.ready:
          try {
            final ref = await _clips.download(clip.key, projectId: project);
            next = clip.copyWith(state: ClipState.ready, videoPath: ref);
            await _store.saveClip(project, next);
            await _clips.ack(clip.key); // only after the file is saved, so the server may let go of it
          } on AppError catch (e) {
            errors[clip.shotId] = e; // try the download again next time
          }
        case ClipState.failedRetriable:
        case ClipState.failedTerminal:
        case ClipState.rejected:
        case ClipState.kept:
          next = clip.copyWith(state: st.state == ClipState.kept || st.state == ClipState.rejected ? ClipState.failedTerminal : st.state);
          final e = st.error;
          if (e != null) errors[clip.shotId] = e;
          if (e != null && e.kind == ErrorKind.lipSync) {
            // The clip is refunded; the words play as a voice-over on a moving picture instead.
            voiceOver.add(clip.shotId);
            final all = await _lipSyncFailed(project);
            all.add(clip.shotId);
            await _saveLipSyncFailed(project, all);
            await _replaceShot(project, clip.shotId, (x) => x.copyWith(motion: MotionKind.zoomIn, clearClip: true));
          }
      }
      if (next != clip) {
        if (next.state != ClipState.ready) await _store.saveClip(project, next);
        clips[clip.shotId] = next;
      }
    }
    view.value = view.value.copyWith(clips: clips, errors: errors, voiceOver: voiceOver);
    final stillActive = clips.values.any(_active);
    if (!stillActive) _timer?.cancel();
    return stillActive;
  }

  Future<bool> keep(String shotId) => _setClip(shotId, ClipState.kept);

  /// Rejects a clip. Making a new one costs credits again.
  Future<bool> reject(String shotId) async {
    final project = _projectId;
    final clip = view.value.clips[shotId];
    final ok = await _setClip(shotId, ClipState.rejected);
    if (ok && project != null && clip?.videoPath != null) {
      try {
        await _store.deleteMedia(clip!.videoPath!);
      } on Object {
        // left behind; harmless
      }
    }
    return ok;
  }

  Future<bool> _setClip(String shotId, ClipState state) async {
    final project = _projectId;
    final clip = view.value.clips[shotId];
    if (project == null || clip == null || !clip.isFinished && state == ClipState.kept) return false;
    final next = clip.copyWith(state: state);
    await _store.saveClip(project, next);
    if (state == ClipState.rejected) await _replaceShot(project, shotId, (x) => x.copyWith(clearClip: true));
    view.value = view.value.copyWith(clips: <String, Clip>{...view.value.clips, shotId: next});
    return true;
  }

  void dispose() {
    _timer?.cancel();
    view.dispose();
  }
}
