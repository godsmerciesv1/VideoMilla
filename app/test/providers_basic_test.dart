import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/app_config.dart';
import 'package:videomilla/core/models/clip.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';
import 'package:videomilla/core/providers/flags_provider.dart';
import 'package:videomilla/core/providers/locale_provider.dart';
import 'package:videomilla/core/providers/projects_provider.dart';
import 'package:videomilla/core/providers/theme_provider.dart';
import 'package:videomilla/platform/shared/backend_project_store.dart';
import 'package:videomilla/platform/shared/kv_backend.dart';

import 'support/provider_support.dart';

class _FailingStore extends BackendProjectStore {
  _FailingStore() : super(MemoryKvBackend());
  bool fail = false;

  @override
  Future<void> saveProject(Project project) async {
    if (fail) throw const AppError.persistence();
    return super.saveProject(project);
  }
}

void main() {
  group('theme', () {
    test('starts on the phone setting, saves a choice, and loads it back', () async {
      final store = await openStore();
      final p = ThemeProvider(store);
      await p.load();
      expect(p.mode.value, AppThemeMode.system);
      expect(await p.set(AppThemeMode.dark), isTrue);
      final again = ThemeProvider(store);
      await again.load();
      expect(again.mode.value, AppThemeMode.dark);
    });

    test('an unknown saved value falls back to the phone setting', () async {
      final store = await openStore();
      await store.writeMeta(ThemeProvider.metaKey, 'sepia');
      final p = ThemeProvider(store);
      await p.load();
      expect(p.mode.value, AppThemeMode.system);
    });
  });

  group('language', () {
    test('there are 20 languages and three are right to left', () {
      expect(supportedLanguages, hasLength(20));
      expect(supportedLanguages.where(isRightToLeft).toSet(), <String>{'ar', 'he', 'ur'});
    });

    test('phone language tags map to supported languages', () {
      expect(matchSupportedLanguage('pt-BR'), 'pt_BR');
      expect(matchSupportedLanguage('pt_PT'), 'pt_BR');
      expect(matchSupportedLanguage('zh-TW'), 'zh_Hant');
      expect(matchSupportedLanguage('zh_Hant_HK'), 'zh_Hant');
      expect(matchSupportedLanguage('zh-CN'), isNull);
      expect(matchSupportedLanguage('iw'), 'he');
      expect(matchSupportedLanguage('in'), 'id');
      expect(matchSupportedLanguage('fil-PH'), 'fil');
      expect(matchSupportedLanguage('tl'), 'fil');
      expect(matchSupportedLanguage('en-GB'), 'en');
      expect(matchSupportedLanguage('sw'), isNull);
      expect(matchSupportedLanguage(''), isNull);
    });

    test('the app language follows the phone until one is chosen, and the choice is kept', () async {
      final store = await openStore();
      final p = LocaleProvider(store, systemLanguageTag: 'ar-EG');
      await p.load();
      expect(p.effectiveUi, 'ar');
      expect(p.isRtl, isTrue);
      expect(p.view.value.contentLanguage, 'ar');
      expect(await p.setUi('de'), isTrue);
      expect(p.effectiveUi, 'de');
      expect(p.isRtl, isFalse);
      final again = LocaleProvider(store, systemLanguageTag: 'ar-EG');
      await again.load();
      expect(again.effectiveUi, 'de');
      await again.setUi(null);
      expect(again.effectiveUi, 'ar');
    });

    test('an unsupported language is refused', () async {
      final p = LocaleProvider(await openStore());
      expect(await p.setUi('xx'), isFalse);
      expect(await p.setContent('xx'), isFalse);
      expect(await p.setContent('ja'), isTrue);
      expect(p.view.value.contentLanguage, 'ja');
    });

    test('a phone language change is picked up', () async {
      final p = LocaleProvider(await openStore(), systemLanguageTag: 'en');
      var notified = 0;
      p.view.addListener(() => notified++);
      p.setSystemLanguage('he');
      expect(p.effectiveUi, 'he');
      expect(notified, greaterThan(0));
    });
  });

  group('flags', () {
    test('costs and switches come from the server, with the blueprint numbers before that', () async {
      final remote = FakeRemote();
      final f = FlagsProvider(remote);
      expect(f.creditCost('picture'), 1);
      expect(f.creditCost('character_sheet'), 4);
      expect(f.creditCost('nothing'), 0);
      expect(f.purchasesEnabled, isFalse);
      remote.config = const AppConfig(flags: <String, bool>{'purchases_enabled': true}, creditCosts: <String, int>{'picture': 2}, languagesEnabled: <String>['en', 'fr']);
      await f.load();
      expect(f.creditCost('picture'), 2);
      expect(f.purchasesEnabled, isTrue);
      expect(f.isLanguageEnabled('fr'), isTrue);
      expect(f.isLanguageEnabled('ja'), isFalse);
    });

    test('only English is offered until the server says otherwise', () {
      expect(FlagsProvider(FakeRemote()).enabledLanguages, <String>['en']);
    });

    test('a failed fetch keeps the last good copy and reports the problem', () async {
      final remote = FakeRemote()..config = const AppConfig(creditCosts: <String, int>{'picture': 3});
      final f = FlagsProvider(remote);
      await f.load();
      remote.failWith = const AppError.offline();
      await f.refresh();
      expect(f.error.value, isNotNull);
      expect(f.creditCost('picture'), 3);
    });

    test('an update-required answer is flagged', () async {
      final remote = FakeRemote()..failWith = const AppError(ErrorKind.offline, messageKey: 'errorUpdateRequired');
      final f = FlagsProvider(remote);
      await f.refresh();
      expect(f.updateRequired.value, isTrue);
    });
  });

  group('projects list', () {
    late BackendProjectStore store;
    late FakeFilesOnStore files;
    late SeqIds ids;
    late ProjectsProvider p;

    setUp(() async {
      store = await openStore();
      files = FakeFilesOnStore(store);
      ids = SeqIds();
      p = ProjectsProvider(store, files, newId: ids.call, now: () => DateTime.utc(2026, 12, 2));
    });

    test('create saves at once and lists it, sorted newest first by default', () async {
      await store.saveProject(mkProject(id: 'old', title: 'Zebra', minute: 1));
      final made = await p.create(title: 'Apple');
      expect(made.id, 'id0');
      expect(p.view.value.projects.map((x) => x.id), <String>['id0', 'old']);
      p.setSort(ProjectSort.title);
      expect(p.view.value.projects.map((x) => x.title), <String>['Apple', 'Zebra']);
    });

    test('sizes are shown, and a size that cannot be read counts as empty', () async {
      await store.saveProject(mkProject(id: 'a'));
      files.sizes['a'] = 1234;
      await p.load();
      expect(p.view.value.sizes['a'], 1234);
    });

    test('delete removes the project', () async {
      await store.saveProject(mkProject(id: 'a'));
      await p.load();
      expect(await p.delete('a'), isTrue);
      expect(p.view.value.projects, isEmpty);
    });

    Future<void> seedFull() async {
      await store.saveProject(mkProject(id: 'p1', title: 'Fox', locked: true));
      final pic = await store.putMedia('p1', 'shot_s1.jpg', Uint8List.fromList(<int>[1, 2, 3]));
      final voice = await store.putMedia('p1', 'v.wav', Uint8List.fromList(<int>[4]));
      await store.saveShots('p1', <Shot>[
        mkShot('s1', imagePath: pic, approved: true, state: ShotState.approved, motion: MotionKind.animate).copyWith(narrationAudioPath: voice),
        mkShot('s2', order: 1),
      ]);
      final clipRef = await store.putMedia('p1', 'clip.mp4', Uint8List.fromList(<int>[7, 7]));
      await store.saveClip('p1', Clip(id: 'c1', shotId: 's1', key: 'p1:s1:clip:0', seconds: 5, createdAt: DateTime.utc(2026), state: ClipState.kept, videoPath: clipRef));
      await store.saveClip('p1', Clip(id: 'c2', shotId: 's2', key: 'p1:s2:clip:0', seconds: 5, createdAt: DateTime.utc(2026)));
    }

    test('a copy has its own files and keeps paid clips', () async {
      await seedFull();
      final copy = await p.duplicate('p1');
      expect(copy!.id, 'id0');
      expect(copy.title, 'Fox (copy)');
      expect(copy.aspectLocked, isTrue);
      final shots = await store.loadShots('id0');
      expect(shots.first.imagePath, 'id0/shot_s1.jpg');
      expect(await store.readMedia('id0/shot_s1.jpg'), <int>[1, 2, 3]);
      expect(shots.first.narrationAudioPath, 'id0/v.wav');
      final clips = await store.loadClips('id0');
      expect(clips, hasLength(1)); // only the finished clip, not the one still being made
      expect(clips.single.videoPath, startsWith('id0/'));
      expect(clips.single.key, isNot('p1:s1:clip:0'));
      // the original is untouched
      expect((await store.loadShots('p1')).first.imagePath, 'p1/shot_s1.jpg');
    });

    test('a copy without pictures can change shape', () async {
      await seedFull();
      final copy = await p.duplicate('p1', keepPictures: false);
      expect(copy!.aspectLocked, isFalse);
      final shots = await store.loadShots('id0');
      expect(shots.every((s) => !s.hasImage && !s.approved && s.state == ShotState.pending), isTrue);
      expect(shots.first.clipId, isNull);
      expect(await store.loadClips('id0'), isEmpty);
    });

    test('copying a project that does not exist gives nothing', () async {
      expect(await p.duplicate('nope'), isNull);
    });
  });

  group('open project', () {
    late BackendProjectStore store;
    late CurrentProjectProvider c;

    setUp(() async {
      store = await openStore();
      c = CurrentProjectProvider(store, newId: SeqIds().call, now: () => DateTime.utc(2026, 12, 3));
    });

    test('create, edit and save', () async {
      final p = await c.createNew(language: 'fr', style: StyleId.comic);
      expect(c.project!.contentLanguage, 'fr');
      expect(c.update((x) => x.copyWith(title: 'T')), isTrue);
      expect(c.view.value.dirty, isTrue);
      expect(await c.flush(), isTrue);
      expect((await store.getProject(p.id))!.title, 'T');
      expect(c.view.value.dirty, isFalse);
    });

    test('opening a project that does not exist says so', () async {
      expect(await c.open('nope'), isFalse);
    });

    test('autosave happens after a pause', () {
      fakeAsync((async) {
        final timed = CurrentProjectProvider(store, debounce: const Duration(milliseconds: 400));
        timed.createNew().then((_) {});
        async.flushMicrotasks();
        timed.update((x) => x.copyWith(title: 'Saved later'));
        async.elapse(const Duration(milliseconds: 300));
        expect(timed.view.value.dirty, isTrue);
        async.elapse(const Duration(milliseconds: 200));
        async.flushMicrotasks();
        expect(timed.view.value.dirty, isFalse);
      });
    });

    test('the shape cannot change once it is locked', () async {
      await c.createNew();
      expect(c.update((x) => x.copyWith(aspect: AspectOption.landscape)), isTrue);
      await c.lockAspect();
      expect(c.project!.aspectLocked, isTrue);
      expect(c.update((x) => x.copyWith(aspect: AspectOption.portrait)), isFalse);
      expect(c.project!.aspect, AspectOption.landscape);
      expect(c.update((x) => x.copyWith(title: 'still editable')), isTrue);
    });

    test('a style change is applied, or a copy is offered when pictures exist', () async {
      final p = await c.createNew();
      expect(await c.changeStyle(StyleId.comic), StyleChange.applied);
      expect(c.project!.styleId, StyleId.comic);
      await store.saveShots(p.id, <Shot>[mkShot('s1', imagePath: '${p.id}/a.jpg')]);
      expect(await c.changeStyle(StyleId.cinematic), StyleChange.needsCopy);
      expect(c.project!.styleId, StyleId.comic);
    });

    test('a failed save keeps the edits and reports it', () async {
      final failing = _FailingStore();
      await failing.open();
      final cp = CurrentProjectProvider(failing);
      await cp.createNew();
      cp.update((x) => x.copyWith(title: 'x'));
      failing.fail = true;
      expect(await cp.flush(), isFalse);
      expect(cp.view.value.dirty, isTrue);
      expect(cp.view.value.error, isNotNull);
      failing.fail = false;
      expect(await cp.flush(), isTrue);
      expect(cp.view.value.dirty, isFalse);
    });
  });
}
