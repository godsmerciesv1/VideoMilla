import 'dart:convert';
import 'dart:typed_data';

import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/clip.dart';
import 'package:videomilla/core/models/generation_job.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/scene.dart';
import 'package:videomilla/core/models/series.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/platform/shared/kv_backend.dart';

/// The layout version of the stored data. Raise it when the layout changes and add a migration.
const int storeSchemaVersion = 1;

const String _schemaKey = '__schema_version';

/// A migration brings stored data up to its version, and runs once when the store opens.
typedef StoreMigration = Future<void> Function(KvBackend backend);

/// The [ProjectStore] logic, written once against a [KvBackend] (blueprint Section 15).
///
/// * Every call is guarded. If the engine fails (full, blocked, private browsing) the store switches to a
///   memory backend, sets [degraded] so the app can warn, and carries on; it never crashes the app.
/// * A store written by a newer app version is not touched: the store runs in memory instead of risking a
///   downgrade of the person's data.
/// * A record that cannot be read raises `AppError.corrupt` for that record. Lists skip such records and
///   remember them in [corruptKeys], so one bad project never hides the others.
class BackendProjectStore implements ProjectStore {
  BackendProjectStore(
    this._primary, {
    KvBackend? fallback,
    this.targetSchemaVersion = storeSchemaVersion,
    this.migrations = const <int, StoreMigration>{},
  }) : _fallback = fallback ?? MemoryKvBackend();

  final KvBackend _primary;
  final KvBackend _fallback;
  final int targetSchemaVersion;

  /// Migrations by the version they produce: `migrations[2]` upgrades a version 1 store to version 2.
  final Map<int, StoreMigration> migrations;

  late KvBackend _active = _primary;
  bool _degraded = false;
  final Set<String> _corrupt = <String>{};

  /// Why the store fell back to memory, for support: `unavailable` or `newer_schema`.
  String? degradedReason;

  /// Records skipped because they could not be read, as `store/key`.
  Set<String> get corruptKeys => Set<String>.unmodifiable(_corrupt);

  @override
  bool get degraded => _degraded;

  void _degrade(String reason) {
    _degraded = true;
    degradedReason = reason;
    _active = _fallback;
  }

  @override
  Future<void> open() async {
    try {
      await _primary.open();
      final stored = int.tryParse(await _primary.getString(KvStores.meta, _schemaKey) ?? '') ?? 0;
      if (stored > targetSchemaVersion) {
        _degrade('newer_schema'); // never rewrite data made by a newer version
      } else {
        for (var v = stored + 1; v <= targetSchemaVersion; v++) {
          await migrations[v]?.call(_primary);
        }
        if (stored != targetSchemaVersion) {
          await _primary.putString(KvStores.meta, _schemaKey, '$targetSchemaVersion');
        }
        _active = _primary;
      }
    } on Object {
      _degrade('unavailable');
    }
    if (_degraded) {
      try {
        await _fallback.open();
      } on Object {
        // The memory backend cannot really fail; if it does, calls will report persistence errors.
      }
    }
  }

  /// Runs [op] on the active backend; if the engine itself fails, switches to memory and runs it again.
  Future<T> _run<T>(Future<T> Function(KvBackend backend) op) async {
    try {
      return await op(_active);
    } on AppError {
      rethrow;
    } on Object {
      if (identical(_active, _fallback)) throw const AppError.persistence(detail: 'memory_failed');
      _degrade('unavailable');
      try {
        return await op(_active);
      } on Object {
        throw const AppError.persistence(detail: 'memory_failed');
      }
    }
  }

  @override
  Future<int> schemaVersion() async => targetSchemaVersion;

  // ---- decoding ----

  Map<String, dynamic> _map(String text, String where) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      // fall through
    }
    _corrupt.add(where);
    throw AppError.corrupt(detail: where);
  }

  List<Map<String, dynamic>> _list(String text, String where) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is List<dynamic> && decoded.every((e) => e is Map<String, dynamic>)) {
        return <Map<String, dynamic>>[for (final e in decoded) e as Map<String, dynamic>];
      }
    } on FormatException {
      // fall through
    }
    _corrupt.add(where);
    throw AppError.corrupt(detail: where);
  }

  /// Refuses a record written by a newer version of the app.
  void _checkVersion(Map<String, dynamic> json, String where) {
    final v = json['schemaVersion'];
    if (v is int && v > Project.currentSchemaVersion) {
      _corrupt.add(where);
      throw AppError.corrupt(detail: where);
    }
  }

  T _parse<T>(Map<String, dynamic> json, String where, T Function(Map<String, dynamic>) from) {
    _checkVersion(json, where);
    try {
      return from(json);
    } on AppError {
      rethrow;
    } on Object {
      _corrupt.add(where);
      throw AppError.corrupt(detail: where);
    }
  }

  Future<T?> _getOne<T>(String store, String key, T Function(Map<String, dynamic>) from) async {
    final text = await _run((b) => b.getString(store, key));
    if (text == null) return null;
    final where = '$store/$key';
    return _parse(_map(text, where), where, from);
  }

  Future<List<T>> _getMany<T>(String store, String prefix, T Function(Map<String, dynamic>) from) async {
    final keys = await _run((b) => b.keys(store, prefix: prefix));
    final out = <T>[];
    for (final key in keys) {
      try {
        final item = await _getOne(store, key, from);
        if (item != null) out.add(item);
      } on AppError catch (e) {
        if (e.kind != ErrorKind.corrupt) rethrow; // skip the bad record, keep the rest
      }
    }
    return out;
  }

  Future<void> _putJson(String store, String key, Object json) =>
      _run((b) => b.putString(store, key, jsonEncode(json)));

  Future<void> _deleteByPrefix(String store, String prefix) => _run((b) async {
        for (final key in await b.keys(store, prefix: prefix)) {
          await b.delete(store, key);
        }
      });

  // ---- projects ----

  @override
  Future<List<Project>> listProjects() async {
    final all = await _getMany(KvStores.projects, '', Project.fromJson);
    all.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return all;
  }

  @override
  Future<Project?> getProject(String id) => _getOne(KvStores.projects, id, Project.fromJson);

  @override
  Future<void> saveProject(Project project) => _putJson(KvStores.projects, project.id, project.toJson());

  @override
  Future<void> deleteProject(String id) async {
    await _run((b) => b.delete(KvStores.projects, id));
    await _run((b) => b.delete(KvStores.scenes, id));
    await _run((b) => b.delete(KvStores.characters, id));
    final prefix = '$id/';
    await _deleteByPrefix(KvStores.shots, prefix);
    await _deleteByPrefix(KvStores.clips, prefix);
    await _deleteByPrefix(KvStores.blobs, prefix);
    await _deleteByPrefix(KvStores.blobMeta, prefix);
    await _deleteByPrefix(KvStores.checkpoints, prefix);
  }

  // ---- scenes, shots, characters, clips ----

  @override
  Future<List<Scene>> loadScenes(String projectId) async {
    final text = await _run((b) => b.getString(KvStores.scenes, projectId));
    if (text == null) return <Scene>[];
    final where = '${KvStores.scenes}/$projectId';
    final scenes = <Scene>[for (final j in _list(text, where)) _parse(j, where, Scene.fromJson)];
    scenes.sort((a, b) => a.order.compareTo(b.order));
    return scenes;
  }

  @override
  Future<void> saveScenes(String projectId, List<Scene> scenes) =>
      _putJson(KvStores.scenes, projectId, <Map<String, dynamic>>[for (final s in scenes) s.toJson()]);

  @override
  Future<List<Shot>> loadShots(String projectId) async {
    final shots = await _getMany(KvStores.shots, '$projectId/', Shot.fromJson);
    shots.sort((a, b) => a.order.compareTo(b.order));
    return shots;
  }

  @override
  Future<void> saveShot(String projectId, Shot shot) => _putJson(KvStores.shots, '$projectId/${shot.id}', shot.toJson());

  @override
  Future<void> saveShots(String projectId, List<Shot> shots) async {
    for (final shot in shots) {
      await saveShot(projectId, shot);
    }
  }

  @override
  Future<void> deleteShot(String projectId, String shotId) => _run((b) => b.delete(KvStores.shots, '$projectId/$shotId'));

  @override
  Future<List<CharacterProfile>> loadCharacters(String projectId) async {
    final text = await _run((b) => b.getString(KvStores.characters, projectId));
    if (text == null) return <CharacterProfile>[];
    final where = '${KvStores.characters}/$projectId';
    return <CharacterProfile>[for (final j in _list(text, where)) _parse(j, where, CharacterProfile.fromJson)];
  }

  @override
  Future<void> saveCharacters(String projectId, List<CharacterProfile> characters) =>
      _putJson(KvStores.characters, projectId, <Map<String, dynamic>>[for (final c in characters) c.toJson()]);

  @override
  Future<List<Clip>> loadClips(String projectId) async {
    final clips = await _getMany(KvStores.clips, '$projectId/', Clip.fromJson);
    clips.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return clips;
  }

  @override
  Future<void> saveClip(String projectId, Clip clip) => _putJson(KvStores.clips, '$projectId/${clip.id}', clip.toJson());

  // ---- the job queue ----

  @override
  Future<List<GenerationJob>> loadJobs() async {
    final text = await _run((b) => b.getString(KvStores.jobs, 'all'));
    if (text == null) return <GenerationJob>[];
    const where = '${KvStores.jobs}/all';
    return <GenerationJob>[for (final j in _list(text, where)) _parse(j, where, GenerationJob.fromJson)];
  }

  @override
  Future<void> saveJobs(List<GenerationJob> jobs) =>
      _putJson(KvStores.jobs, 'all', <Map<String, dynamic>>[for (final j in jobs) j.toJson()]);

  // ---- series ----

  @override
  Future<List<Series>> listSeries() => _getMany(KvStores.series, '', Series.fromJson);

  @override
  Future<Series?> getSeries(String id) => _getOne(KvStores.series, id, Series.fromJson);

  @override
  Future<void> saveSeries(Series series) => _putJson(KvStores.series, series.id, series.toJson());

  @override
  Future<void> deleteSeries(String id) => _run((b) => b.delete(KvStores.series, id));

  // ---- media ----

  @override
  Future<String> putMedia(String projectId, String name, Uint8List bytes) async {
    final ref = '$projectId/$name';
    await _run((b) async {
      await b.putBytes(KvStores.blobs, ref, bytes);
      await b.putString(KvStores.blobMeta, ref, '${bytes.length}');
    });
    return ref;
  }

  @override
  Future<Uint8List?> readMedia(String ref) => _run((b) => b.getBytes(KvStores.blobs, ref));

  @override
  Future<void> deleteMedia(String ref) => _run((b) async {
        await b.delete(KvStores.blobs, ref);
        await b.delete(KvStores.blobMeta, ref);
      });

  @override
  Future<int> mediaBytes(String projectId) => _run((b) async {
        var total = 0;
        for (final key in await b.keys(KvStores.blobMeta, prefix: '$projectId/')) {
          total += int.tryParse(await b.getString(KvStores.blobMeta, key) ?? '') ?? 0;
        }
        return total;
      });

  // ---- settings ----

  @override
  Future<String?> readMeta(String key) => _run((b) => b.getString(KvStores.meta, key));

  @override
  Future<void> writeMeta(String key, String value) => _run((b) => b.putString(KvStores.meta, key, value));
}
