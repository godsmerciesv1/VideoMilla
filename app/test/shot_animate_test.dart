import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/logic/job_queue.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/clip.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/providers/animate_provider.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';
import 'package:videomilla/core/providers/flags_provider.dart';
import 'package:videomilla/core/providers/shot_board_provider.dart';
import 'package:videomilla/core/services/clip_service.dart';
import 'package:videomilla/platform/shared/backend_project_store.dart';

import 'support/provider_support.dart';

void main() {
  late BackendProjectStore store;
  late CurrentProjectProvider current;

  Future<void> openProject({AspectOption aspect = AspectOption.portrait}) async {
    store = await openStore();
    current = CurrentProjectProvider(store, now: () => DateTime.utc(2026, 12, 3));
    await store.saveProject(mkProject(id: 'p1', aspect: aspect));
    await current.open('p1');
  }

  group('shot board', () {
    late FakeImages images;
    late JobQueue queue;
    late ShotBoardProvider board;

    Future<void> setUpBoard({AspectOption aspect = AspectOption.portrait, List<Shot>? shots, List<CharacterProfile>? characters}) async {
      await openProject(aspect: aspect);
      images = FakeImages();
      queue = JobQueue(store: store, runner: (j) => board.runJob(j), delay: (d) async {});
      board = ShotBoardProvider(store, images, queue, current, FlagsProvider(FakeRemote()));
      await store.saveShots('p1', shots ?? <Shot>[mkShot('s1'), mkShot('s2', order: 1), mkShot('s3', order: 2)]);
      if (characters != null) await store.saveCharacters('p1', characters);
      await board.load();
    }

    setUp(() => setUpBoard());

    test('the summary counts shots, approvals and what is left to make', () async {
      final s = board.summary;
      expect((s.total, s.approved, s.withPicture, s.creditsToGenerate), (3, 0, 0, 3));
      expect(board.costOf(board.shot('s1')!), 1);
    });

    test('a picture is made, saved under the shot, and locks the shape', () async {
      expect(await board.generate('s1'), PictureStart.queued);
      expect(board.shot('s1')!.state, ShotState.reserved);
      await queue.idle;
      final s = board.shot('s1')!;
      expect(s.imagePath, 'p1/shot_s1.jpg');
      expect(s.state, ShotState.ready);
      expect(s.approved, isFalse);
      expect(await store.readMedia('p1/shot_s1.jpg'), <int>[1, 2, 3]);
      expect(images.requests.single.width, 720);
      expect(images.requests.single.height, 1280);
      expect(images.requests.single.prompt, 'a hill');
      expect(current.project!.aspectLocked, isTrue);
      expect(board.summary.withPicture, 1);
    });

    test('a landscape project asks for a landscape picture', () async {
      await setUpBoard(aspect: AspectOption.landscape);
      await board.generate('s1');
      await queue.idle;
      expect((images.requests.single.width, images.requests.single.height), (1280, 720));
    });

    test('nothing is made until the cast in the shot is approved', () async {
      await setUpBoard(shots: <Shot>[mkShot('s1', characterIds: <String>['c1'])], characters: <CharacterProfile>[mkChar('c1')]);
      expect(await board.generate('s1'), PictureStart.needsApprovedCast);
      expect(board.shot('s1')!.state, ShotState.pending);
      expect(images.requests, isEmpty);
      await store.saveCharacters('p1', <CharacterProfile>[mkChar('c1', approved: true, portraits: fourPortraits('p1', 'c1'))]);
      await store.putMedia('p1', 'portrait_c1_0.jpg', Uint8List.fromList(<int>[8, 8]));
      expect(await board.generate('s1'), PictureStart.queued);
      await queue.idle;
      expect(images.requests.single.references.single, <int>[8, 8]); // the character's first portrait guides the picture
      expect(images.requests.single.characters.single.id, 'c1');
    });

    test('asking again while it is being made does nothing; unknown shots are refused', () async {
      await board.generate('s1');
      expect(await board.generate('s1'), PictureStart.busy);
      expect(await board.generate('nope'), PictureStart.unknownShot);
      await queue.idle;
    });

    test('making it again gives a new request key and removes approval', () async {
      await board.generate('s1');
      await queue.idle;
      await board.approve('s1');
      expect(board.shot('s1')!.approved, isTrue);
      await board.regenerate('s1');
      await queue.idle;
      expect(images.requests.map((r) => r.key).toSet(), hasLength(2));
      expect(board.shot('s1')!.approved, isFalse);
      expect(board.shot('s1')!.state, ShotState.ready);
    });

    test('a refused picture is reported and can be tried again', () async {
      images.failWith = const AppError.moderation();
      await board.generate('s1');
      await queue.idle;
      await Future<void>.delayed(Duration.zero);
      expect(board.shot('s1')!.state, ShotState.failedTerminal);
      expect(board.view.value.errors['s1']!.kind, ErrorKind.moderation);
      expect(board.shot('s1')!.hasImage, isFalse);
      images.failWith = null;
      await board.generate('s1');
      await queue.idle;
      await Future<void>.delayed(Duration.zero);
      expect(board.shot('s1')!.state, ShotState.ready);
      expect(board.view.value.errors.containsKey('s1'), isFalse);
    });

    test('a problem that may pass is retried, then left for the person to retry', () async {
      images.failWith = const AppError.busy();
      await board.generate('s1');
      await queue.idle;
      await Future<void>.delayed(Duration.zero);
      expect(images.requests, hasLength(3)); // the first try and two automatic retries, with the same key
      expect(images.requests.map((r) => r.key).toSet(), hasLength(1));
      expect(board.shot('s1')!.state, ShotState.failedRetriable);
    });

    test('approve, unapprove and approve all', () async {
      expect(await board.approve('s1'), isFalse); // no picture yet
      await board.generateAll();
      await queue.idle;
      expect(await board.approve('s1'), isTrue);
      expect(board.shot('s1')!.state, ShotState.approved);
      await board.unapprove('s1');
      expect(board.shot('s1')!.state, ShotState.ready);
      expect(await board.approveAll(), 3);
      expect(board.summary.approved, 3);
    });

    test('generate all counts what it queued and what is waiting for the cast', () async {
      await setUpBoard(shots: <Shot>[mkShot('s1'), mkShot('s2', order: 1, characterIds: <String>['c1'])], characters: <CharacterProfile>[mkChar('c1')]);
      final r = await board.generateAll();
      expect((r.queued, r.blocked), (1, 1));
      await queue.idle;
    });

    test('narration and description edits', () async {
      await board.generate('s1');
      await queue.idle;
      final audio = await store.putMedia('p1', 'n.wav', Uint8List.fromList(<int>[1]));
      await store.saveShots('p1', <Shot>[for (final s in board.view.value.shots) s.id == 's1' ? s.copyWith(narrationAudioPath: audio) : s]);
      await board.load();
      final n = await board.editNarration('s1', 'Different.');
      expect(n!.narrationChanged, isTrue);
      expect(board.shot('s1')!.narrationAudioPath, isNull);
      expect(await store.readMedia(audio), isNull);
      final v = await board.editVisual('s1', 'a new view');
      expect(v!.offerRegenerate, isTrue);
      expect(board.shot('s1')!.hasImage, isTrue); // the picture stays until it is made again
      expect(await board.editVisual('s1', ' '), isNull);
    });
  });

  group('animate', () {
    late FakeClips clips;
    late FakeVoice voice;
    late AnimateProvider anim;
    late SeqIds ids;

    List<Shot> sixShots({List<Shot> override = const <Shot>[]}) => <Shot>[
          for (var i = 0; i < 6; i++)
            override.where((o) => o.id == 's$i').firstOrNull ?? mkShot('s$i', order: i, imagePath: 'p1/shot_s$i.jpg', approved: true, state: ShotState.approved),
        ];

    Future<void> setUpAnim({List<Shot>? shots, List<CharacterProfile>? characters, bool withPictures = true}) async {
      await openProject();
      clips = FakeClips(store);
      voice = FakeVoice(store);
      ids = SeqIds();
      anim = AnimateProvider(store, clips, voice, current, autoPoll: false, newId: ids.call, now: () => DateTime.utc(2026, 12, 4));
      final list = shots ?? sixShots();
      if (withPictures) {
        for (final s in list) {
          if (s.imagePath != null) await store.putMedia('p1', s.imagePath!.substring(3), Uint8List.fromList(<int>[7, 7, 7]));
        }
      }
      await store.saveShots('p1', list);
      if (characters != null) await store.saveCharacters('p1', characters);
      await anim.load();
    }

    setUp(() => setUpAnim());

    test('it starts with the AI pick: one shot in three', () {
      final plan = anim.view.value.plan!;
      expect(plan.n, 6);
      expect(plan.recommended, 2);
      expect(plan.selectedShotIds, hasLength(2));
      expect(plan.selectedShotIds, contains('s0')); // the opening is preferred
    });

    test('the slider walks through the zones, and the confirmations are needed in the red', () {
      anim.setCount(3);
      expect(anim.view.value.plan!.zone.name, 'amber');
      expect(anim.view.value.canSubmit, isTrue);
      anim.setCount(4);
      expect(anim.view.value.plan!.zone.name, 'red');
      expect(anim.view.value.needsHighConfirm, isTrue);
      expect(anim.view.value.canSubmit, isFalse);
      anim.confirmHigh();
      expect(anim.view.value.canSubmit, isTrue);
      anim.setCount(6);
      expect(anim.view.value.needsAllConfirm, isTrue);
      expect(anim.view.value.canSubmit, isFalse); // a new choice withdraws the earlier confirmation
      anim.confirmHigh();
      expect(anim.view.value.canSubmit, isFalse); // choosing every shot also needs the box
      anim.setAllChecked(true);
      expect(anim.view.value.canSubmit, isTrue);
    });

    test('moving the slider keeps the best shots and adds the next best', () {
      anim.setCount(1);
      expect(anim.view.value.selected, <String>['s0']);
      anim.setCount(3);
      expect(anim.view.value.selected, contains('s0'));
      expect(anim.view.value.selected, hasLength(3));
    });

    test('a shot without an approved picture cannot be chosen', () async {
      await setUpAnim(shots: sixShots(override: <Shot>[mkShot('s3', order: 3)]));
      anim.toggle('s3');
      expect(anim.view.value.selected, isNot(contains('s3')));
      anim.setCount(6);
      expect(anim.view.value.selected, hasLength(5));
    });

    test('toggling adds and removes a shot', () {
      anim.setCount(0);
      anim.toggle('s4');
      expect(anim.view.value.selected, <String>['s4']);
      anim.toggle('s4');
      expect(anim.view.value.selected, isEmpty);
    });

    test('zero shots means pan and zoom only: nothing is charged', () async {
      await store.saveShots('p1', <Shot>[for (final s in anim.view.value.shots) s.id == 's0' ? s.copyWith(motion: MotionKind.animate) : s]);
      await anim.load();
      anim.setCount(0);
      expect(await anim.submit(), SubmitOutcome.motionOnly);
      expect(clips.submitted, isEmpty);
      expect((await store.loadShots('p1')).every((s) => s.motion != MotionKind.animate), isTrue);
    });

    test('submitting sends the pictures, saves the clips and starts waiting', () async {
      expect(await anim.submit(), SubmitOutcome.submitted);
      expect(clips.submitted, hasLength(2));
      expect(clips.lastN, 6);
      expect(clips.lastK, 2);
      expect(clips.lastConfirmHigh, isFalse);
      expect(clips.submitted.first.firstFrame, <int>[7, 7, 7]);
      expect(clips.submitted.first.seconds, 5);
      expect(clips.submitted.first.key, startsWith('p1:s'));
      final saved = await store.loadClips('p1');
      expect(saved, hasLength(2));
      expect(saved.every((c) => c.state == ClipState.queued), isTrue);
      final shots = await store.loadShots('p1');
      expect(shots.where((s) => s.motion == MotionKind.animate), hasLength(2));
      expect(shots.where((s) => s.clipId != null), hasLength(2));
    });

    test('a choice that still needs confirming is not sent', () async {
      anim.setCount(4);
      expect(await anim.submit(), SubmitOutcome.needsConfirmation);
      expect(clips.submitted, isEmpty);
      anim.confirmHigh();
      expect(await anim.submit(), SubmitOutcome.submitted);
      expect(clips.lastConfirmHigh, isTrue);
    });

    test('not enough credits sends nothing and saves nothing', () async {
      clips.submitError = const AppError.insufficientCredits();
      expect(await anim.submit(), SubmitOutcome.failed);
      expect(anim.view.value.error!.kind, ErrorKind.credits);
      expect(await store.loadClips('p1'), isEmpty);
      expect(anim.view.value.submitting, isFalse);
    });

    test('a ready clip is downloaded, saved, then acknowledged', () async {
      await anim.submit();
      final key = clips.submitted.first.key;
      final shot = clips.submitted.first.shotId;
      clips.statuses[key] = ClipStatus(key: key, state: ClipState.ready);
      expect(await anim.poll(), isTrue); // the other clip is still running
      final clip = anim.view.value.clips[shot]!;
      expect(clip.state, ClipState.ready);
      expect(clip.videoPath, startsWith('p1/clip_'));
      expect(clips.acked, <String>[key]);
      expect((await store.loadClips('p1')).firstWhere((c) => c.key == key).videoPath, clip.videoPath);
      final other = clips.submitted.last.key;
      clips.statuses[other] = ClipStatus(key: other, state: ClipState.ready);
      expect(await anim.poll(), isFalse);
    });

    test('keep and reject', () async {
      await anim.submit();
      for (final r in clips.submitted) {
        clips.statuses[r.key] = ClipStatus(key: r.key, state: ClipState.ready);
      }
      await anim.poll();
      final a = clips.submitted.first.shotId;
      final b = clips.submitted.last.shotId;
      expect(await anim.keep(a), isTrue);
      expect(anim.view.value.clips[a]!.state, ClipState.kept);
      final video = anim.view.value.clips[b]!.videoPath!;
      expect(await anim.reject(b), isTrue);
      expect(anim.view.value.clips[b]!.state, ClipState.rejected);
      expect(await store.readMedia(video), isNull);
      expect((await store.loadShots('p1')).firstWhere((s) => s.id == b).clipId, isNull);
    });

    test('making a rejected clip again is a new request for that one shot', () async {
      await anim.submit();
      final shot = clips.submitted.first.shotId;
      final oldKey = clips.submitted.first.key;
      expect(await anim.regenerate(shot), SubmitOutcome.submitted);
      expect(clips.submitted.single.shotId, shot);
      expect(clips.submitted.single.key, isNot(oldKey));
      expect(clips.lastK, 1);
      expect(clips.lastN, 6);
    });

    test('a failed clip is reported for its shot', () async {
      await anim.submit();
      final r = clips.submitted.first;
      clips.statuses[r.key] = ClipStatus(key: r.key, state: ClipState.failedRetriable, error: const AppError.clipFailed());
      await anim.poll();
      expect(anim.view.value.clips[r.shotId]!.state, ClipState.failedRetriable);
      expect(anim.view.value.errors[r.shotId]!.kind, ErrorKind.clip);
    });

    test('a lip-sync failure turns the shot into a voice-over on a moving picture', () async {
      await anim.submit();
      final r = clips.submitted.first;
      clips.statuses[r.key] = ClipStatus(key: r.key, state: ClipState.failedTerminal, error: const AppError.lipSyncFailed());
      await anim.poll();
      expect(anim.view.value.voiceOver, contains(r.shotId));
      final shot = (await store.loadShots('p1')).firstWhere((s) => s.id == r.shotId);
      expect(shot.motion, MotionKind.zoomIn);
      expect(shot.clipId, isNull);
      expect(await store.readMeta('lipsync_failed:p1'), contains(r.shotId));
    });

    test('a download that fails is tried again at the next poll', () async {
      await anim.submit();
      final r = clips.submitted.first;
      clips.statuses[r.key] = ClipStatus(key: r.key, state: ClipState.ready);
      final broken = FakeClipsBrokenDownload(store)..statuses.addAll(clips.statuses);
      final a2 = AnimateProvider(store, broken, voice, current, autoPoll: false, newId: ids.call);
      await a2.load();
      await a2.poll();
      expect(a2.view.value.errors[r.shotId], isNotNull);
      expect(a2.view.value.clips[r.shotId]!.state, ClipState.queued);
      expect(broken.acked, isEmpty); // never acknowledged without a saved file
    });

    test('a waiting clip is picked up again after the app is reopened', () async {
      await anim.submit();
      final again = AnimateProvider(store, clips, voice, current, autoPoll: false);
      await again.load();
      expect(again.view.value.clips.values.where((c) => c.state == ClipState.queued), hasLength(2));
      final k = clips.submitted.first.key;
      clips.statuses[k] = ClipStatus(key: k, state: ClipState.ready);
      await again.poll();
      expect(again.view.value.clips[clips.submitted.first.shotId]!.state, ClipState.ready);
    });

    group('talking shots', () {
      final line = <SpeakerLine>[const SpeakerLine(characterId: 'c1', text: 'Wait for me!')];

      Future<void> withTalker() => setUpAnim(
            shots: sixShots(override: <Shot>[mkShot('s2', order: 2, imagePath: 'p1/shot_s2.jpg', approved: true, state: ShotState.approved, narration: '', characterIds: <String>['c1'], lines: line)]),
            characters: <CharacterProfile>[mkChar('c1').copyWith(voiceId: 'warm-1')],
          );

      test('the character speaks first and the clip is lip-synced to that audio', () async {
        await withTalker();
        anim.setCount(0);
        anim.toggle('s2');
        expect(await anim.submit(), SubmitOutcome.submitted);
        expect(voice.texts, <String>['Wait for me!']);
        final req = clips.submitted.single;
        expect(req.talking, isTrue);
        expect(req.lineAudio, isNotNull);
        expect(req.seconds, 3); // 2.4 s of speech rounds up to 3
        final shot = (await store.loadShots('p1')).firstWhere((s) => s.id == 's2');
        expect(shot.lines.single.audioMs, 2400);
        expect(shot.lines.single.audioPath, startsWith('p1/voice_'));
      });

      test('if the voice cannot be made the shot plays as a voice-over on a moving picture', () async {
        await withTalker();
        voice.fails = true;
        anim.setCount(0);
        anim.toggle('s2');
        expect(await anim.submit(), SubmitOutcome.submitted);
        final req = clips.submitted.single;
        expect(req.talking, isFalse);
        expect(req.lineAudio, isNull);
        expect(req.seconds, 5);
        expect(await store.readMeta('lipsync_failed:p1'), contains('s2'));
      });
    });
  });
}

class FakeClipsBrokenDownload extends FakeClips {
  FakeClipsBrokenDownload(super.store);

  @override
  Future<String> download(String key, {required String projectId}) async => throw const AppError.offline();
}
