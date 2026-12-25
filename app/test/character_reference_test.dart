import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/logic/job_queue.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/generation_job.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/providers/character_provider.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';
import 'package:videomilla/core/providers/reference_provider.dart';
import 'package:videomilla/core/services/image_service.dart';
import 'package:videomilla/platform/shared/backend_project_store.dart';

import 'support/provider_support.dart';

const String templatesJson = '''
{"templates":[
 {"id":"hero","name":"Young Hero","ageBand":"teen","hair":"short","outfit":"jacket","expressions":["smile"]},
 {"id":"elder","name":"Wise Elder","ageBand":"elder"},
 {"id":"child","name":"Child","ageBand":"child","cartoonOnly":true},
 {"id":"","name":"No id"},
 {"id":"x"},
 "junk"
]}
''';

void main() {
  late BackendProjectStore store;
  late FakeImages images;
  late CurrentProjectProvider current;
  late JobQueue queue;
  late CharacterProvider chars;
  late SeqIds ids;

  Future<void> setUpProject({StyleId style = StyleId.storybook}) async {
    store = await openStore();
    images = FakeImages();
    ids = SeqIds();
    current = CurrentProjectProvider(store, now: () => DateTime.utc(2026, 12, 3));
    await store.saveProject(mkProject(id: 'p1', style: style));
    await current.open('p1');
    queue = JobQueue(store: store, runner: (j) => chars.runJob(j), delay: (d) async {});
    chars = CharacterProvider(store, images, queue, current, newId: ids.call);
    chars.setTemplates(parseTemplates(templatesJson));
  }

  setUp(() => setUpProject());

  group('Cartoon Me', () {
    final photo = Uint8List.fromList(<int>[9, 9, 9]);

    test('four self-mode portraits from the one photo, which is not stored', () async {
      final c = (await chars.makeSelfSheet(photo, name: 'Me'))!;
      expect(CharacterProvider.hasSheet(c), isTrue);
      expect(images.requests, hasLength(4));
      expect(images.requests.every((r) => r.selfMode && r.references.single == photo), isTrue);
      expect(images.requests.map((r) => r.key).toSet(), hasLength(4));
      expect(c.approved, isFalse);
      expect(await chars.update(c.id, ageBand: AgeBand.child), isFalse);
    });

    test('a refusal makes nothing', () async {
      images.failWith = const AppError.moderation(detail: 'selfie_minor');
      expect(await chars.makeSelfSheet(photo, name: 'Me'), isNull);
      expect(images.requests, hasLength(1));
      expect(chars.view.value.error?.detail, 'selfie_minor');
      expect(chars.view.value.characters, isEmpty);
    });

    test('not offered outside the cartoon styles', () async {
      await setUpProject(style: StyleId.cinematic);
      expect(await chars.makeSelfSheet(photo, name: 'Me'), isNull);
      expect(images.requests, isEmpty);
    });
  });

  test('a reference is not even read when the person chooses Stop', () async {
    var prepared = 0;
    final refs = ReferenceProvider(store, images, (b) async {
      prepared++;
      return b;
    });
    expect(await refs.add(Uint8List(3), projectId: 'p1', confirmRights: () async => false), ReferenceOutcome.declined);
    expect(prepared, 0);
    expect(refs.view.value.refs, isEmpty);
  });

  group('templates', () {
    test('bad entries are skipped and the fields are read', () {
      final t = parseTemplates(templatesJson);
      expect(t.map((x) => x.id), <String>['hero', 'elder', 'child']);
      expect(t.first.ageBand, AgeBand.teen);
      expect(t.first.expressions, <String>['smile']);
      expect(t.last.cartoonOnly, isTrue);
      expect(parseTemplates('{}'), isEmpty);
      expect(parseTemplates(jsonEncode(<String>['a'])), isEmpty);
    });

    test('the Child template is only offered in the four cartoon styles', () async {
      expect(chars.templatesFor(StyleId.comic).map((t) => t.id), contains('child'));
      expect(chars.templatesFor(StyleId.cinematic).map((t) => t.id), isNot(contains('child')));
    });
  });

  group('cast', () {
    test('add from a template and from nothing', () async {
      final c = await chars.add(templateId: 'elder');
      expect(c!.name, 'Wise Elder');
      expect(c.ageBand, AgeBand.elder);
      expect(c.id, 'cid0');
      expect((await store.loadCharacters('p1')).single.id, c.id);
      expect(current.project!.characterIds, <String>[c.id]);
      final blank = await chars.add(name: 'Zed');
      expect(blank!.name, 'Zed');
    });

    test('at most six characters', () async {
      for (var i = 0; i < 6; i++) {
        expect(await chars.add(name: 'C$i'), isNotNull);
      }
      expect(await chars.add(name: 'seventh'), isNull);
    });

    test('children and teenagers are refused in a style that is not a cartoon', () async {
      await setUpProject(style: StyleId.cinematic);
      expect(await chars.add(templateId: 'hero'), isNull);
      expect(await chars.add(templateId: 'child'), isNull);
      expect(await chars.add(templateId: 'elder'), isNotNull);
      final c = (await chars.add(name: 'Adult'))!;
      expect(await chars.update(c.id, ageBand: AgeBand.child), isFalse);
    });

    test('changing how a character looks withdraws approval, changing the name does not', () async {
      final c = (await chars.add(name: 'Mara'))!;
      await store.saveCharacters('p1', <CharacterProfile>[c.copyWith(portraitPaths: fourPortraits('p1', c.id), approved: true)]);
      await chars.load();
      await chars.update(c.id, name: 'Maria');
      expect(chars.byId(c.id)!.approved, isTrue);
      await chars.update(c.id, hair: 'red braids');
      expect(chars.byId(c.id)!.approved, isFalse);
    });

    test('swapping the template after approval resets the sheet', () async {
      final c = (await chars.add(templateId: 'elder'))!;
      final refs = <String>[for (var i = 0; i < 4; i++) await store.putMedia('p1', 'portrait_${c.id}_$i.jpg', Uint8List.fromList(<int>[i]))];
      await store.saveCharacters('p1', <CharacterProfile>[c.copyWith(portraitPaths: refs, approved: true, voiceId: 'v1')]);
      await chars.load();
      expect(await chars.swapTemplate(c.id, 'hero'), isTrue);
      final n = chars.byId(c.id)!;
      expect(n.approved, isFalse);
      expect(n.portraitPaths, isEmpty);
      expect(n.voiceId, 'v1'); // the voice is kept
      expect(await store.readMedia(refs.first), isNull);
      expect(await chars.swapTemplate(c.id, 'nope'), isFalse);
    });

    test('voice, references and removal', () async {
      final c = (await chars.add(name: 'Mara'))!;
      await chars.assignVoice(c.id, 'warm-1');
      expect(chars.byId(c.id)!.voiceId, 'warm-1');
      await chars.setReferences(c.id, <String>['a', 'b', 'c', 'd', 'e']);
      expect(chars.byId(c.id)!.referencePaths, hasLength(4));
      await chars.setNarratorVoice('deep-2');
      expect(current.project!.narratorVoiceId, 'deep-2');
      await chars.remove(c.id);
      expect(chars.view.value.characters, isEmpty);
    });
  });

  group('sheets', () {
    test('four portraits are made, saved in their places, and can then be approved', () async {
      final c = (await chars.add(name: 'Mara'))!;
      expect(await chars.generateSheet(c.id), 4);
      await queue.idle;
      final saved = (await store.loadCharacters('p1')).single;
      expect(saved.portraitPaths, hasLength(4));
      expect(saved.portraitPaths.every((p) => p.isNotEmpty), isTrue);
      expect(saved.portraitPaths.first, 'p1/portrait_${c.id}_0.jpg');
      await chars.load();
      expect(CharacterProvider.hasSheet(chars.byId(c.id)!), isTrue);
      expect(images.requests, hasLength(4));
      expect(images.requests.every((r) => r.width == 448 && r.height == 448 && r.kind == JobKind.portrait), isTrue);
      expect(images.requests.map((r) => r.prompt).toSet(), portraitPrompts.toSet());
      expect(chars.castApproved(<String>[c.id]), isFalse);
      expect(await chars.approve(c.id), isTrue);
      expect(chars.castApproved(<String>[c.id]), isTrue);
      await chars.unapprove(c.id);
      expect(chars.castApproved(<String>[c.id]), isFalse);
    });

    test('a sheet cannot be approved before it exists', () async {
      final c = (await chars.add(name: 'Mara'))!;
      expect(await chars.approve(c.id), isFalse);
    });

    test('one portrait can be made again on its own', () async {
      final c = (await chars.add(name: 'Mara'))!;
      await chars.generateSheet(c.id);
      await queue.idle;
      images.requests.clear();
      expect(await chars.regeneratePortrait(c.id, 2), isTrue);
      await queue.idle;
      expect(images.requests, hasLength(1));
      expect(images.requests.single.prompt, portraitPrompts[2]);
      expect(await chars.regeneratePortrait(c.id, 9), isFalse);
    });

    test('a refused portrait is reported for that portrait only', () async {
      final c = (await chars.add(name: 'Mara'))!;
      images.failWith = const AppError.moderation();
      await chars.generateSheet(c.id);
      await queue.idle;
      await Future<void>.delayed(Duration.zero);
      final sheet = chars.view.value.sheets[c.id]!;
      expect(sheet.pending, isEmpty);
      expect(sheet.failed.keys.toSet(), <int>{0, 1, 2, 3});
      expect(sheet.failed[0]!.kind, ErrorKind.moderation);
      images.failWith = null;
      expect(await chars.regeneratePortrait(c.id, 1), isTrue);
      await queue.idle;
      await Future<void>.delayed(Duration.zero);
      expect((await store.loadCharacters('p1')).single.portraitPaths[1], isNotEmpty);
    });

    test('a character deleted while its portrait waited is ignored', () async {
      final c = (await chars.add(name: 'Mara'))!;
      await chars.remove(c.id);
      await queue.enqueue(kind: JobKind.portrait, projectId: 'p1', shotId: '${c.id}-p0');
      await queue.idle;
      expect(images.requests, isEmpty);
    });

    test('references of the character are sent with the request', () async {
      final c = (await chars.add(name: 'Mara'))!;
      final ref = await store.putMedia('p1', 'ref_1.jpg', Uint8List.fromList(<int>[5, 5]));
      await chars.setReferences(c.id, <String>[ref]);
      await chars.regeneratePortrait(c.id, 0);
      await queue.idle;
      expect(images.requests.single.references.single, <int>[5, 5]);
    });
  });

  group('reference pictures', () {
    late ReferenceProvider refs;
    final raw = Uint8List.fromList(<int>[1, 2, 3]);

    setUp(() {
      refs = ReferenceProvider(store, images, (b) async => b, newId: SeqIds().call);
    });

    test('a clean picture is kept', () async {
      expect(await refs.add(raw, projectId: 'p1', confirmRights: () async => true), ReferenceOutcome.added);
      expect(refs.view.value.refs.single, 'p1/ref_id0.jpg');
      expect(await store.readMedia(refs.view.value.refs.single), <int>[1, 2, 3]);
    });

    test('at most four', () async {
      for (var i = 0; i < 4; i++) {
        await refs.add(raw, projectId: 'p1', confirmRights: () async => true);
      }
      expect(await refs.add(raw, projectId: 'p1', confirmRights: () async => true), ReferenceOutcome.full);
      expect(refs.view.value.refs, hasLength(4));
    });

    test('a face, a refusal, a failed check and a bad file are all thrown away', () async {
      images.verdict = const ReferenceVerdict(face: true, ok: false);
      expect(await refs.add(raw, projectId: 'p1', confirmRights: () async => true), ReferenceOutcome.faceFound);
      images.verdict = const ReferenceVerdict(face: false, ok: false);
      expect(await refs.add(raw, projectId: 'p1', confirmRights: () async => true), ReferenceOutcome.notAllowed);
      images.checkFails = true;
      expect(await refs.add(raw, projectId: 'p1', confirmRights: () async => true), ReferenceOutcome.checkFailed);
      final bad = ReferenceProvider(store, images, (b) async => throw const FormatException('x'));
      expect(await bad.add(raw, projectId: 'p1', confirmRights: () async => true), ReferenceOutcome.notAnImage);
      expect(refs.view.value.refs, isEmpty);
    });

    test('removing one deletes its file', () async {
      await refs.add(raw, projectId: 'p1', confirmRights: () async => true);
      final ref = refs.view.value.refs.single;
      await refs.remove(ref);
      expect(refs.view.value.refs, isEmpty);
      expect(await store.readMedia(ref), isNull);
    });

    test('it can start from saved references', () {
      refs.load(<String>['a', 'b', 'c', 'd', 'e']);
      expect(refs.view.value.refs, hasLength(4));
    });
  });
}
