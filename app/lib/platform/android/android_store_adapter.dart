import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:videomilla/platform/android/media_files.dart';
import 'package:videomilla/platform/shared/backend_project_store.dart';
import 'package:videomilla/platform/shared/kv_backend.dart';

/// The Android storage engine (blueprint F133): text records (projects, shots, characters and so on) in a SQLite
/// table, pictures, audio and clips as files under the app's documents folder. Everything the project store
/// needs is written once against [KvBackend], so the logic (migrations, corrupt records, the in-memory fallback
/// and its warning flag) is the shared, tested [BackendProjectStore].
///
/// Not covered by tests on the build machine: the SQLite calls need a real device (gate G15 and the first run).
class AndroidKvBackend implements KvBackend {
  AndroidKvBackend({Future<Database> Function()? openDatabase, Future<Directory> Function()? documentsDir})
      : _openDatabase = openDatabase ?? _defaultOpen,
        _documentsDir = documentsDir ?? getApplicationDocumentsDirectory;

  final Future<Database> Function() _openDatabase;
  final Future<Directory> Function() _documentsDir;

  Database? _db;
  MediaFiles? _media;
  MediaFiles? _checkpoints;

  static Future<Database> _defaultOpen() async {
    final dir = await getDatabasesPath();
    return openDatabase(
      '$dir/videomilla.db',
      version: 1,
      onCreate: (db, version) => db.execute(
        'CREATE TABLE kv(store TEXT NOT NULL, key TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY(store, key)) WITHOUT ROWID',
      ),
    );
  }

  @override
  Future<void> open() async {
    _db = await _openDatabase();
    final docs = await _documentsDir();
    _media = MediaFiles(Directory('${docs.path}/media'));
    _checkpoints = MediaFiles(Directory('${docs.path}/checkpoints'));
  }

  MediaFiles _files(String store) {
    final files = switch (store) {
      KvStores.blobs => _media,
      KvStores.checkpoints => _checkpoints,
      _ => null,
    };
    if (files == null) throw StateError('store $store is not a binary store or the backend is not open');
    return files;
  }

  Database get _database => _db ?? (throw StateError('the database is not open'));

  /// The absolute path of a stored media file, for the native renderer.
  String mediaPath(String ref) => (_media ?? (throw StateError('the backend is not open'))).pathFor(ref);

  MediaFiles? get mediaFiles => _media;

  Future<bool> mediaExists(String ref) => (_media ?? (throw StateError('the backend is not open'))).exists(ref);

  @override
  Future<String?> getString(String store, String key) async {
    final rows = await _database.query('kv', columns: <String>['value'], where: 'store = ? AND key = ?', whereArgs: <Object?>[store, key]);
    if (rows.isEmpty) return null;
    final v = rows.first['value'];
    return v is String ? v : null;
  }

  @override
  Future<void> putString(String store, String key, String value) async {
    await _database.insert('kv', <String, Object?>{'store': store, 'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<Uint8List?> getBytes(String store, String key) => _files(store).get(key);

  @override
  Future<void> putBytes(String store, String key, Uint8List value) => _files(store).put(key, value);

  @override
  Future<void> delete(String store, String key) async {
    if (store == KvStores.blobs || store == KvStores.checkpoints) {
      await _files(store).delete(key);
    } else {
      await _database.delete('kv', where: 'store = ? AND key = ?', whereArgs: <Object?>[store, key]);
    }
  }

  @override
  Future<List<String>> keys(String store, {String prefix = ''}) async {
    if (store == KvStores.blobs || store == KvStores.checkpoints) return _files(store).keys(prefix: prefix);
    final rows = await _database.query(
      'kv',
      columns: <String>['key'],
      where: 'store = ? AND substr(key, 1, ?) = ?',
      whereArgs: <Object?>[store, prefix.length, prefix],
    );
    return <String>[for (final r in rows) r['key']! as String];
  }
}

/// How the renderer and the file service reach a stored media file on disk.
abstract interface class MediaPaths {
  /// The absolute file path of a media reference, or null when the store is running in memory (no file exists).
  String? mediaPath(String ref);

  /// The media folder, or null while the store runs in memory.
  MediaFiles? get mediaFiles;
}

/// The project store on Android: SQLite plus files, with the shared fallback and warning logic.
class AndroidProjectStore extends BackendProjectStore implements MediaPaths {
  AndroidProjectStore({AndroidKvBackend? backend}) : this._(backend ?? AndroidKvBackend());

  AndroidProjectStore._(this._backend) : super(_backend);

  final AndroidKvBackend _backend;

  @override
  String? mediaPath(String ref) => degraded ? null : _backend.mediaPath(ref);

  @override
  MediaFiles? get mediaFiles => degraded ? null : _backend.mediaFiles;

  Future<bool> mediaFileExists(String ref) async => !degraded && await _backend.mediaExists(ref);
}
