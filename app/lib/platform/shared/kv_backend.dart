import 'dart:typed_data';

/// The named areas ("object stores") a [KvBackend] holds. Text records and binary records live in
/// different areas, so a backend never has to guess which a key is.
abstract final class KvStores {
  static const String projects = 'projects';
  static const String scenes = 'scenes';
  static const String shots = 'shots';
  static const String characters = 'characters';
  static const String clips = 'clips';
  static const String series = 'series';
  static const String jobs = 'jobs';
  static const String meta = 'meta';
  static const String identity = 'identity';
  static const String blobs = 'blobs';
  static const String blobMeta = 'blobmeta';
  static const String checkpoints = 'checkpoints';

  /// Areas that hold text (JSON) records.
  static const List<String> text = <String>[projects, scenes, shots, characters, clips, series, jobs, meta, identity, blobMeta];

  /// Areas that hold binary records.
  static const List<String> binary = <String>[blobs, checkpoints];

  static const List<String> all = <String>[...text, ...binary];
}

/// A small asynchronous key-value store, the one thing that differs between storage engines. The project
/// store, the device identity and the render checkpoints are all written against it, so their logic is plain
/// Dart that can be tested without a browser. The web implementation is IndexedDB; [MemoryKvBackend] is the
/// in-memory fallback (and the test double).
abstract interface class KvBackend {
  /// Opens the engine. Throws when storage is unavailable (private browsing, blocked, full).
  Future<void> open();

  Future<String?> getString(String store, String key);
  Future<void> putString(String store, String key, String value);
  Future<Uint8List?> getBytes(String store, String key);
  Future<void> putBytes(String store, String key, Uint8List value);
  Future<void> delete(String store, String key);

  /// Every key in [store] that starts with [prefix].
  Future<List<String>> keys(String store, {String prefix = ''});
}

/// Keeps everything in memory. Data is gone when the app closes; the app shows a warning while this is in use.
class MemoryKvBackend implements KvBackend {
  final Map<String, Map<String, Object>> _data = <String, Map<String, Object>>{};

  Map<String, Object> _area(String store) => _data.putIfAbsent(store, () => <String, Object>{});

  @override
  Future<void> open() async {}

  @override
  Future<String?> getString(String store, String key) async {
    final v = _area(store)[key];
    return v is String ? v : null;
  }

  @override
  Future<void> putString(String store, String key, String value) async => _area(store)[key] = value;

  @override
  Future<Uint8List?> getBytes(String store, String key) async {
    final v = _area(store)[key];
    return v is Uint8List ? v : null;
  }

  @override
  Future<void> putBytes(String store, String key, Uint8List value) async => _area(store)[key] = value;

  @override
  Future<void> delete(String store, String key) async => _area(store).remove(key);

  @override
  Future<List<String>> keys(String store, {String prefix = ''}) async =>
      <String>[for (final k in _area(store).keys) if (k.startsWith(prefix)) k];
}
