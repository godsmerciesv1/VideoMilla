import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/platform/shared/kv_backend.dart';
import 'package:web/web.dart' as web;

/// The browser's IndexedDB as a [KvBackend]. It opens itself on first use, so callers never have to.
/// A write that fails because the browser's quota is full raises `AppError.storageFull` (the app shows the
/// storage screen); any other failure raises a plain error, which makes the project store fall back to memory.
class IndexedDbBackend implements KvBackend {
  IndexedDbBackend({this.name = 'videomilla', this.version = 1});

  final String name;
  final int version;
  Future<web.IDBDatabase>? _opening;

  /// Waits for one IDBRequest and returns its result.
  Future<JSAny?> _request(web.IDBRequest request) {
    final done = Completer<JSAny?>();
    request.onsuccess = ((web.Event _) {
      if (!done.isCompleted) done.complete(request.result);
    }).toJS;
    request.onerror = ((web.Event _) {
      if (!done.isCompleted) done.completeError(StateError('indexeddb: ${request.error?.name}'));
    }).toJS;
    return done.future;
  }

  Future<web.IDBDatabase> _database() => _opening ??= _openDatabase();

  Future<web.IDBDatabase> _openDatabase() async {
    final request = web.window.indexedDB.open(name, version);
    request.onupgradeneeded = ((web.Event _) {
      final db = request.result as web.IDBDatabase;
      for (final store in KvStores.all) {
        if (!db.objectStoreNames.contains(store)) db.createObjectStore(store);
      }
    }).toJS;
    try {
      return await _request(request) as web.IDBDatabase;
    } on Object {
      _opening = null; // allow a later retry
      rethrow;
    }
  }

  @override
  Future<void> open() async {
    await _database();
  }

  Future<JSAny?> _read(String store, JSAny key) async {
    final db = await _database();
    final tx = db.transaction(store.toJS, 'readonly');
    return _request(tx.objectStore(store).get(key));
  }

  /// Runs one write and waits for the transaction to finish, so the data is really stored when this returns.
  Future<void> _write(String store, void Function(web.IDBObjectStore objectStore) action) async {
    final db = await _database();
    final tx = db.transaction(store.toJS, 'readwrite');
    final done = Completer<void>();
    void fail(web.Event _) {
      if (done.isCompleted) return;
      final error = tx.error?.name;
      done.completeError(error == 'QuotaExceededError' ? const AppError.storageFull(detail: 'quota') : StateError('indexeddb: $error'));
    }

    tx.oncomplete = ((web.Event _) {
      if (!done.isCompleted) done.complete();
    }).toJS;
    tx.onerror = fail.toJS;
    tx.onabort = fail.toJS;
    action(tx.objectStore(store));
    return done.future;
  }

  @override
  Future<String?> getString(String store, String key) async {
    final r = await _read(store, key.toJS);
    return r.isUndefinedOrNull ? null : (r as JSString).toDart;
  }

  @override
  Future<void> putString(String store, String key, String value) =>
      _write(store, (s) => s.put(value.toJS, key.toJS));

  @override
  Future<Uint8List?> getBytes(String store, String key) async {
    final r = await _read(store, key.toJS);
    return r.isUndefinedOrNull ? null : (r as JSUint8Array).toDart;
  }

  @override
  Future<void> putBytes(String store, String key, Uint8List value) =>
      _write(store, (s) => s.put(value.toJS, key.toJS));

  @override
  Future<void> delete(String store, String key) => _write(store, (s) => s.delete(key.toJS));

  @override
  Future<List<String>> keys(String store, {String prefix = ''}) async {
    final db = await _database();
    final tx = db.transaction(store.toJS, 'readonly');
    final r = await _request(tx.objectStore(store).getAllKeys());
    if (r.isUndefinedOrNull) return <String>[];
    final all = <String>[for (final k in (r as JSArray<JSAny?>).toDart) (k as JSString).toDart];
    return prefix.isEmpty ? all : <String>[for (final k in all) if (k.startsWith(prefix)) k];
  }
}
