import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/clip.dart';
import 'package:videomilla/core/models/generation_job.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/scene.dart';
import 'package:videomilla/core/models/series.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/platform/shared/backend_project_store.dart';
import 'package:videomilla/platform/shared/kv_backend.dart';

/// A backend that works until told to fail, to prove the store falls back instead of crashing.
class FlakyBackend extends MemoryKvBackend {
  bool failOpen = false;
  bool failWrites = false;

  @override
  Future<void> open() async {
    if (failOpen) throw StateError('blocked');
  }

  @override
  Future<void> putString(String store, String key, String value) async {
    if (failWrites) throw StateError('full');
    return super.putString(store, key, value);
  }
}

Project project(String id, {int minute = 0}) => Project(
      id: id,
      title: 'Project $id',
      createdAt: DateTime.utc(2026, 12, 1, 10, minute),
      updatedAt: DateTime.utc(2026, 12, 1, 10, minute),
    );

Future<BackendProjectStore> opened([KvBackend? backend]) async {
  final store = BackendProjectStore(backend ?? MemoryKvBackend());
  await store.open();
  return store;
}

void main() {
  group('projects, scenes, shots, characters, clips, series, jobs', () {
    test('projects are saved, read, listed newest first, and deleted', () async {
      final s = await opened();
      await s.saveProject(project('a', minute: 1));
      await s.saveProject(project('b', minute: 5));
      expect((await s.getProject('a'))?.title, 'Project a');
      expect(await s.getProject('missing'), isNull);
      expect((await s.listProjects()).map((p) => p.id), <String>['b', 'a']);
      await s.deleteProject('a');
      expect(await s.getProject('a'), isNull);
    });

    test('shots come back in order and belong to their project', () async {
      final s = await opened();
      Shot shot(String id, int order) => Shot(id: id, sceneId: 'sc', order: order, durationMs: 4000, visual: 'v$id');
      await s.saveShots('p1', <Shot>[shot('c', 2), shot('a', 0), shot('b', 1)]);
      await s.saveShot('p2', shot('z', 0));
      expect((await s.loadShots('p1')).map((x) => x.id), <String>['a', 'b', 'c']);
      expect((await s.loadShots('p2')).map((x) => x.id), <String>['z']);
      await s.deleteShot('p1', 'b');
      expect((await s.loadShots('p1')).map((x) => x.id), <String>['a', 'c']);
    });

    test('scenes, characters, clips, series and the job queue round-trip', () async {
      final s = await opened();
      await s.saveScenes('p1', <Scene>[const Scene(id: 'two', order: 1), const Scene(id: 'one', order: 0, heading: 'Start')]);
      expect((await s.loadScenes('p1')).map((x) => x.id), <String>['one', 'two']);

      await s.saveCharacters('p1', <CharacterProfile>[const CharacterProfile(id: 'c1', name: 'Mara', hair: 'braids')]);
      expect((await s.loadCharacters('p1')).single.hair, 'braids');
      expect(await s.loadCharacters('none'), isEmpty);

      await s.saveClip('p1', Clip(id: 'k1', shotId: 'a', key: 'key1', seconds: 5, createdAt: DateTime.utc(2026, 12, 1)));
      expect((await s.loadClips('p1')).single.key, 'key1');

      await s.saveSeries(const Series(id: 'sr1', title: 'Lantern', summary: 'So far.'));
      expect((await s.getSeries('sr1'))?.summary, 'So far.');
      expect((await s.listSeries()).length, 1);
      await s.deleteSeries('sr1');
      expect(await s.listSeries(), isEmpty);

      await s.saveJobs(<GenerationJob>[GenerationJob(id: 'j1', kind: JobKind.picture, key: 'p1:a:picture:0', createdAt: DateTime.utc(2026, 12, 1))]);
      expect((await s.loadJobs()).single.key, 'p1:a:picture:0');
    });

    test('deleting a project removes all of its data and media, and nothing of another project', () async {
      final s = await opened();
      await s.saveProject(project('a'));
      await s.saveProject(project('b'));
      await s.saveShot('a', const Shot(id: 's1', sceneId: 'sc', order: 0, durationMs: 4000, visual: 'v'));
      await s.saveShot('b', const Shot(id: 's1', sceneId: 'sc', order: 0, durationMs: 4000, visual: 'v'));
      await s.saveScenes('a', <Scene>[const Scene(id: 'x', order: 0)]);
      final ref = await s.putMedia('a', 'pic.jpg', Uint8List.fromList(<int>[1, 2, 3]));
      final other = await s.putMedia('b', 'pic.jpg', Uint8List.fromList(<int>[9]));
      await s.deleteProject('a');
      expect(await s.loadShots('a'), isEmpty);
      expect(await s.loadScenes('a'), isEmpty);
      expect(await s.readMedia(ref), isNull);
      expect(await s.mediaBytes('a'), 0);
      expect((await s.loadShots('b')).length, 1);
      expect(await s.readMedia(other), isNotNull);
    });
  });

  group('media and settings', () {
    test('media is stored under an opaque reference, sized, read and deleted', () async {
      final s = await opened();
      final ref = await s.putMedia('p1', 'a.mp3', Uint8List.fromList(<int>[1, 2, 3, 4]));
      await s.putMedia('p1', 'b.mp3', Uint8List.fromList(<int>[5, 6]));
      expect(await s.readMedia(ref), <int>[1, 2, 3, 4]);
      expect(await s.mediaBytes('p1'), 6);
      await s.deleteMedia(ref);
      expect(await s.readMedia(ref), isNull);
      expect(await s.mediaBytes('p1'), 2);
    });

    test('settings are read and written', () async {
      final s = await opened();
      expect(await s.readMeta('theme'), isNull);
      await s.writeMeta('theme', 'dark');
      expect(await s.readMeta('theme'), 'dark');
    });
  });

  group('schema versions', () {
    test('a new store records its version; a store at an older version is migrated once', () async {
      final backend = MemoryKvBackend();
      await backend.putString(KvStores.meta, '__schema_version', '1');
      var ran = 0;
      final s = BackendProjectStore(backend, targetSchemaVersion: 2, migrations: <int, StoreMigration>{
        2: (b) async {
          ran++;
          await b.putString(KvStores.meta, 'migrated', 'yes');
        },
      });
      await s.open();
      expect(ran, 1);
      expect(s.degraded, isFalse);
      expect(await backend.getString(KvStores.meta, '__schema_version'), '2');
      await BackendProjectStore(backend, targetSchemaVersion: 2, migrations: <int, StoreMigration>{2: (b) async => ran++}).open();
      expect(ran, 1); // already at version 2
    });

    test('data written by a newer version is never touched: the store runs in memory instead', () async {
      final backend = MemoryKvBackend();
      await backend.putString(KvStores.meta, '__schema_version', '9');
      await backend.putString(KvStores.projects, 'old', '{"id":"old"}');
      final s = BackendProjectStore(backend);
      await s.open();
      expect(s.degraded, isTrue);
      expect(s.degradedReason, 'newer_schema');
      await s.saveProject(project('new'));
      expect(await backend.getString(KvStores.projects, 'new'), isNull); // the real data is untouched
      expect(await backend.getString(KvStores.meta, '__schema_version'), '9');
    });

    test('a record written by a newer model version is refused as corrupt, not guessed at', () async {
      final backend = MemoryKvBackend();
      final s = await opened(backend);
      await backend.putString(KvStores.projects, 'future', '{"id":"future","title":"x","schemaVersion":99}');
      await expectLater(s.getProject('future'), throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.corrupt)));
    });
  });

  group('trouble', () {
    test('an unreadable record raises corrupt for that record; lists skip it and keep the rest', () async {
      final backend = MemoryKvBackend();
      final s = await opened(backend);
      await s.saveProject(project('good'));
      await backend.putString(KvStores.projects, 'bad', 'not json {');
      await expectLater(s.getProject('bad'), throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.corrupt)));
      expect((await s.listProjects()).map((p) => p.id), <String>['good']);
      expect(s.corruptKeys, contains('projects/bad'));
    });

    test('if the engine cannot open, the store works in memory and says so', () async {
      final s = await opened(FlakyBackend()..failOpen = true);
      expect(s.degraded, isTrue);
      expect(s.degradedReason, 'unavailable');
      await s.saveProject(project('a'));
      expect((await s.getProject('a'))?.id, 'a');
    });

    test('if a write fails later, the store switches to memory and the write still succeeds', () async {
      final backend = FlakyBackend();
      final s = await opened(backend);
      await s.saveProject(project('a'));
      expect(s.degraded, isFalse);
      backend.failWrites = true;
      await s.saveProject(project('b'));
      expect(s.degraded, isTrue);
      expect((await s.getProject('b'))?.id, 'b');
    });

    test('a storage-full error is shown to the person, not hidden by the fallback', () async {
      final backend = _FullBackend();
      final s = await opened(backend);
      await expectLater(s.saveProject(project('a')), throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.storage)));
      expect(s.degraded, isFalse);
    });
  });
}

class _FullBackend extends MemoryKvBackend {
  @override
  Future<void> putString(String store, String key, String value) async {
    if (store == KvStores.projects) throw const AppError.storageFull(detail: 'quota');
    return super.putString(store, key, value);
  }
}
