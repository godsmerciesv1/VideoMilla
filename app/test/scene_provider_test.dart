import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/scene.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';
import 'package:videomilla/core/providers/scene_provider.dart';
import 'package:videomilla/platform/shared/backend_project_store.dart';

import 'support/provider_support.dart';

void main() {
  late BackendProjectStore store;
  late FakeStructure structure;
  late CurrentProjectProvider current;
  late SceneProvider scenes;
  late SeqIds ids;

  setUp(() async {
    store = await openStore();
    structure = FakeStructure();
    ids = SeqIds();
    current = CurrentProjectProvider(store, now: () => DateTime.utc(2026, 12, 3));
    await store.saveProject(mkProject(id: 'p1'));
    await current.open('p1');
    scenes = SceneProvider(store, structure, current, newId: ids.call);
  });

  group('script check', () {
    test('10 to 450 words, brackets not counted', () {
      expect(SceneProvider.checkScript('one two three').tooShort, isTrue);
      expect(SceneProvider.checkScript(twelveWords).tooShort, isFalse);
      expect(SceneProvider.checkScript('[a long visual direction here] $twelveWords').words, 12);
      expect(SceneProvider.checkScript(List<String>.filled(451, 'w').join(' ')).tooLong, isTrue);
      expect(SceneProvider.checkScript(List<String>.filled(450, 'w').join(' ')).tooLong, isFalse);
    });

    test('a script that is too short or too long is not sent', () async {
      expect(await scenes.analyze('too short'), AnalyzeOutcome.scriptTooShort);
      expect(await scenes.analyze(List<String>.filled(451, 'w').join(' ')), AnalyzeOutcome.scriptTooLong);
      expect(structure.keys, isEmpty);
    });
  });

  group('analyze', () {
    test('stores scenes, shots and characters and updates the project', () async {
      structure.replies.add(structureResult(characters: <CharacterProfile>[mkChar('c1')], shots: 3, freeRemaining: 2));
      expect(await scenes.analyze(twelveWords), AnalyzeOutcome.done);
      expect(scenes.view.value.shots, hasLength(3));
      expect(scenes.view.value.freeRemaining, 2);
      expect(current.project!.title, 'A Title');
      expect(current.project!.scriptText, twelveWords);
      expect(current.project!.sceneIds, <String>['sc1']);
      expect(current.project!.characterIds, <String>['c1']);
      expect(await store.loadShots('p1'), hasLength(3));
      expect(await store.readMeta('free_remaining:p1'), '2');
      await scenes.load();
      expect(scenes.view.value.freeRemaining, 2);
    });

    test('a retriable failure keeps the request key, a finished one moves on', () async {
      structure.replies.addAll(<Object>[const AppError.busy(), structureResult(), structureResult()]);
      expect(await scenes.analyze(twelveWords), AnalyzeOutcome.failed);
      expect(scenes.view.value.error, isNotNull);
      expect(await scenes.analyze(twelveWords), AnalyzeOutcome.done);
      expect(await scenes.analyze(twelveWords), AnalyzeOutcome.done);
      expect(structure.keys[0], structure.keys[1]); // the retry used the same key: never charged twice
      expect(structure.keys[2], isNot(structure.keys[1]));
    });

    test('a refusal (moderation) is terminal: the next try uses a new key', () async {
      structure.replies.addAll(<Object>[const AppError.moderation(), structureResult()]);
      expect(await scenes.analyze(twelveWords), AnalyzeOutcome.failed);
      expect(await scenes.analyze(twelveWords), AnalyzeOutcome.done);
      expect(structure.keys[1], isNot(structure.keys[0]));
    });

    test('a new analysis discards old pictures but keeps a character with the same name', () async {
      final pic = await store.putMedia('p1', 'shot_old.jpg', Uint8List.fromList(<int>[1]));
      await store.saveScenes('p1', <Scene>[]);
      await store.saveShots('p1', <Shot>[mkShot('old', imagePath: pic, approved: true)]);
      await store.saveCharacters('p1', <CharacterProfile>[mkChar('mine', name: 'Mara', approved: true, portraits: fourPortraits('p1', 'mine'))]);
      await scenes.load();

      structure.replies.add(structureResult(characters: <CharacterProfile>[mkChar('new1', name: ' mara ')], shots: 2));
      await scenes.analyze(twelveWords);

      expect(await store.readMedia(pic), isNull); // the old picture was deleted
      expect((await store.loadShots('p1')).map((s) => s.id), <String>['s0', 's1']);
      final chars = await store.loadCharacters('p1');
      expect(chars.single.id, 'mine'); // the approved profile survived
      expect(chars.single.approved, isTrue);
      expect(scenes.view.value.shots.every((s) => s.characterIds.single == 'mine'), isTrue);
    });
  });

  group('children in a style that is not a cartoon', () {
    Future<void> analyzeWithMinor() async {
      await current.changeStyle(StyleId.cinematic);
      structure.replies.add(structureResult(
        characters: <CharacterProfile>[mkChar('kid', name: 'Tom', age: AgeBand.child), mkChar('mum', name: 'Ann')],
        needsStyleChange: true,
        allowed: <StyleId>[StyleId.storybook, StyleId.comic],
      ));
      expect(await scenes.analyze(twelveWords), AnalyzeOutcome.needsStyleChoice);
    }

    test('the question lists the cartoon styles and the minors', () async {
      await analyzeWithMinor();
      expect(scenes.view.value.prompt!.allowedStyles, <StyleId>[StyleId.storybook, StyleId.comic]);
      expect(scenes.view.value.prompt!.minorCharacterIds, <String>['kid']);
    });

    test('switching to a cartoon style applies it', () async {
      await analyzeWithMinor();
      expect(await scenes.chooseStyle(StyleId.storybook), isTrue);
      expect(current.project!.styleId, StyleId.storybook);
      expect(scenes.view.value.prompt, isNull);
    });

    test('hiding them removes the children from the shots and the narrator speaks their words', () async {
      await current.changeStyle(StyleId.cinematic);
      structure.replies.add(structureResult(
        characters: <CharacterProfile>[mkChar('kid', name: 'Tom', age: AgeBand.child), mkChar('mum', name: 'Ann')],
        needsStyleChange: true,
        allowed: <StyleId>[StyleId.storybook],
        shotList: <Shot>[
          mkShot('a', characterIds: <String>['kid', 'mum'], narration: 'It rained.', lines: const <SpeakerLine>[SpeakerLine(characterId: 'kid', text: 'Look!')]),
          mkShot('b', order: 1, characterIds: <String>['mum']),
        ],
      ));
      expect(await scenes.analyze(twelveWords), AnalyzeOutcome.needsStyleChoice);
      await scenes.hideMinors();
      final a = scenes.view.value.shots.firstWhere((s) => s.id == 'a');
      expect(a.characterIds, <String>['mum']);
      expect(a.lines, isEmpty);
      expect(a.narration, 'It rained. Look!');
      expect(scenes.view.value.characters.map((c) => c.id), <String>['mum']);
      expect(scenes.view.value.prompt, isNull);
      expect(current.project!.characterIds, <String>['mum']);
      expect((await store.loadShots('p1')).firstWhere((s) => s.id == 'a').lines, isEmpty);
    });
  });

  group('editing', () {
    Future<void> seed() async {
      await store.saveScenes('p1', const <Scene>[]);
      structure.replies.add(structureResult(shots: 3));
      await scenes.analyze(twelveWords);
    }

    test('editing narration clears its audio and says nothing about the picture', () async {
      await seed();
      final audio = await store.putMedia('p1', 'n.wav', Uint8List.fromList(<int>[1]));
      await store.saveShots('p1', <Shot>[for (final s in scenes.view.value.shots) s.id == 's0' ? s.copyWith(narrationAudioPath: audio) : s]);
      await scenes.load();
      final edit = await scenes.editShot('s0', narration: 'New words.');
      expect(edit!.narrationChanged, isTrue);
      expect(edit.offerRegenerate, isFalse);
      expect(scenes.view.value.shots.first.narrationAudioPath, isNull);
      expect(await store.readMedia(audio), isNull);
    });

    test('editing the description of a shot with a picture offers a new picture', () async {
      await seed();
      await store.saveShots('p1', <Shot>[for (final s in scenes.view.value.shots) s.id == 's1' ? s.copyWith(imagePath: 'p1/x.jpg') : s]);
      await scenes.load();
      final edit = await scenes.editShot('s1', visual: 'a stormy sea');
      expect(edit!.offerRegenerate, isTrue);
      expect((await scenes.editShot('s1', visual: '  '))!.visualChanged, isFalse);
      expect(await scenes.editShot('missing', narration: 'x'), isNull);
    });

    test('shot length stays between 3 and 10 seconds', () async {
      await seed();
      await scenes.editShot('s0', durationMs: 500);
      expect(scenes.view.value.shots.first.durationMs, 3000);
      await scenes.editShot('s0', durationMs: 60000);
      expect(scenes.view.value.shots.first.durationMs, 10000);
    });

    test('add, delete and move keep the numbering in order', () async {
      await seed();
      final added = await scenes.addShot(sceneId: 'sc1', visual: 'a new view');
      expect(added!.order, 3);
      expect(scenes.view.value.scenes.single.shotIds, <String>['s0', 's1', 's2', added.id]);
      expect(await scenes.moveShot(added.id, 0), isTrue);
      expect(scenes.view.value.shots.map((s) => s.id).first, added.id);
      expect(<int>[for (final s in scenes.view.value.shots) s.order], <int>[0, 1, 2, 3]);
      expect(await scenes.deleteShot('s1'), isTrue);
      expect(<int>[for (final s in scenes.view.value.shots) s.order], <int>[0, 1, 2]);
      expect(await scenes.deleteShot('s1'), isFalse);
      expect((await store.loadShots('p1')).map((s) => s.id), isNot(contains('s1')));
    });

    test('no more than 15 shots, and a shot needs a scene and a description', () async {
      await seed();
      expect(await scenes.addShot(sceneId: 'nope', visual: 'x'), isNull);
      expect(await scenes.addShot(sceneId: 'sc1', visual: ' '), isNull);
      for (var i = 0; i < 12; i++) {
        expect(await scenes.addShot(sceneId: 'sc1', visual: 'v$i'), isNotNull);
      }
      expect(scenes.view.value.shots, hasLength(15));
      expect(await scenes.addShot(sceneId: 'sc1', visual: 'one too many'), isNull);
    });

    test('a shot moved into another scene joins that scene', () async {
      await seed();
      final second = await scenes.addScene('Two');
      final other = await scenes.addShot(sceneId: second.id, visual: 'elsewhere');
      expect(scenes.view.value.scenes.last.shotIds, <String>[other!.id]);
      await scenes.moveShot('s0', 3); // to the very end, after the shot of the second scene
      expect(scenes.view.value.shots.last.id, 's0');
      expect(scenes.view.value.shots.last.sceneId, second.id);
    });

    test('deleting a scene deletes its shots', () async {
      await seed();
      await scenes.deleteScene('sc1');
      expect(scenes.view.value.shots, isEmpty);
      expect(scenes.view.value.scenes, isEmpty);
      expect(current.project!.sceneIds, isEmpty);
    });

    test('renaming a scene is saved', () async {
      await seed();
      await scenes.renameScene('sc1', 'The beginning');
      expect((await store.loadScenes('p1')).single.heading, 'The beginning');
    });
  });
}
