import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/logic/dialogue_planner.dart';
import 'package:videomilla/core/models/clip.dart';
import 'package:videomilla/core/models/generation_job.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/models/sound_choice.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';
import 'package:videomilla/core/providers/job_attempts.dart';
import 'package:videomilla/core/providers/render_provider.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/core/services/voice_service.dart';

@immutable
class NarrationStatus {
  const NarrationStatus({this.busy = false, this.done = 0, this.total = 0, this.error});

  final bool busy;
  final int done;
  final int total;
  final AppError? error;
}

/// Makes the voice audio of every shot before a video is rendered (decision D-239). Without it a video has no
/// narrator: clips bring only their own talking line. A voice is made again only when its words, voice, tier or
/// language changed. A line that a clip was lip-synced to is never replaced.
class NarrationProvider {
  NarrationProvider(this._store, this._voice, this._current) : _attempts = JobAttempts(_store);

  final ProjectStore _store;
  final VoiceService _voice;
  final CurrentProjectProvider _current;
  final JobAttempts _attempts;

  final ValueNotifier<NarrationStatus> view = ValueNotifier<NarrationStatus>(const NarrationStatus());

  /// Seconds of video, which is what a studio voice is priced on.
  Future<int> videoSeconds() async {
    final project = _current.project;
    if (project == null) return 0;
    final shots = await _store.loadShots(project.id);
    final ms = shots.fold<int>(0, (sum, s) => sum + s.durationMs);
    return (ms / 1000).ceil().clamp(1, 90);
  }

  /// Makes the voices, then renders. Lives here, not in a screen, so leaving the screen does not stop it.
  Future<void> makeVideo(RenderProvider render, {bool studio = false, SoundChoice? sound}) async {
    if (view.value.busy || render.view.value.busy) return;
    if (await prepare(studio: studio)) await render.start(sound: sound);
  }

  /// Returns true when every shot that needs a voice has one.
  Future<bool> prepare({bool studio = false}) async {
    final project = _current.project;
    if (project == null || view.value.busy) return false;
    view.value = const NarrationStatus(busy: true);
    try {
      await _current.flush();
      final shots = List<Shot>.of(await _store.loadShots(project.id))..sort((a, b) => a.order.compareTo(b.order));
      final characters = await _store.loadCharacters(project.id);
      final talking = <String>{
        for (final c in await _store.loadClips(project.id))
          if (c.talking && (c.state == ClipState.ready || c.state == ClipState.kept)) c.shotId,
      };
      final plans = planDialogue(shots: shots, characters: characters, narratorVoiceId: project.narratorVoiceId, animatedShotIds: talking);
      final seconds = await videoSeconds();
      final total = plans.fold<int>(0, (sum, p) => sum + p.needs.length);
      var done = 0;
      view.value = NarrationStatus(busy: true, total: total);

      // A studio voice is charged once per video: the first line made carries the length. A video that has grown
      // longer since is charged again, for its new length.
      final paidKey = 'studio_paid:${project.id}';
      var paid = int.tryParse(await _store.readMeta(paidKey) ?? '') ?? 0;

      for (final plan in plans) {
        var shot = shots.firstWhere((s) => s.id == plan.shotId);
        final locked = plan.mode == ShotAudioMode.talking;
        var lineIndex = 0;
        for (var i = 0; i < plan.needs.length; i++) {
          final need = plan.needs[i];
          // In a plan, the narrator's piece comes first and the lines follow in order.
          final isNarration = plan.mode == ShotAudioMode.narration ||
              (plan.mode == ShotAudioMode.voiceOver && i == 0 && shot.narration.trim().isNotEmpty);
          final slot = isNarration ? 'n' : 'l$lineIndex';
          final index = isNarration ? -1 : lineIndex++;
          final voiceId = need.voiceId ?? 'default';
          final signature = '$voiceId|$studio|${project.contentLanguage}|${need.text}';
          final metaKey = 'voice:${project.id}:${shot.id}:$slot';
          final has = isNarration ? shot.narrationAudioPath != null : shot.lines[index].audioPath != null;
          if (has && (locked || await _store.readMeta(metaKey) == signature)) {
            view.value = NarrationStatus(busy: true, total: total, done: ++done);
            continue;
          }
          final charge = studio && seconds > paid;
          final attempt = await _attempts.next('${project.id}:${shot.id}-$slot:tts');
          final file = await _voice.synthesize(
            text: need.text,
            voiceId: voiceId,
            language: project.contentLanguage,
            studio: studio,
            key: GenerationJob.makeKey(projectId: project.id, shotId: '${shot.id}-$slot', kind: JobKind.tts, attempt: attempt),
            chargeSeconds: charge ? seconds : null,
            projectId: project.id,
          );
          if (charge) {
            paid = math.max(paid, seconds);
            await _store.writeMeta(paidKey, '$paid');
          }
          shot = isNarration
              ? shot.copyWith(narrationAudioPath: file.path, narrationAudioMs: file.durationMs)
              : shot.copyWith(lines: <SpeakerLine>[
                  for (var l = 0; l < shot.lines.length; l++)
                    l == index
                        ? SpeakerLine(characterId: shot.lines[l].characterId, text: shot.lines[l].text, audioPath: file.path, audioMs: file.durationMs)
                        : shot.lines[l],
                ]);
          await _store.saveShot(project.id, shot);
          await _store.writeMeta(metaKey, signature);
          view.value = NarrationStatus(busy: true, total: total, done: ++done);
        }
      }
      view.value = NarrationStatus(total: total, done: done);
      return true;
    } on AppError catch (e) {
      view.value = NarrationStatus(error: e);
    } on Object catch (e) {
      view.value = NarrationStatus(error: AppError.persistence(detail: '$e'));
    }
    return false;
  }

  void dispose() => view.dispose();
}
