import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/logic/job_queue.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/generation_job.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/providers/async_lock.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';
import 'package:videomilla/core/providers/flags_provider.dart';
import 'package:videomilla/core/providers/job_attempts.dart';
import 'package:videomilla/core/providers/scene_provider.dart' show ShotEdit;
import 'package:videomilla/core/services/image_service.dart';
import 'package:videomilla/core/services/project_store.dart';

/// What asking for a picture did.
enum PictureStart { queued, needsApprovedCast, busy, unknownShot, noProject }

/// The numbers in the sticky summary row.
@immutable
class BoardSummary {
  const BoardSummary({required this.total, required this.approved, required this.withPicture, required this.creditsToGenerate});
  final int total;
  final int approved;
  final int withPicture;

  /// What making every missing picture would cost.
  final int creditsToGenerate;
}

@immutable
class ShotBoardView {
  const ShotBoardView({this.shots = const <Shot>[], this.errors = const <String, AppError>{}});

  final List<Shot> shots;

  /// Why a shot's last picture failed, by shot id.
  final Map<String, AppError> errors;

  ShotBoardView copyWith({List<Shot>? shots, Map<String, AppError>? errors}) => ShotBoardView(shots: shots ?? this.shots, errors: errors ?? this.errors);
}

/// The shot board (blueprint F155): one picture per shot, approve, make again, edit.
class ShotBoardProvider {
  ShotBoardProvider(this._store, this._images, this._queue, this._current, this._flags) : _attempts = JobAttempts(_store) {
    _sub = _queue.updates.listen((jobs) => unawaited(_onJobs(jobs)));
  }

  final ProjectStore _store;
  final ImageService _images;
  final JobQueue _queue;
  final CurrentProjectProvider _current;
  final FlagsProvider _flags;
  final JobAttempts _attempts;
  final AsyncLock _lock = AsyncLock();
  StreamSubscription<List<GenerationJob>>? _sub;

  final ValueNotifier<ShotBoardView> view = ValueNotifier<ShotBoardView>(const ShotBoardView());

  String? get _projectId => _current.project?.id;

  Future<void> load() async {
    final id = _projectId;
    if (id == null) return;
    final shots = List<Shot>.of(await _store.loadShots(id))..sort((a, b) => a.order.compareTo(b.order));
    view.value = view.value.copyWith(shots: shots);
    await _onJobs(_queue.jobs);
  }

  Shot? shot(String id) {
    for (final s in view.value.shots) {
      if (s.id == id) return s;
    }
    return null;
  }

  int get pictureCost => _flags.creditCost('picture');

  /// The credit badge on a shot card: what making (or remaking) its picture costs.
  int costOf(Shot s) => pictureCost;

  BoardSummary get summary {
    final shots = view.value.shots;
    final withPicture = shots.where((s) => s.hasImage).length;
    return BoardSummary(
      total: shots.length,
      approved: shots.where((s) => s.approved).length,
      withPicture: withPicture,
      creditsToGenerate: (shots.length - withPicture) * pictureCost,
    );
  }

  Future<void> _replaceShot(String projectId, String shotId, Shot Function(Shot) change) => _lock.run(() async {
        final fresh = await _store.loadShots(projectId);
        final next = <Shot>[for (final s in fresh) s.id == shotId ? change(s) : s];
        await _store.saveShots(projectId, next);
        if (_projectId == projectId) {
          view.value = view.value.copyWith(shots: List<Shot>.of(next)..sort((a, b) => a.order.compareTo(b.order)));
        }
      });

  // ---- making pictures ----

  /// Asks for a picture (or a new one). Refused until every character in the shot has an approved sheet.
  Future<PictureStart> generate(String shotId) async {
    final project = _projectId;
    if (project == null) return PictureStart.noProject;
    final s = shot(shotId);
    if (s == null) return PictureStart.unknownShot;
    if (s.state == ShotState.reserved || s.state == ShotState.generating) return PictureStart.busy;
    final characters = await _store.loadCharacters(project);
    for (final id in s.characterIds) {
      final c = characters.where((c) => c.id == id).firstOrNull;
      if (c == null || !c.approved || c.portraitPaths.length != 4 || c.portraitPaths.any((p) => p.isEmpty)) return PictureStart.needsApprovedCast;
    }
    await _replaceShot(project, shotId, (x) => x.copyWith(state: ShotState.reserved));
    final attempt = await _attempts.next('$project:$shotId:picture');
    await _queue.enqueue(kind: JobKind.picture, projectId: project, shotId: shotId, attempt: attempt);
    final errors = Map<String, AppError>.of(view.value.errors)..remove(shotId);
    view.value = view.value.copyWith(errors: errors);
    return PictureStart.queued;
  }

  Future<PictureStart> regenerate(String shotId) => generate(shotId);

  /// Queues a picture for every shot that has none. `blocked` counts shots waiting on an approved cast.
  Future<({int queued, int blocked})> generateAll() async {
    var queued = 0;
    var blocked = 0;
    for (final s in List<Shot>.of(view.value.shots)) {
      if (s.hasImage || s.state == ShotState.reserved || s.state == ShotState.generating) continue;
      final r = await generate(s.id);
      if (r == PictureStart.queued) queued++;
      if (r == PictureStart.needsApprovedCast) blocked++;
    }
    return (queued: queued, blocked: blocked);
  }

  /// Does one picture job. It finds everything in the store, so a job resumed after the app was closed works too.
  Future<void> runJob(GenerationJob job) async {
    final shotId = job.shotId;
    if (shotId == null) return;
    final projectId = projectIdOfKey(job.key);
    final project = await _store.getProject(projectId);
    if (project == null) return;
    final shots = await _store.loadShots(projectId);
    final target = shots.where((s) => s.id == shotId).firstOrNull;
    if (target == null) return; // deleted while it waited
    await _replaceShot(projectId, shotId, (x) => x.copyWith(state: ShotState.generating));

    final characters = <CharacterProfile>[
      for (final c in await _store.loadCharacters(projectId))
        if (target.characterIds.contains(c.id)) c,
    ];
    final refs = <Uint8List>[];
    for (final c in characters) {
      if (c.portraitPaths.isNotEmpty && c.portraitPaths.first.isNotEmpty) {
        final b = await _store.readMedia(c.portraitPaths.first);
        if (b != null) refs.add(b);
      }
    }
    final portrait = project.aspect == AspectOption.portrait;
    final bytes = await _images.generate(ImageRequest(
      prompt: target.visual,
      styleId: project.styleId,
      width: portrait ? 720 : 1280,
      height: portrait ? 1280 : 720,
      key: job.key,
      projectId: projectId,
      kind: JobKind.picture,
      characters: characters,
      references: refs.take(4).toList(),
    ));
    final ref = await _store.putMedia(projectId, 'shot_$shotId.jpg', bytes);
    await _replaceShot(projectId, shotId, (x) => x.copyWith(imagePath: ref, state: ShotState.ready, approved: false));
    if (!project.aspectLocked) {
      if (_projectId == projectId) {
        await _current.lockAspect();
      } else {
        await _store.saveProject(project.copyWith(aspectLocked: true));
      }
    }
  }

  Future<void> _onJobs(List<GenerationJob> jobs) async {
    final project = _projectId;
    if (project == null) return;
    final errors = Map<String, AppError>.of(view.value.errors);
    final changes = <String, ShotState>{};
    // Only the newest attempt of a shot counts: an older failed one must not override a newer one that went through.
    final mine = <GenerationJob>[for (final j in jobs) if (j.kind == JobKind.picture && j.key.startsWith('$project:') && j.shotId != null) j];
    final latest = <String, int>{};
    for (final j in mine) {
      final a = attemptOfKey(j.key);
      if (a >= (latest[j.shotId!] ?? -1)) latest[j.shotId!] = a;
    }
    for (final j in mine) {
      final id = j.shotId!;
      if (attemptOfKey(j.key) != latest[id]) continue;
      switch (j.status) {
        case JobStatus.queued:
          changes[id] = ShotState.reserved;
        case JobStatus.running:
          changes[id] = ShotState.generating;
        case JobStatus.failedRetriable:
          changes[id] = ShotState.failedRetriable;
          final e = _queue.errorFor(j.key);
          if (e != null) errors[id] = e;
        case JobStatus.failedTerminal:
          changes[id] = ShotState.failedTerminal;
          final e = _queue.errorFor(j.key);
          if (e != null) errors[id] = e;
        case JobStatus.succeeded:
          errors.remove(id);
      }
    }
    for (final entry in changes.entries) {
      final current = shot(entry.key);
      // A picture that arrived is "ready" or "approved"; only waiting and failed states are written from the queue.
      if (current == null || current.state == entry.value) continue;
      if (entry.value == ShotState.reserved && current.state == ShotState.generating) continue;
      await _replaceShot(project, entry.key, (x) => x.copyWith(state: entry.value));
    }
    view.value = view.value.copyWith(errors: errors);
  }

  // ---- approving and editing ----

  Future<bool> approve(String shotId) async {
    final project = _projectId;
    final s = shot(shotId);
    if (project == null || s == null || !s.hasImage) return false;
    await _replaceShot(project, shotId, (x) => x.copyWith(approved: true, state: ShotState.approved));
    return true;
  }

  Future<void> unapprove(String shotId) async {
    final project = _projectId;
    final s = shot(shotId);
    if (project == null || s == null || !s.hasImage) return;
    await _replaceShot(project, shotId, (x) => x.copyWith(approved: false, state: ShotState.ready));
  }

  /// Approves every shot that has a picture. Returns how many were newly approved.
  Future<int> approveAll() async {
    var n = 0;
    for (final s in List<Shot>.of(view.value.shots)) {
      if (s.hasImage && !s.approved && await approve(s.id)) n++;
    }
    return n;
  }

  /// Changes what is narrated. The picture stays; the narration audio is made again, free.
  Future<ShotEdit?> editNarration(String shotId, String text) async {
    final project = _projectId;
    final s = shot(shotId);
    if (project == null || s == null) return null;
    final changed = text != s.narration;
    if (changed && s.narrationAudioPath != null) {
      try {
        await _store.deleteMedia(s.narrationAudioPath!);
      } on Object {
        // left behind; harmless
      }
    }
    await _replaceShot(project, shotId, (x) => changed ? x.copyWith(narration: text, clearNarrationAudio: true, narrationEn: '') : x);
    return ShotEdit(narrationChanged: changed, hasPicture: s.hasImage);
  }

  /// Changes the picture description. When a picture exists the result says to offer making it again (1 credit).
  Future<ShotEdit?> editVisual(String shotId, String text) async {
    final project = _projectId;
    final s = shot(shotId);
    if (project == null || s == null || text.trim().isEmpty) return null;
    final changed = text != s.visual;
    await _replaceShot(project, shotId, (x) => changed ? x.copyWith(visual: text) : x);
    return ShotEdit(visualChanged: changed, hasPicture: s.hasImage);
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    view.dispose();
  }
}
